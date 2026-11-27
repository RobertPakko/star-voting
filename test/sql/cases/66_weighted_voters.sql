-- Weighted voters: a question whose creator gives each voter a weight, and
-- counts every ballot at it.
--
-- The ballots are /choices' six friends again. The first friend votes for
-- themself and their partner (weight 2) and the fourth for themself and two
-- kids (weight 3):
--
--            pizza tacos sushi   weight
--   friend 1   5     4     0       2
--   friend 2   5     4     1       1
--   friend 3   5     2     0       1
--   friend 4   0     3     3       3
--   friend 5   0     3     5       1
--   friend 6   1     1     5       1
--
-- Totals: pizza 10 + 5 + 5 + 1 = 21, tacos 8 + 4 + 2 + 9 + 3 + 1 = 27,
-- sushi 1 + 9 + 5 + 5 = 20. Tacos and pizza go to the runoff: pizza is
-- preferred by friends 1-3 (2 + 1 + 1 = 4), tacos by friends 4 and 5
-- (3 + 1 = 4), friend 6 level. A level runoff goes to the higher total, so
-- tacos wins, where an unweighted count elects pizza. Tacos averages
-- 27 / 9 = 3 over the total weight of 9.
--
-- Proportional winners: the first spot is the same count, tacos. Each ballot
-- is then charged its stars for tacos, weight x 5 / (5 + SUM): friend 1
-- 2 x 5/9 = 1.111111, friend 2 5/9, friend 3 5/7, friend 4 3 x 5/8 = 1.875,
-- friend 5 5/8, friend 6 5/6. Pizza 5 x (10/9 + 5/9 + 5/7) + 5/6 = 12.738095,
-- sushi 5/9 + 3 x 15/8 + 5 x 5/8 + 5 x 5/6 = 13.472222; the runoff gives
-- sushi 15/8 + 5/8 + 5/6 = 3.333333 to pizza's 10/9 + 5/9 + 5/7 = 2.380952.
-- So the second spot is sushi, and pizza third.
--
-- Multiple winners runs STAR again on what is left: pizza 21 and sushi 20
-- go to the runoff, where sushi is preferred by friends 4-6 (3 + 1 + 1 = 5)
-- to pizza's 4, so sushi is second there too.
--
-- And a weight of n counts exactly as n voters casting the same ballot,
-- which is checked against the same ballots cast by nine unweighted voters.

begin;

create function tests.weighted_total(p_tally jsonb, p_name text)
returns numeric language sql stable as $f$
  select (o->>'total_score')::numeric
  from jsonb_array_elements(p_tally->'options') o where o->>'name' = p_name
$f$;

