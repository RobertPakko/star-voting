-- One copy of each count.
--
-- Three places where the schema carried two copies of one piece of logic,
-- each copy maintained by hand:
--
-- 1. What makes a ballot's scores valid. replace_scores checked it for the
--    two revise paths and both submit paths repeated it inline -- without the
--    check that no option is named twice. check_scores is now the one rule,
--    and the submit paths insert the scores in one statement after it.
--
-- 2. The STAR round. star_round was scaled_star_round with every weight and
--    scale fixed at one. poll_ballot_weights already gives every ballot a
--    weight of exactly one on a poll that carries no weights, so poll_round
--    now always takes the weighted round and star_round is dropped. The
--    weighted round's figures go through trim_scale, so an unweighted count
--    reads 12, as it did, rather than 12.000000.
--
-- 3. The Nash-welfare solver. poll_fractional_winners had a Newton solver of
--    its own beside nash_capped_shares, which solves the same problem with a
--    cap on each share. A share can never exceed the whole, so a cap of one
--    on every option is the unbudgeted problem; poll_fractional_winners now
--    gathers the ballots and calls it. That case found a division by zero in
--    nash_capped_shares when one option takes its whole cap, fixed below; a
--    budget count hit it too, given an option costing the whole budget.


-- 1. One rule for a ballot's scores --------------------------------------

CREATE OR REPLACE FUNCTION "public"."check_scores"("p_poll_id" "uuid", "p_scores" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_option_count int;
  v_named int;
begin
  select count(*) into v_option_count from candidates where poll_id = p_poll_id;

  if jsonb_typeof(p_scores) is distinct from 'array'
     or jsonb_array_length(p_scores) is distinct from v_option_count then
    raise exception 'Must submit a score for every option';
  end if;

  -- As many entries as options is not enough: each option named once, or a
  -- ballot could score one option twice and another not at all.
  select count(distinct (e ->> 'candidate_id')) into v_named
  from jsonb_array_elements(p_scores) e;

  if v_named is distinct from v_option_count then
    raise exception 'Must submit a score for every option';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_scores) e
    where (e ->> 'score')::int not between 0 and 5
       or e ->> 'score' is null
  ) then
    raise exception 'Score must be between 0 and 5';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_scores) e
    where not exists (
      select 1 from candidates c
      where c.id = (e ->> 'candidate_id')::uuid and c.poll_id = p_poll_id)
  ) then
    raise exception 'Invalid option for this poll';
  end if;
end;
$$;

ALTER FUNCTION "public"."check_scores"("p_poll_id" "uuid", "p_scores" "jsonb") OWNER TO "postgres";

COMMENT ON FUNCTION "public"."check_scores"("p_poll_id" "uuid", "p_scores" "jsonb") IS 'Refuses a ballot''s scores unless they name every option of the poll exactly once, each scored 0 to 5. Internal: the one rule both submit paths and replace_scores apply.';

REVOKE ALL ON FUNCTION "public"."check_scores"("p_poll_id" "uuid", "p_scores" "jsonb") FROM PUBLIC;


