-- Sixty windows, tied sixty ways, tallied inside a timeout -- and the one
-- shape of time poll that elects nobody.
--
-- A time poll hands the tally the worst shape it has ever been given. A voter
-- paints a calendar rather than reading a list, so contiguous windows come
-- back with the same score or very nearly it, and the score round ends in one
-- enormous tie rather than a handful of small ones. The score round used to
-- break it head to head, building every ordered pair in the tied group --
-- 3,540 of them for sixty windows -- and cross-joining each against every
-- ballot. Since 0086 a tie of three or more goes to five-star votes, which are
-- already counted, so this is now cheap; the timeout stays as a guard against
-- it becoming expensive again.
--
-- Both of the paths a person waits on run that. `poll_tally` runs on every
-- read of the results, and `poll_winner_name` -- through `settle_winner` --
-- runs inside the transaction of the deciding ballot, so the last voter to
-- submit waits for it before their vote returns. The timeout here is the
-- ceiling those two are allowed to cost. It was set against the pairwise
-- tie-break (about 2.4s for the tally at sixty), so it is far above what the
-- five-star rule costs; what it catches is the tally becoming an order of
-- magnitude worse, which is what a re-planned join or a lost index looks like.

begin;

-- The five days of hourly window starts every case below votes on, as ISO
-- timestamps in the poll's fixed offset -- which is exactly what the browser
-- enumerates from a schedule and sends as option names.
create or replace function pg_temp.windows() returns text[] language sql immutable as $$
  select array_agg(format('2026-09-%sT%s:00:00-07:00',
                          lpad(d::text, 2, '0'), lpad(h::text, 2, '0'))
                   order by d, h)
  from generate_series(1, 5) d, generate_series(8, 19) h;
$$;

create or replace function pg_temp.voters(p_count int) returns text[] language sql immutable as $$
  select array_agg('voter' || g || '@example.com' order by g) from generate_series(1, p_count) g;
$$;

-- What voter i scores window j, for the twelve-ballot poll below.
--
-- Two parts, and both are needed to make the case deterministic while leaving
-- it the shape it is about.
--
-- **Fifty-seven ordinary windows**, one twelve-hour week rotated by one per
-- voter. Every window carries the same total, which is what ties the score
-- round sixty ways -- the expensive shape this case exists to time.
--
-- **Three that split the group three ways**: the times a third of the team
-- cannot make, each a different third. Each has four five-star ballots where
-- no ordinary window has any, so the five-star rule narrows the sixty to
-- these three and cannot separate them, and the draw picks two of the three.
-- They cycle among themselves head to head -- 58 beats 60 beats 59 beats 58 --
-- so which two is random; that the runoff can separate them is not.
--
-- The case used to be one rotation for all sixty, which is where the flake
-- was: `((i + j) % 12)` depends on j only through its remainder, so windows
-- twelve apart had *identical* ballots behind them. Sixty windows were twelve
-- distinct ones in five copies, and a draw that happened on two copies of the
-- same window -- 120 of the 1,770 pairs -- reached a runoff level on every
-- measure there is, so it elected nobody and `winner_name` came back null.
-- A further 150 pairs were distinct but level on preference, which the runoff
-- then settled on five-star votes rather than the `preference` the assertion
-- names. 270 of 1,770 is a failure about one run in seven.
create or replace function pg_temp.score(p_voter int, p_window int) returns int
language sql immutable as $$
  select case
    -- The three, by which quarter of the twelve voters is asking.
    when p_window = 58 then (array[5, 4, 0])[(p_voter - 1) / 4 + 1]
    when p_window = 59 then (array[0, 5, 4])[(p_voter - 1) / 4 + 1]
    when p_window = 60 then (array[4, 0, 5])[(p_voter - 1) / 4 + 1]
    -- ...and the week everyone else is handed, rotated by one per voter.
    else (array[4, 4, 4, 3, 3, 3, 3, 3, 3, 2, 2, 2])[((p_voter + p_window) % 12) + 1]
  end;
$$;

do $$
declare
  v_poll uuid;
  v_names text[] := pg_temp.windows();
  v_emails text[] := pg_temp.voters(12);
  v_cands uuid[];
  v_scores jsonb;
  v_tally jsonb;
  v_started timestamptz;
  i int; j int;