create function tests.weighted_prefers(p_tally jsonb, p_name text)
returns numeric language sql stable as $f$
  select case
    when tests.option_name(p_tally, p_tally #>> '{finalists,0}') = p_name
      then (p_tally #>> '{runoff,prefers_a}')::numeric
    else (p_tally #>> '{runoff,prefers_b}')::numeric
  end
$f$;

create function tests.share(m jsonb, p_name text) returns numeric
language sql as $$
  select (x->>'share')::numeric from jsonb_array_elements(m) x where x->>'name' = p_name
$$;

-- An invite poll: every voter known by address, every one weighted.
do $$
declare
  v_emails text[] := array['voter1@example.com', 'voter2@example.com', 'voter3@example.com',
                           'voter4@example.com', 'voter5@example.com', 'voter6@example.com'];
  v_weights jsonb := '[{"voter": "Voter1@example.com", "weight": 2},
                       {"voter": "voter2@example.com", "weight": 1},
                       {"voter": "voter3@example.com", "weight": 1},
                       {"voter": "voter4@example.com", "weight": 3},
                       {"voter": "voter5@example.com", "weight": 1},
                       {"voter": "voter6@example.com", "weight": 1}]';
  v_ballots int[][] := array[[5, 4, 0], [5, 4, 1], [5, 2, 0], [0, 3, 3], [0, 3, 5], [1, 1, 5]];
  v_poll uuid;
  v_copies uuid;
  t jsonb;
  m jsonb;
  i int;
begin
  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Dinner', null, array['pizza', 'tacos', 'sushi'], v_emails,
    'invite', true, true, null, false, 'multiple', null, null, v_weights);

  perform tests.assert_eq('the weights are kept, addresses lowercased',
    (select array_agg(weight order by voter) from carried_weights where poll_id = v_poll),
    array[2, 1, 1, 3, 1, 1]::numeric[]);
  perform tests.assert_eq('and none of them is a sequence''s N',
    (select count(*)::int from carried_weights where poll_id = v_poll and given is not null), 0);

  for i in 1 .. 6 loop
    perform tests.sign_in(v_emails[i]);
    perform tests.cast_ballot(v_poll, array[v_ballots[i][1], v_ballots[i][2], v_ballots[i][3]]);
  end loop;

  perform tests.assert_eq('each ballot is cast at its voter''s weight',
    (select array_agg(b.weight order by u.email) from ballots b join auth.users u on u.id = b.voter_id
     where b.poll_id = v_poll),
    array[2, 1, 1, 3, 1, 1]::numeric[]);
  perform tests.assert_eq('with no N', (select count(*)::int from ballots where poll_id = v_poll and given is not null), 0);
  perform tests.assert_eq('and counts at it as written, nothing scaled',
    (select array_agg(w.weight order by u.email)
     from poll_ballot_weights(v_poll) w
     join ballots b on b.id = w.ballot_id join auth.users u on u.id = b.voter_id),
    array[2, 1, 1, 3, 1, 1]::numeric[]);

  perform tests.sign_in('creator@example.com');
  t := get_poll_results(v_poll);

  perform tests.assert_eq('the tally says it is weighted', (t ->> 'weighted')::boolean, true);
  perform tests.assert_eq('by weights the creator gave', (t ->> 'voter_weights')::boolean, true);
  perform tests.assert_eq('tacos on 27', tests.weighted_total(t, 'tacos'), 27::numeric);
  perform tests.assert_eq('pizza on 21', tests.weighted_total(t, 'pizza'), 21::numeric);
  perform tests.assert_eq('sushi on 20', tests.weighted_total(t, 'sushi'), 20::numeric);
  perform tests.assert_eq('the runoff is level, 4 to 4: tacos',
    tests.weighted_prefers(t, 'tacos'), 4::numeric);
  perform tests.assert_eq('and pizza', tests.weighted_prefers(t, 'pizza'), 4::numeric);
  perform tests.assert_eq('so it goes to the higher total, and tacos wins', tests.winner(t), 'tacos');
  perform tests.assert_eq('averaged over the total weight of 9',
    (select (o ->> 'average_score')::numeric from jsonb_array_elements(t -> 'options') o
     where o ->> 'name' = 'tacos'),
    3::numeric);

  m := get_poll_multiple_winners(v_poll, '{}');
  perform tests.assert_eq('proportional winners: tacos first', tests.placed_at(m, 1), array['tacos']);
  perform tests.assert_eq('sushi second', tests.placed_at(m, 2), array['sushi']);
  perform tests.assert_eq('pizza third', tests.placed_at(m, 3), array['pizza']);
  perform tests.assert_eq('sushi elected on 13.472222 stars at the new strengths',
    (select (o ->> 'total_score')::numeric
     from jsonb_array_elements(m) s, jsonb_array_elements(s -> 'options') o
     where (s ->> 'place')::int = 2),
    13.472222);
  perform tests.assert_eq('beating pizza 3.333333 to 2.380952 in its runoff',
    (select array[(s #>> '{runoff,prefers_a}')::numeric, (s #>> '{runoff,prefers_b}')::numeric]
     from jsonb_array_elements(m) s where (s ->> 'place')::int = 2)
      in (array[3.333333, 2.380952], array[2.380952, 3.333333]),
    true);
  perform tests.assert_eq('the asked-for result is that count',
    tests.placed_at(t -> 'kind_result', 2), array['sushi']);

  perform tests.assert_eq('the ranking is weighted: tacos, then sushi over pizza, 5 to 4',
    array[tests.placed_at(get_poll_ranking(v_poll), 1), tests.placed_at(get_poll_ranking(v_poll), 2)],
    array[array['tacos'], array['sushi']]);
  perform tests.assert_eq('all scores are weighted',
    (select (o ->> 'total_score')::numeric from jsonb_array_elements(get_poll_scores(v_poll)) o
     where o ->> 'name' = 'tacos'),
    27::numeric);

  perform tests.assert_eq('the published sheet carries each ballot''s weight',
    (select array_agg((b ->> 'weight')::numeric order by b ->> 'voter')
     from jsonb_array_elements(poll_ballots(v_poll) -> 'ballots') b),
    array[2, 1, 1, 3, 1, 1]::numeric[]);
  perform tests.assert_eq('and no N',
    (select count(*)::int from jsonb_array_elements(poll_ballots(v_poll) -> 'ballots') b where b ? 'given'),
    0);

  perform tests.assert_raises('a sequential count would weigh it twice',
    format('select get_poll_sequential(%L, %L, %L::numeric[])', v_poll, 'option', '{0,0,0,0,0,0}'),
    'cannot be counted as a sequential poll');
  perform tests.assert_raises('and a budget ignores its weights',
    format('select get_poll_budget(%L, %L, %L::jsonb, 10)', v_poll, '{}',
      (select jsonb_object_agg(id, 1) from candidates where poll_id = v_poll)),
    'weights');

  perform tests.assert_eq('the creator reads the weights back',
    (select array_agg((x ->> 'weight')::numeric order by x ->> 'voter')
     from jsonb_array_elements(get_poll_voter_weights(v_poll)) x),
    array[2, 1, 1, 3, 1, 1]::numeric[]);
  perform tests.sign_in('voter1@example.com');
  perform tests.assert_raises('nobody else does',
    format('select get_poll_voter_weights(%L)', v_poll), 'Poll not found');

  -- The same ballots, with every weight spelled out as that many voters.
  v_copies := tests.seed_poll(array['pizza', 'tacos', 'sushi'],
    array[[5, 4, 0], [5, 4, 0], [5, 4, 1], [5, 2, 0], [0, 3, 3], [0, 3, 3], [0, 3, 3],
          [0, 3, 5], [1, 1, 5]]);
  perform close_poll(v_copies);
  perform tests.assert_eq('a weight of n counts as n voters: the same totals',
    (select array_agg((o ->> 'total_score')::numeric order by o ->> 'name')
     from jsonb_array_elements(get_poll_results(v_copies) -> 'options') o),
    (select array_agg((o ->> 'total_score')::numeric order by o ->> 'name')
     from jsonb_array_elements(t -> 'options') o));
  perform tests.assert_eq('and the same winner', tests.winner(get_poll_results(v_copies)), 'tacos');
  perform tests.assert_eq('the same proportional winners',
    (select array_agg(s -> 'options' -> 0 ->> 'name' order by (s ->> 'place')::int)
     from jsonb_array_elements(get_poll_multiple_winners(v_copies, '{}')) s),
    (select array_agg(s -> 'options' -> 0 ->> 'name' order by (s ->> 'place')::int)
     from jsonb_array_elements(m) s));
  perform tests.assert_eq('the same shares',
    (select array_agg(round((x ->> 'share')::numeric, 4) order by x ->> 'name')
     from jsonb_array_elements(get_poll_fractional_winners(v_copies, '{}')) x),
    (select array_agg(round((x ->> 'share')::numeric, 4) order by x ->> 'name')
     from jsonb_array_elements(get_poll_fractional_winners(v_poll, '{}')) x));
end $$;

-- Fractional winners at the weights. Groups that each like only their own
-- option: one voter for Apple at weight 2, one for Banana at weight 1.
-- Maximising 2 log(5a) + log(5b) with a + b = 1 gives a = 2/3: a weight of 2
-- is two voters' share.
do $$
declare
  v_poll uuid;
  m jsonb;
begin
  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Split', null, array['Apple', 'Banana'],
    array['a@example.com', 'b@example.com'], 'invite', true, true, null, false, 'fractional',
    null, null, '[{"voter": "a@example.com", "weight": 2}, {"voter": "b@example.com", "weight": 1}]');

  perform tests.sign_in('a@example.com');
  perform tests.cast_ballot(v_poll, array[5, 0]);
  perform tests.sign_in('b@example.com');
  perform tests.cast_ballot(v_poll, array[0, 5]);

  perform tests.sign_in('creator@example.com');
  m := get_poll_results(v_poll) -> 'kind_result';
  perform tests.assert_eq('Apple gets two thirds', round(tests.share(m, 'Apple'), 4), 0.6667);
  perform tests.assert_eq('Banana one third', round(tests.share(m, 'Banana'), 4), 0.3333);
end $$;

-- An open poll matches by name, and only the names it lists vote.
do $$
declare
  v_poll uuid;
  v_view jsonb;
  t jsonb;
begin
  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Open dinner', null, array['pizza', 'tacos'], null, 'open', true, true,
    null, false, 'option', null, null,
    '[{"voter": "Ana", "weight": 2.5}, {"voter": "Ben", "weight": 1}, {"voter": "Cy", "weight": 1}]');
  perform tests.sign_out();

  v_view := open_poll_view(v_poll, 'key-ana');
  perform tests.assert_eq('the names still to vote are offered',
    (select array_agg(x order by x) from jsonb_array_elements_text(v_view -> 'carried_names') x),
    array['Ana', 'Ben', 'Cy']);

  perform open_poll_submit(v_poll, tests.open_scores(v_poll, array[5, 0]), 'key-ana', 'ana');
  perform tests.assert_eq('a listed name votes at its weight, whatever its case',
    (select weight from ballots where poll_id = v_poll and voter_name = 'ana'), 2.5);

  perform tests.assert_raises('a name off the list is refused',
    format('select open_poll_submit(%L, %L, %L, %L)', v_poll,
      tests.open_scores(v_poll, array[0, 5]), 'key-dee', 'Dee'),
    'Only the voters this poll lists can vote');
  perform tests.assert_raises('as is a listed name somebody has voted under',
    format('select open_poll_submit(%L, %L, %L, %L)', v_poll,
      tests.open_scores(v_poll, array[0, 5]), 'key-other', 'Ana'),
    '"Ana" has already voted in this poll. If that is not you, tell the poll''s creator.');

  perform open_poll_submit(v_poll, tests.open_scores(v_poll, array[0, 5]), 'key-ben', 'Ben');

  perform tests.assert_raises('a ballot cannot be renamed off the list',
    format('select open_poll_revise(%L, %L, %L, %L)', v_poll,
      tests.open_scores(v_poll, array[5, 5]), 'key-ben', 'Dee'),
    'Only the voters this poll lists can vote');
  perform tests.assert_eq('and the refused revision changed nothing',
    (select array_agg(s.score order by c.sort_order) from scores s
     join candidates c on c.id = s.candidate_id
     join ballots b on b.id = s.ballot_id where b.voter_key = 'key-ben'),
    array[0, 5]::smallint[]);
  perform tests.assert_raises('nor onto a name another ballot holds',
    format('select open_poll_revise(%L, %L, %L, %L)', v_poll,
      tests.open_scores(v_poll, array[0, 5]), 'key-ben', 'Ana'),
    'has already voted');

  perform open_poll_revise(v_poll, tests.open_scores(v_poll, array[0, 5]), 'key-ben', 'Cy');
  perform tests.assert_eq('a corrected name moves the ballot to that voter''s row',
    (select weight from ballots where voter_key = 'key-ben'), 1::numeric);
  perform tests.assert_eq('freeing the one it left',
    (select array_agg(x order by x) from jsonb_array_elements_text(open_poll_view(v_poll, 'key-x') -> 'carried_names') x),
    array['Ben']);

  perform tests.sign_in('creator@example.com');
  perform close_poll(v_poll);
  t := get_poll_results(v_poll);
  perform tests.assert_eq('pizza on 2.5 x 5', tests.weighted_total(t, 'pizza'), 12.5);
  perform tests.assert_eq('beats tacos on 5', tests.winner(t), 'pizza');
end $$;

-- Who an invitee added later is, and one taken off.
do $$
declare
  v_poll uuid;
  v_plain uuid;
begin
  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Later', null, array['a', 'b'], array['voter1@example.com'], 'invite',
    true, true, null, false, 'option', null, null, '[{"voter": "voter1@example.com", "weight": 4}]');

  perform tests.assert_raises('an invitee added later needs a weight',
    format('select invite_voter(%L, %L)', v_poll, 'voter2@example.com'),
    'Give voter2@example.com a weight');
  perform invite_voter(v_poll, 'voter2@example.com', null, 1.5);
  perform tests.assert_eq('and gets the one given',
    (select weight from carried_weights where poll_id = v_poll and voter = 'voter2@example.com'), 1.5);
  perform tests.assert_raises('which follows a weight''s rules',
    format('select invite_voter(%L, %L, null, 0)', v_poll, 'voter3@example.com'),
    'must be more than 0');

  perform uninvite_voter(v_poll, 'voter2@example.com');
  perform tests.assert_eq('taking them off takes their weight',
    (select count(*)::int from carried_weights where poll_id = v_poll and voter = 'voter2@example.com'), 0);
  perform invite_voter(v_poll, 'voter2@example.com', null, 2);
  perform tests.assert_eq('so inviting them again gives a new one',
    (select weight from carried_weights where poll_id = v_poll and voter = 'voter2@example.com'), 2::numeric);

  v_plain := create_poll('Plain', null, array['a', 'b'], array['voter1@example.com'], 'invite',
    true, true, null, false, 'option', null, null, null);
  perform tests.assert_raises('a poll that weighs nobody takes no weight',
    format('select invite_voter(%L, %L, null, 2)', v_plain, 'voter2@example.com'),
    'does not weigh its voters');