CREATE OR REPLACE FUNCTION "public"."replace_scores"("p_ballot_id" "uuid", "p_poll_id" "uuid", "p_scores" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_updated int;
begin
  perform check_scores(p_poll_id, p_scores);

  update scores s set score = (e ->> 'score')::int
  from jsonb_array_elements(p_scores) e
  where s.ballot_id = p_ballot_id
    and s.candidate_id = (e ->> 'candidate_id')::uuid;

  get diagnostics v_updated = row_count;

  -- A ballot carries exactly one score per option, so a payload that matched
  -- the option list must have moved every one of them. Anything else means
  -- the ballot and the option list have come apart, and half-rewriting a
  -- ballot is worse than refusing to.
  if v_updated is distinct from jsonb_array_length(p_scores) then
    raise exception 'Invalid option for this poll';
  end if;
end;
$$;


CREATE OR REPLACE FUNCTION "public"."submit_ballot"("p_poll_id" "uuid", "p_scores" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_ballot_id uuid;
  v_given numeric;
  v_weight numeric;
begin
  perform lock_poll(p_poll_id);

  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  if exists (select 1 from polls where id = p_poll_id and closed_at is not null) then
    raise exception 'This poll has been closed and is no longer accepting votes';
  end if;

  if exists (
    select 1 from polls
    where id = p_poll_id and solicit_options and options_finalized_at is null
  ) then
    raise exception 'This poll is still collecting options, so voting has not started';
  end if;

  if not exists (
    select 1 from invited_voters
    where poll_id = p_poll_id and email = lower(auth.jwt() ->> 'email')
  ) then
    raise exception 'You are not invited to this poll';
  end if;

  if exists (
    select 1 from ballots where poll_id = p_poll_id and voter_id = auth.uid()
  ) then
    raise exception 'You have already voted in this poll';
  end if;

  perform check_scores(p_poll_id, p_scores);

  -- An invitee is known by their address, so a sequential question finds
  -- their earlier weight without asking, and a question with weighted
  -- voters the weight they were given.
  v_given := claim_carried_weight(p_poll_id, lower(auth.jwt() ->> 'email'));
  v_weight := claim_voter_weight(p_poll_id, lower(auth.jwt() ->> 'email'));

  insert into ballots (poll_id, voter_id, given, weight)
  values (p_poll_id, auth.uid(), v_given, v_weight)
  returning id into v_ballot_id;

  insert into scores (ballot_id, candidate_id, score)
  select v_ballot_id, (e ->> 'candidate_id')::uuid, (e ->> 'score')::int
  from jsonb_array_elements(p_scores) e;

  -- Here rather than in a trigger on the insert above, because the scores this
  -- ballot is made of were written after it.
  perform settle_winner(p_poll_id);
end;
$$;


CREATE OR REPLACE FUNCTION "public"."open_poll_submit"("p_poll_id" "uuid", "p_scores" "jsonb", "p_voter_key" "text", "p_voter_name" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_poll polls;
  v_name text;
  v_key text;
  v_ballot_id uuid;
  v_option_count int;
  v_cast int;
  v_given numeric;
  v_weight numeric;
begin
  perform lock_poll(p_poll_id);

  select * into v_poll from polls
  where id = p_poll_id and mode = 'open';

  if not found then
    raise exception 'Poll not found';
  end if;

  if v_poll.closed_at is not null then
    raise exception 'This poll has been closed and is no longer accepting votes';
  end if;

  if v_poll.solicit_options and v_poll.options_finalized_at is null then
    raise exception 'This poll is still collecting options, so voting has not started';
  end if;

  if p_voter_key is null or trim(p_voter_key) = '' then
    raise exception 'Missing voter key';
  end if;

  if v_poll.show_voters then
    v_name := nullif(trim(coalesce(p_voter_name, '')), '');
    if v_name is null then
      raise exception 'Enter your name so the group can see who has voted';
    end if;
    if length(v_name) > 60 then
      raise exception 'That name is too long';
    end if;
  else
    -- A poll that hides respondents must not store one, whatever the client
    -- sends.
    v_name := null;
  end if;

  -- This reader's ballot, however they are known: by their account on
  -- another device, or by this browser's key. See open_ballot_of.
  if open_ballot_of(v_poll.id, p_voter_key) is not null then
    raise exception 'You have already voted in this poll';
  end if;

  -- After "you have already voted", so somebody who has is told that rather
  -- than this. Changing a vote is another door and is never refused here.
  select count(*) into v_cast from ballots where poll_id = v_poll.id;
  select count(*) into v_option_count from candidates where poll_id = v_poll.id;

  if v_cast >= 2000 or v_cast >= 250000 / greatest(v_option_count, 1) then
    raise exception 'This poll has as many votes as it can count';
  end if;

  -- The key goes on the ballot unless another account's ballot already holds
  -- it -- a shared browser, the next person signed in. Their ballot is found
  -- by their account, so it needs no key, and a key cannot be on two ballots.
  v_key := p_voter_key;
  if exists (select 1 from ballots where poll_id = v_poll.id and voter_key = p_voter_key) then
    v_key := null;
  end if;

  perform check_scores(v_poll.id, p_scores);

  -- A sequential question matches the name the reader gave, even on a poll
  -- that hides names: there the name finds the weight and is then thrown
  -- away, as every name on such a poll is.
  v_given := claim_carried_weight(v_poll.id, p_voter_name);
  -- A question with weighted voters shows who voted, so v_name is the name.
  v_weight := claim_voter_weight(v_poll.id, v_name);

  begin
    insert into ballots (poll_id, voter_id, account_id, voter_name, voter_key, given, weight)
    values (v_poll.id, null, auth.uid(), v_name, v_key, v_given, v_weight)
    returning id into v_ballot_id;
  exception when unique_violation then
    -- Either the name is taken, or this reader raced themselves (a
    -- double-click, or two devices at once) past the check above.
    if v_name is null or open_ballot_of(v_poll.id, p_voter_key) is not null then
      raise exception 'You have already voted in this poll';
    end if;
    raise exception '"%" has already voted in this poll. Add a last initial if that is not you.', v_name;
  end;

  insert into scores (ballot_id, candidate_id, score)
  select v_ballot_id, (e ->> 'candidate_id')::uuid, (e ->> 'score')::int
  from jsonb_array_elements(p_scores) e;

  -- As in submit_ballot, and for the same reason. An open poll reveals only
  -- on close, so this settles nothing today -- but the gate is read from one
  -- function and this keeps the two ballot paths saying the same thing.
  perform settle_winner(v_poll.id);
end;
$$;


-- 2. One STAR round ------------------------------------------------------

CREATE OR REPLACE FUNCTION "public"."poll_round"("p_poll_id" "uuid", "p_pool" "uuid"[]) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_ballots uuid[];
  v_weights numeric[];
begin
  -- Every ballot at its weight, which on a question that carries no weights
  -- is exactly one: the weighted round is then the plain STAR round.
  select coalesce(array_agg(w.ballot_id order by w.ballot_id), '{}'::uuid[]),
         coalesce(array_agg(w.weight order by w.ballot_id), '{}'::numeric[])
  into v_ballots, v_weights
  from poll_ballot_weights(p_poll_id) w;

  return weighted_star_round(p_poll_id, p_pool, v_ballots, v_weights);
end;
$$;

COMMENT ON FUNCTION "public"."poll_round"("p_poll_id" "uuid", "p_pool" "uuid"[]) IS 'One STAR round (scores, then a runoff) over the options in p_pool, every ballot at its weight from poll_ballot_weights. Internal.';

DROP FUNCTION "public"."star_round"("p_poll_id" "uuid", "p_pool" "uuid"[]);


CREATE OR REPLACE FUNCTION "public"."scaled_star_round"("p_poll_id" "uuid", "p_pool" "uuid"[], "p_ballots" "uuid"[], "p_weights" numeric[], "p_scales" numeric[]) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_finalists uuid[] := '{}';
  v_pick uuid[];
  v_tiebreaks jsonb := '[]'::jsonb;
  v_need int := 2;
  v_score numeric;
  v_group uuid[];
  v_grp_size int;
  v_tied jsonb;
  v_h2h jsonb;
  v_matchup jsonb;
  v_fs jsonb;
  v_steps jsonb;
  v_advanced jsonb;
  v_resolved text;
  v_fn numeric; v_fn1 numeric;
  v_a uuid; v_b uuid;
  v_ta numeric; v_tb numeric;
  v_fa numeric; v_fb numeric;
  v_prefers_a numeric; v_prefers_b numeric; v_ties numeric;
  v_winner uuid;
  v_runoff_by text;
begin
  drop table if exists _wweights;
  create temp table _wweights on commit drop as
  select b.ballot_id, b.weight
  from unnest(p_ballots, p_weights) as b(ballot_id, weight);

  -- Each option's scale, paired with the pool by position.
  drop table if exists _wscale;
  create temp table _wscale on commit drop as
  select x.cid, x.scale
  from unnest(p_pool, p_scales) as x(cid, scale);

  -- Every ballot's score for every option in the pool, at its strength, and
  -- the option's scale beside it.
  drop table if exists _wscores;
  create temp table _wscores on commit drop as
  select s.ballot_id, s.candidate_id, s.score, w.weight, x.scale
  from scores s
  join _wweights w on w.ballot_id = s.ballot_id
  join _wscale x on x.cid = s.candidate_id
  where s.candidate_id = any(p_pool);

  -- The runoff and the two-way tie-break look one ballot's score for one
  -- option up at a time, once per ballot. Without this each of those is a
  -- scan of the whole table, and the round is quadratic in the ballots.
  create index on _wscores (ballot_id, candidate_id);

  -- Every figure is rounded to six places, so equal sums compare equal, and
  -- trimmed, so a count at weight one reads as the whole number it is.
  drop table if exists _wround;
  create temp table _wround on commit drop as
  select
    c.id as cid,
    c.name,
    trim_scale(round(coalesce(sum(s.score * s.weight * s.scale), 0), 6)) as total,
    trim_scale(round(coalesce(sum(s.weight * s.scale) filter (where s.score = 5), 0), 6)) as five_stars
  from candidates c
  left join _wscores s on s.candidate_id = c.id
  where c.poll_id = p_poll_id
    and c.id = any(p_pool)
  group by c.id, c.name;

  -- Walk score groups high to low, filling the two finalist slots. A group
  -- that would overfill the remaining slots is the tie that needs breaking.
  for v_score in select distinct total from _wround order by total desc loop
    exit when v_need <= 0;

    select array_agg(cid order by cid) into v_group from _wround where total = v_score;
    v_grp_size := coalesce(array_length(v_group, 1), 0);

    if v_grp_size <= v_need then
      v_finalists := v_finalists || v_group;
      v_need := v_need - v_grp_size;
    else
      select jsonb_agg(jsonb_build_object('id', cid, 'name', name, 'total_score', total) order by name)
        into v_tied from _wround where cid = any(v_group);
      select jsonb_agg(jsonb_build_object('id', cid, 'name', name, 'value', five_stars) order by five_stars desc, name)
        into v_fs from _wround where cid = any(v_group);

      if v_grp_size = 2 then
        -- Two options for one slot: the single comparison between them, then
        -- five-star votes, then the arbitrary-but-stable order by id. The pair
        -- is named in alphabetical order, as the results page reads it.
        select cid into v_a from _wround where cid = any(v_group) order by name, cid limit 1;
        select cid into v_b from _wround where cid = any(v_group) and cid <> v_a;

        select
          trim_scale(round(coalesce(sum(weight) filter (where a_score > b_score), 0)
                * (select scale from _wscale where cid = v_a), 6)),
          trim_scale(round(coalesce(sum(weight) filter (where b_score > a_score), 0)
                * (select scale from _wscale where cid = v_b), 6)),
          trim_scale(round(coalesce(sum(weight) filter (where a_score = b_score), 0), 6))
        into v_prefers_a, v_prefers_b, v_ties
        from (
          select
            w.weight,
            coalesce((select score from _wscores where ballot_id = w.ballot_id and candidate_id = v_a), 0) as a_score,
            coalesce((select score from _wscores where ballot_id = w.ballot_id and candidate_id = v_b), 0) as b_score
          from _wweights w
        ) v;

        select jsonb_build_object(
                 'a', v_a, 'a_name', ca.name,
                 'b', v_b, 'b_name', cb.name,
                 'prefers_a', v_prefers_a,
                 'prefers_b', v_prefers_b,
                 'ties', v_ties)
          into v_matchup
        from _wround ca, _wround cb
        where ca.cid = v_a and cb.cid = v_b;

        drop table if exists _wtb;
        create temp table _wtb on commit drop as
        with w as (
          select
            t.cid,
            t.name,
            t.five_stars,
            case
              when t.cid = v_a then (v_prefers_a > v_prefers_b)::int
              else (v_prefers_b > v_prefers_a)::int
            end as h2h_wins
          from _wround t
          where t.cid = any(v_group)
        )
        select w.*, row_number() over (order by h2h_wins desc, five_stars desc, cid) as rn
        from w;

        select jsonb_agg(jsonb_build_object('id', cid, 'name', name, 'value', h2h_wins) order by h2h_wins desc, name)
          into v_h2h from _wtb;

        if v_prefers_a <> v_prefers_b then
          v_resolved := 'head_to_head';
        elsif (select max(five_stars) <> min(five_stars) from _wtb) then
          v_resolved := 'five_star_votes';
        else
          v_resolved := 'random';
        end if;

        v_steps := jsonb_build_array(jsonb_build_object(
          'rule', 'head_to_head',
          'results', v_h2h,
          'matchups', jsonb_build_array(v_matchup),
          'decisive', v_resolved = 'head_to_head'));

        if v_resolved <> 'head_to_head' then
          v_steps := v_steps || jsonb_build_array(jsonb_build_object(
            'rule', 'five_star_votes', 'results', v_fs, 'decisive', v_resolved = 'five_star_votes'));
        end if;
      else
        -- Three or more for the slots left: five-star votes, then the
        -- arbitrary-but-stable order by id.
        drop table if exists _wtb;
        create temp table _wtb on commit drop as
        select
          t.cid,
          t.name,
          t.five_stars,
          row_number() over (order by t.five_stars desc, t.cid) as rn
        from _wround t
        where t.cid = any(v_group);

        -- Whatever separates the last advancing option from the first
        -- eliminated one is what actually decided the tie.
        select five_stars into v_fn from _wtb where rn = v_need;
        select five_stars into v_fn1 from _wtb where rn = v_need + 1;

        v_resolved := case when v_fn > v_fn1 then 'five_star_votes' else 'random' end;

        v_steps := jsonb_build_array(jsonb_build_object(
          'rule', 'five_star_votes', 'results', v_fs, 'decisive', v_resolved = 'five_star_votes'));
      end if;

      select array_agg(cid order by rn) into v_pick from _wtb where rn <= v_need;
      select jsonb_agg(jsonb_build_object('id', cid, 'name', name) order by rn)
        into v_advanced from _wtb where rn <= v_need;

      v_tiebreaks := v_tiebreaks || jsonb_build_array(jsonb_build_object(
        'tied_at', v_score,
        'tied', v_tied,
        'slots', v_need,
        'steps', v_steps,
        'resolved_by', v_resolved,
        'advanced', v_advanced));

      v_finalists := v_finalists || v_pick;
      v_need := 0;
    end if;
  end loop;

  -- Highest scorer first, so finalists[0] is the one the runoff labels as A.
  select coalesce(array_agg(cid order by total desc, cid), '{}'::uuid[]) into v_finalists
  from _wround where cid = any(v_finalists);

  -- A pool of one has nobody to run off against: it takes the place unopposed.
  if array_length(v_finalists, 1) is distinct from 2 then
    return jsonb_build_object(
      'finalists', to_jsonb(v_finalists),
      'tiebreaks', v_tiebreaks,
      'runoff', null,
      'winner_id', v_finalists[1]
    );
  end if;

  v_a := v_finalists[1];
  v_b := v_finalists[2];

  select
    trim_scale(round(coalesce(sum(weight) filter (where a_score > b_score), 0)
          * (select scale from _wscale where cid = v_a), 6)),
    trim_scale(round(coalesce(sum(weight) filter (where b_score > a_score), 0)
          * (select scale from _wscale where cid = v_b), 6)),
    trim_scale(round(coalesce(sum(weight) filter (where a_score = b_score), 0), 6))
  into v_prefers_a, v_prefers_b, v_ties
  from (
    select
      w.weight,
      coalesce((select score from _wscores where ballot_id = w.ballot_id and candidate_id = v_a), 0) as a_score,
      coalesce((select score from _wscores where ballot_id = w.ballot_id and candidate_id = v_b), 0) as b_score
    from _wweights w
  ) t;

  -- Read unconditionally: these ride along in the payload whether or not
  -- they were needed, so a reader can check the tie-break that was not used.
  select total, five_stars into v_ta, v_fa from _wround where cid = v_a;
  select total, five_stars into v_tb, v_fb from _wround where cid = v_b;

  -- A level runoff goes to the higher total score, then to the same
  -- five-star count that settles a tie in the score round, and is otherwise
  -- a true tie.
  if v_prefers_a > v_prefers_b then
    v_winner := v_a; v_runoff_by := 'preference';
  elsif v_prefers_b > v_prefers_a then
    v_winner := v_b; v_runoff_by := 'preference';
  elsif v_ta > v_tb then
    v_winner := v_a; v_runoff_by := 'higher_score';
  elsif v_tb > v_ta then
    v_winner := v_b; v_runoff_by := 'higher_score';
  elsif v_fa > v_fb then
    v_winner := v_a; v_runoff_by := 'five_star_votes';
  elsif v_fb > v_fa then
    v_winner := v_b; v_runoff_by := 'five_star_votes';
  else
    v_winner := null; v_runoff_by := 'unresolved';
  end if;

  return jsonb_build_object(
    'finalists', to_jsonb(v_finalists),
    'tiebreaks', v_tiebreaks,
    'runoff', jsonb_build_object(
      'prefers_a', v_prefers_a,
      'prefers_b', v_prefers_b,
      'ties', v_ties,
      'five_stars_a', v_fa,
      'five_stars_b', v_fb,
      'resolved_by', v_runoff_by
    ),
    'winner_id', v_winner
  );
end;
$$;

COMMENT ON FUNCTION "public"."scaled_star_round"("p_poll_id" "uuid", "p_pool" "uuid"[], "p_ballots" "uuid"[], "p_weights" numeric[], "p_scales" numeric[]) IS 'The STAR round: scores, the tie-breaks that fill the runoff, then the runoff, over the options in p_pool. Each ballot counts at its weight and each option''s votes at its scale; at weight and scale one this is plain STAR. Internal.';


-- 3. One Nash-welfare solver ---------------------------------------------

-- With a cap of the whole, one option can take every share and leave the free
-- set holding nothing; the convergence test divided by what the free set
-- holds. Such a state is every share on a bound, and is tested as one.
CREATE OR REPLACE FUNCTION "public"."nash_capped_shares"("p_scores" double precision[], "p_counts" double precision[], "p_caps" double precision[]) RETURNS double precision[]
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
declare
  v_k int := coalesce(array_length(p_caps, 1), 0);
  v_m int := coalesce(array_length(p_counts, 1), 0);
  v_live boolean[];
  v_state int[];     -- 0 at 0, 1 free, 2 at its cap
  v_p float8[];
  v_try float8[];
  v_u float8[];
  v_g float8[];
  v_idx int[];
  v_n int;
  v_h float8[];
  v_w int;
  v_x float8[];
  v_y float8[];
  v_d float8[];
  v_lambda float8;
  v_decrement float8;
  v_trace float8;
  v_alpha float8;
  v_alpha_max float8;
  v_hit int;
  v_hit_state int;
  v_f0 float8;
  v_best int;
  v_worst float8;
  v_total float8 := 0;
  v_rest float8;
  v_open int;
  v_fixed boolean;
  v_t float8;
  v_sum float8;
  v_tmp float8;
  v_pivot int;
  v_step int := 0;
  i int;
  j int;
  a int;
  b int;
  c int;
begin
  v_p := array_fill(0::float8, array[v_k]);
  if v_k = 0 or v_m = 0 then
    return v_p;
  end if;

  for i in 1..v_m loop
    v_total := v_total + p_counts[i];
  end loop;

  v_live := array_fill(false, array[v_k]);
  v_sum := 0;
  for j in 1..v_k loop
    for i in 1..v_m loop
      if p_scores[(i - 1) * v_k + j] > 0 then
        v_live[j] := true;
        v_sum := v_sum + p_caps[j];
        exit;
      end if;
    end loop;
  end loop;

  -- Everything anybody starred fits: each is at its cap.
  if v_sum <= 1 + 1e-12 then
    for j in 1..v_k loop
      if v_live[j] then
        v_p[j] := p_caps[j];
      end if;
    end loop;
    return v_p;
  end if;

  -- Start from equal shares, any share above its cap held there and the rest
  -- shared equally between the others (filling to a level).
  v_state := array_fill(0, array[v_k]);
  for j in 1..v_k loop
    if v_live[j] then
      v_state[j] := 1;
    end if;
  end loop;
  v_rest := 1;
  loop
    v_open := 0;
    for j in 1..v_k loop
      if v_state[j] = 1 then
        v_open := v_open + 1;
      end if;
    end loop;
    v_t := v_rest / v_open;
    v_fixed := false;
    for j in 1..v_k loop
      if v_state[j] = 1 and p_caps[j] <= v_t then
        v_state[j] := 2;
        v_p[j] := p_caps[j];
        v_rest := v_rest - p_caps[j];
        v_fixed := true;
      end if;
    end loop;
    exit when not v_fixed;
  end loop;
  for j in 1..v_k loop
    if v_state[j] = 1 then
      v_p[j] := v_t;
    end if;
  end loop;

  loop
    v_step := v_step + 1;
    exit when v_step > 200;

    v_u := array_fill(0::float8, array[v_m]);
    for i in 1..v_m loop
      v_sum := 0;
      for j in 1..v_k loop
        v_sum := v_sum + v_p[j] * p_scores[(i - 1) * v_k + j];
      end loop;
      v_u[i] := v_sum;
    end loop;

    v_g := array_fill(0::float8, array[v_k]);
    for j in 1..v_k loop
      if v_live[j] then
        v_sum := 0;
        for i in 1..v_m loop
          v_sum := v_sum + p_counts[i] * p_scores[(i - 1) * v_k + j] / v_u[i];
        end loop;
        v_g[j] := v_sum;
      end if;
    end loop;

    v_idx := '{}';
    for j in 1..v_k loop
      if v_state[j] = 1 then
        v_idx := v_idx || j;
      end if;
    end loop;
    v_n := coalesce(array_length(v_idx, 1), 0);
    v_d := array_fill(0::float8, array[v_k]);
    v_decrement := 0;

    if v_n > 0 then
      v_w := v_n + 2;

      -- [H | g | 1], H minus the Hessian on the free set, with a whisker on
      -- its diagonal so that options scored alike still solve.
      v_h := array_fill(0::float8, array[v_n * v_w]);
      v_trace := 0;
      for a in 1..v_n loop
        for b in a..v_n loop
          v_sum := 0;
          for i in 1..v_m loop
            v_sum := v_sum + p_counts[i]
                     * p_scores[(i - 1) * v_k + v_idx[a]] * p_scores[(i - 1) * v_k + v_idx[b]]
                     / (v_u[i] * v_u[i]);
          end loop;
          v_h[(a - 1) * v_w + b] := v_sum;
          v_h[(b - 1) * v_w + a] := v_sum;
        end loop;
        v_trace := v_trace + v_h[(a - 1) * v_w + a];
        v_h[(a - 1) * v_w + v_n + 1] := v_g[v_idx[a]];
        v_h[(a - 1) * v_w + v_n + 2] := 1;
      end loop;
      for a in 1..v_n loop
        v_h[(a - 1) * v_w + a] := v_h[(a - 1) * v_w + a] + 1e-10 * v_trace / v_n;
      end loop;

      for c in 1..v_n loop
        v_pivot := c;
        for a in c + 1..v_n loop
          if abs(v_h[(a - 1) * v_w + c]) > abs(v_h[(v_pivot - 1) * v_w + c]) then
            v_pivot := a;
          end if;
        end loop;
        if v_pivot <> c then
          for b in 1..v_w loop
            v_tmp := v_h[(c - 1) * v_w + b];
            v_h[(c - 1) * v_w + b] := v_h[(v_pivot - 1) * v_w + b];
            v_h[(v_pivot - 1) * v_w + b] := v_tmp;
          end loop;
        end if;
        for a in c + 1..v_n loop
          v_tmp := v_h[(a - 1) * v_w + c] / v_h[(c - 1) * v_w + c];
          for b in c..v_w loop
            v_h[(a - 1) * v_w + b] := v_h[(a - 1) * v_w + b] - v_tmp * v_h[(c - 1) * v_w + b];
          end loop;
        end loop;
      end loop;

      v_x := array_fill(0::float8, array[v_n]);
      v_y := array_fill(0::float8, array[v_n]);
      for a in reverse v_n..1 loop
        v_sum := v_h[(a - 1) * v_w + v_n + 1];
        v_tmp := v_h[(a - 1) * v_w + v_n + 2];
        for b in a + 1..v_n loop
          v_sum := v_sum - v_h[(a - 1) * v_w + b] * v_x[b];
          v_tmp := v_tmp - v_h[(a - 1) * v_w + b] * v_y[b];
        end loop;
        v_x[a] := v_sum / v_h[(a - 1) * v_w + a];
        v_y[a] := v_tmp / v_h[(a - 1) * v_w + a];
      end loop;

      v_sum := 0;
      v_tmp := 0;
      for a in 1..v_n loop
        v_sum := v_sum + v_x[a];
        v_tmp := v_tmp + v_y[a];
      end loop;
      v_lambda := v_sum / v_tmp;

      for a in 1..v_n loop
        v_d[v_idx[a]] := v_x[a] - v_lambda * v_y[a];
        v_decrement := v_decrement + v_g[v_idx[a]] * v_d[v_idx[a]];
      end loop;
    end if;

    if v_decrement < 1e-12 * v_total then
      -- Nothing left to gain inside the set: the worst option on a bound
      -- that the gradients say should not be there rejoins it.
      v_best := null;
      v_worst := 1e-9;
      v_sum := 0;
      v_tmp := 0;
      for a in 1..v_n loop
        v_sum := v_sum + v_p[v_idx[a]] * v_g[v_idx[a]];
        v_tmp := v_tmp + v_p[v_idx[a]];
      end loop;
      if v_tmp > 0 then
        v_lambda := v_sum / v_tmp;
        for j in 1..v_k loop
          if v_live[j] and v_state[j] = 0 and v_g[j] / v_lambda - 1 > v_worst then
            v_best := j;
            v_worst := v_g[j] / v_lambda - 1;
          elsif v_state[j] = 2 and 1 - v_g[j] / v_lambda > v_worst then
            v_best := j;
            v_worst := 1 - v_g[j] / v_lambda;
          end if;
        end loop;
      else
        -- Every share on a bound, a free option holding nothing counting as
        -- at 0 (one option at a cap of the whole budget leaves the rest
        -- there): the capped option with the lowest gradient comes free if an
        -- option at 0 beats it.
        v_tmp := null;
        v_sum := null;
        for j in 1..v_k loop
          if v_state[j] = 2 and (v_tmp is null or v_g[j] < v_tmp) then
            v_tmp := v_g[j];
            v_best := j;
          elsif v_live[j] and v_state[j] <> 2 and (v_sum is null or v_g[j] > v_sum) then
            v_sum := v_g[j];
          end if;
        end loop;
        if v_tmp is null or v_sum is null or v_sum <= v_tmp * (1 + 1e-9) then
          v_best := null;
        end if;
      end if;
      exit when v_best is null;
      v_state[v_best] := 1;
      continue;
    end if;

    -- As far as the step goes before a share reaches 0 or its cap.
    v_alpha_max := 1;
    v_hit := null;
    for a in 1..v_n loop
      j := v_idx[a];
      if v_d[j] < 0 and -v_p[j] / v_d[j] < v_alpha_max then
        v_alpha_max := -v_p[j] / v_d[j];
        v_hit := j;
        v_hit_state := 0;
      elsif v_d[j] > 0 and (p_caps[j] - v_p[j]) / v_d[j] < v_alpha_max then
        v_alpha_max := (p_caps[j] - v_p[j]) / v_d[j];
        v_hit := j;
        v_hit_state := 2;
      end if;
    end loop;

    -- A share already on the bound it is heading for leaves the set.
    if v_alpha_max < 1e-14 then
      v_p[v_hit] := case when v_hit_state = 2 then p_caps[v_hit] else 0 end;
      v_state[v_hit] := v_hit_state;
      continue;
    end if;

    v_f0 := nash_log_welfare(v_p, p_scores, p_counts);
    v_alpha := v_alpha_max;
    loop
      v_try := v_p;
      for a in 1..v_n loop
        j := v_idx[a];
        v_try[j] := least(p_caps[j], greatest(0, v_p[j] + v_alpha * v_d[j]));
      end loop;
      exit when nash_log_welfare(v_try, p_scores, p_counts) >= v_f0 + 1e-4 * v_alpha * v_decrement
             or v_alpha < 1e-12;
      v_alpha := v_alpha / 2;
    end loop;

    exit when v_alpha < 1e-12;

    v_p := v_try;
    if v_alpha = v_alpha_max and v_hit is not null then
      v_p[v_hit] := case when v_hit_state = 2 then p_caps[v_hit] else 0 end;
      v_state[v_hit] := v_hit_state;
    end if;
  end loop;

  return v_p;
end;
$$;



CREATE OR REPLACE FUNCTION "public"."poll_fractional_winners"("p_poll_id" "uuid", "p_excluded" "uuid"[]) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_pool uuid[];
  v_k int;
  v_counts float8[];
  v_scores float8[];
  v_p float8[];
  v_sum float8 := 0;
  j int;
begin
  -- A poll has at most a few hundred options; anything longer is not a list
  -- a reader built by pressing buttons.
  if coalesce(array_length(p_excluded, 1), 0) > 1000 then
    raise exception 'Too many options left out';
  end if;

  if not exists (select 1 from counted_ballots(p_poll_id) where poll_id = p_poll_id) then
    raise exception 'No votes were cast in this poll';
  end if;

  -- The pool: the options with the most stars, ties on stars going to more
  -- five-star votes, then by id, so the same ballots give the same pool.
  -- Stars and votes at each ballot's weight, on a question with weighted
  -- voters; every other ballot weighs one.
  select coalesce(array_agg(cid order by total desc, five_stars desc, cid), '{}'::uuid[])
  into v_pool
  from (
    select cand.id as cid,
           coalesce(sum(s.score * coalesce(bw.weight, 1)), 0) as total,
           coalesce(sum(coalesce(bw.weight, 1)) filter (where s.score = 5), 0) as five_stars
    from candidates cand
    left join counted_scores(p_poll_id) s on s.candidate_id = cand.id
    left join ballots bw on bw.id = s.ballot_id
    where cand.poll_id = p_poll_id
      and not (cand.id = any(coalesce(p_excluded, '{}'::uuid[])))
    group by cand.id
    order by total desc, five_stars desc, cand.id
    limit poll_results_rows()
  ) top;

  v_k := coalesce(array_length(v_pool, 1), 0);
  if v_k = 0 then
    return '[]'::jsonb;
  end if;

  -- Every ballot's scores for the pool, in the pool's order (a missing score
  -- is 0), folded into distinct patterns. A pattern of all zeros is dropped.
  -- A pattern counts the weight of the ballots that cast it: one each, or on
  -- a question with weighted voters the weight each voter was given, which
  -- makes the product being maximised each voter's satisfaction raised to
  -- their weight. (A sequential ballot's weight is not read: a sequential
  -- question cannot ask for a split.)
  select coalesce(array_agg(n::float8 order by pattern), '{}'),
         coalesce(array_agg(pattern order by pattern), '{}')
  into v_counts, v_scores
  from (
    select pattern, sum(weight) as n
    from (
      select bl.id,
             coalesce(bl.weight, 1) as weight,
             array_agg(coalesce(s.score, 0)::float8 order by o.ord) as pattern
      from counted_ballots(p_poll_id) bl
      cross join unnest(v_pool) with ordinality o(cid, ord)
      left join scores s on s.ballot_id = bl.id and s.candidate_id = o.cid
      where bl.poll_id = p_poll_id
      group by bl.id, bl.weight
    ) per_ballot
    where pattern <> array_fill(0::float8, array[v_k])
    group by pattern
  ) patterns;

  -- array_agg of arrays makes a two-dimensional array; flatten it, so that
  -- pattern i's score for option j is v_scores[(i - 1) * k + j].
  select coalesce(array_agg(x), '{}') into v_scores from unnest(v_scores) x;

  -- Nobody starred any of them: there is nothing to share.
  if coalesce(array_length(v_counts, 1), 0) = 0 then
    return (
      select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name, 'share', 0)
                       order by o.name, o.id)
      from candidates o where o.id = any(v_pool));
  end if;

  -- No share can be more than the whole, so a cap of one on every option is
  -- the unbudgeted problem.
  v_p := nash_capped_shares(v_scores, v_counts, array_fill(1::float8, array[v_k]));

  -- Shares too small to matter are 0, and the rest are scaled back up to sum
  -- to 1.
  for j in 1..v_k loop
    if v_p[j] < 1e-6 then
      v_p[j] := 0;
    end if;
    v_sum := v_sum + v_p[j];
  end loop;

  return (
    select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name,
                                        'share', round((s.share / v_sum)::numeric, 6))
                     order by s.share desc, o.name, o.id)
    from unnest(v_pool, v_p) s(cid, share)
    join candidates o on o.id = s.cid);
end;
$$;