begin
  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Standup', null, v_names, v_emails, 'invite', true, false, null, false,
                        'option',
                        '{"timezone":"-07:00","window":{"start":"08:00","end":"22:00"},
                          "desired_slots":3,"granularity":60}'::jsonb);

  perform tests.assert_eq('a working week of hourly starts is sixty options',
    (select count(*)::int from candidates where poll_id = v_poll), 60);

  select array_agg(id order by sort_order) into v_cands from candidates where poll_id = v_poll;

  for i in 1 .. 11 loop
    perform tests.sign_in(v_emails[i]);
    v_scores := '[]'::jsonb;
    for j in 1 .. 60 loop
      v_scores := v_scores || jsonb_build_array(jsonb_build_object(
        'candidate_id', v_cands[j], 'score', pg_temp.score(i, j)));
    end loop;
    perform submit_ballot(v_poll, v_scores);
  end loop;

  -- The twelfth ballot completes the poll, so this one statement carries
  -- settle_winner -- and poll_round with it -- inside its own transaction.
  -- It is the only wait in the app a voter cannot walk away from.
  perform tests.sign_in(v_emails[12]);
  v_scores := '[]'::jsonb;
  for j in 1 .. 60 loop
    v_scores := v_scores || jsonb_build_array(jsonb_build_object(
      'candidate_id', v_cands[j], 'score', pg_temp.score(12, j)));
  end loop;

  set local statement_timeout = '20s';
  v_started := clock_timestamp();
  perform submit_ballot(v_poll, v_scores);
  raise notice '    ..  the deciding ballot took %',
    (clock_timestamp() - v_started)::interval(0);

  perform tests.sign_in('creator@example.com');

  perform tests.assert_eq('the last vote in settles a winner without timing out',
    (select winner_settled_at is not null from polls where id = v_poll), true);
  perform tests.assert_eq('and the winner is one of the windows',
    (select winner_name = any(v_names) from polls where id = v_poll), true);

  v_started := clock_timestamp();
  v_tally := poll_tally(v_poll);
  raise notice '    ..  the tally took %', (clock_timestamp() - v_started)::interval(0);

  perform tests.assert_eq('the results page tallies all sixty',
    (v_tally ->> 'option_count')::int, 60);
  perform tests.assert_eq('and is sent the top ten of them',
    jsonb_array_length(v_tally -> 'options'), 10);

  -- This is the assertion the whole case is built around: one tied group of
  -- sixty, which is the tie-break block's worst input and the one a calendar
  -- produces as a matter of course rather than by accident.
  perform tests.assert_eq('with all sixty tied in the score round',
    jsonb_array_length(v_tally #> '{tiebreaks,0,tied}'), 60);
  -- Five-star votes narrow the sixty to the three that cycle, and there is
  -- nothing left to separate *those*: level on five-star votes, so the draw
  -- picks which two go through.
  perform tests.assert_eq('and nothing to separate them but the draw',
    v_tally #>> '{tiebreaks,0,resolved_by}', 'random');
  -- Whichever two it drew. A cycle has no pair that is level on preference,
  -- so this holds for all three draws rather than for most of them.
  perform tests.assert_eq('the runoff still decides between the two it drew',
    v_tally #>> '{runoff,resolved_by}', 'preference');
  perform tests.assert_eq('and it drew from the three, not from the fifty-seven',
    (select winner_name = any(v_names[58:60]) from polls where id = v_poll), true);
end $$;

-- ---------------------------------------------------------------------------
-- The shape that elects nobody
-- ---------------------------------------------------------------------------

-- Worth a case of its own, because it is not an edge: it is what a poll looks
-- like when everybody paints the same whole days, which is the gesture the
-- calendar most encourages. Windows inside one painted block get *identical*
-- score vectors from every ballot -- so the two that reach the runoff are
-- identical too, and the runoff has no draw to fall back on the way the score
-- round does. It is level on preference, on points and on five-star votes
-- alike, which is `unresolved`: the app reports the tie rather than inventing
-- a winner, and there is no winner to put on the card.
--
-- The plan this feature was built from assumed the opposite -- that two
-- shifted copies of one good slot taking both finalist slots was harmless,
-- since either would be a fine answer. Either would be; neither is what comes
-- back. Asserted here so that the day somebody decides to give the runoff a
-- last resort, this case is what tells them the behaviour changed.

do $$
declare
  v_poll uuid;
  v_names text[] := pg_temp.windows();
  v_emails text[] := pg_temp.voters(6);
  v_cands uuid[];
  v_scores jsonb;
  v_tally jsonb;
  i int; j int;
begin
  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Retro', null, v_names, v_emails, 'invite', true, false, null, false,
                        'option',
                        '{"timezone":"-07:00","window":{"start":"08:00","end":"22:00"},
                          "desired_slots":3,"granularity":60}'::jsonb);
  select array_agg(id order by sort_order) into v_cands from candidates where poll_id = v_poll;

  -- Everybody is free all week and says so: one flat painting each. The
  -- options are numbered 1-60 in day-major order, so this is "every window,
  -- same rating" -- the whole calendar painted in one drag.
  for i in 1 .. 6 loop
    perform tests.sign_in(v_emails[i]);
    v_scores := '[]'::jsonb;
    for j in 1 .. 60 loop
      v_scores := v_scores || jsonb_build_array(
        jsonb_build_object('candidate_id', v_cands[j], 'score', 4));
    end loop;
    perform submit_ballot(v_poll, v_scores);
  end loop;
  perform tests.sign_in('creator@example.com');

  v_tally := poll_tally(v_poll);

  perform tests.assert_eq('sixty identical windows still reach a runoff',
    jsonb_array_length(v_tally -> 'finalists'), 2);
  perform tests.assert_eq('which is level on every measure there is',
    v_tally #>> '{runoff,resolved_by}', 'unresolved');
  perform tests.assert_eq('so the poll reports a tie',
    (v_tally ->> 'tie')::boolean, true);
  perform tests.assert_null('and elects nobody',
    v_tally ->> 'winner_id');
  perform tests.assert_null('leaving the card with no time to name',
    (select winner_name from polls where id = v_poll));
  perform tests.assert_eq('though the results are out, and say so',
    (select winner_settled_at is not null from polls where id = v_poll), true);
end $$;

rollback;