end $$;

-- Which questions may weigh their voters, and with what list.
do $$
declare
  v_one jsonb := '[{"voter": "voter1@example.com", "weight": 2}]';
  v_open jsonb := '[{"voter": "Ana", "weight": 2}]';
begin
  perform tests.sign_in('creator@example.com');

  perform tests.assert_raises('every invitee needs a weight',
    format('select create_poll(%L, null, array[%L, %L], array[%L, %L], %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'voter1@example.com', 'voter2@example.com', 'invite', 'option', v_one),
    'Give voter2@example.com a weight');
  perform tests.assert_raises('a consensus cannot weigh its voters',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'consensus', v_open),
    'can weigh its voters');
  perform tests.assert_raises('nor an assignment',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'assignment', v_open),
    'can weigh its voters');
  perform tests.assert_raises('nor a budget',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, 10, %L, array[1, 1]::numeric[])',
      'P', 'a', 'b', 'open', 'budget', v_open),
    'can weigh its voters');
  perform tests.assert_raises('voters hidden is refused',
    format('select create_poll(%L, null, array[%L, %L], null, %L, false, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'option', v_open),
    'shows who voted and publishes the ballots');
  perform tests.assert_raises('as is ballots private',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, false, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'option', v_open),
    'shows who voted and publishes the ballots');
  perform tests.assert_raises('and so is both, which a sequence would take',
    format('select create_poll(%L, null, array[%L, %L], null, %L, false, false, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'option', v_open),
    'shows who voted and publishes the ballots');
  perform tests.assert_raises('one list is one variant',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'option', '[{"voter": "Ana", "weight": 2}, {"voter": "Ben", "given": 1}]'),
    'Give every voter a weight, or every voter the stars');
  perform tests.assert_raises('a weight is above 0',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'option', '[{"voter": "Ana", "weight": 0}]'),
    'The weight of Ana must be more than 0');
  perform tests.assert_raises('to two places',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'option', '[{"voter": "Ana", "weight": 1.005}]'),
    'to two decimal places');
  perform tests.assert_raises('and no more than a billion',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'option', '[{"voter": "Ana", "weight": 1000000000.01}]'),
    'at most 1,000,000,000');
  perform tests.assert_raises('and is a number',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'option', '[{"voter": "Ana", "weight": "lots"}]'),
    'must be a number');

  perform tests.assert_raises('fractional winners still cannot be sequential',
    format('select create_poll(%L, null, array[%L, %L], null, %L, true, true, null, false, %L, null, null, %L)',
      'P', 'a', 'b', 'open', 'fractional', '[{"voter": "Ana", "given": 2}]'),
    'Only a question decided by STAR');

  perform tests.assert_eq('nobody calls the weight claim',
    has_function_privilege('authenticated', 'public.claim_voter_weight(uuid, text)', 'execute')
      or has_function_privilege('anon', 'public.claim_voter_weight(uuid, text)', 'execute'),
    false);
  perform tests.assert_eq('nor asks which polls weigh',
    has_function_privilege('anon', 'public.poll_weighs_voters(uuid)', 'execute'), false);
  perform tests.assert_eq('the creator''s read is for accounts only',
    has_function_privilege('anon', 'public.get_poll_voter_weights(uuid)', 'execute'), false);
end $$;

rollback;
