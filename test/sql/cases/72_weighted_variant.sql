-- The Weighted variant: any finished question with a published, named sheet
-- counted as though it had been a weighted poll, with a weight typed beside
-- each ballot.
--
-- The ballots and weights are 66_weighted_voters' (the six friends, the
-- first weighted 2 and the fourth 3), whose expected values are worked by
-- hand there:
--
--            pizza tacos sushi   weight
--   friend 1   5     4     0       2
--   friend 2   5     4     1       1
--   friend 3   5     2     0       1
--   friend 4   0     3     3       3
--   friend 5   0     3     5       1
--   friend 6   1     1     5       1
--
-- Weighed, the best option is tacos (27 to pizza's 21, a level runoff going
-- to the higher total), where the plain count elects pizza; proportional
-- winners are tacos, sushi, pizza; and multiple winners put sushi second,
-- 5 to 4 over pizza. Every count is checked against a question made weighted
-- with the same voters, which is what the variant promises to be.

begin;

do $$
declare
  v_emails text[] := array['voter1@example.com', 'voter2@example.com', 'voter3@example.com',
                           'voter4@example.com', 'voter5@example.com', 'voter6@example.com'];
  v_ballots int[][] := array[[5, 4, 0], [5, 4, 1], [5, 2, 0], [0, 3, 3], [0, 3, 5], [1, 1, 5]];
  v_weights numeric[] := array[2, 1, 1, 3, 1, 1];
  v_private uuid;
  v_named uuid;
  v_weighted uuid;
  v_sequential uuid;
  s jsonb;
  m jsonb;
  i int;
begin
  perform tests.sign_in('creator@example.com');
  v_private := create_poll('Dinner, private', null, array['pizza', 'tacos', 'sushi'], v_emails,
    'invite', true, false);
  v_named := create_poll('Dinner', null, array['pizza', 'tacos', 'sushi'], v_emails,
    'invite', true, true);
  v_weighted := create_poll('Dinner, weighted', null, array['pizza', 'tacos', 'sushi'], v_emails,
    'invite', true, true, null, false, 'option', null, null,
    '[{"voter": "voter1@example.com", "weight": 2}, {"voter": "voter2@example.com", "weight": 1},
      {"voter": "voter3@example.com", "weight": 1}, {"voter": "voter4@example.com", "weight": 3},
      {"voter": "voter5@example.com", "weight": 1}, {"voter": "voter6@example.com", "weight": 1}]');
  v_sequential := create_poll('Dinner, sequential', null, array['pizza', 'tacos', 'sushi'], v_emails,
    'invite', true, true, null, false, 'option', null, null,
    '[{"voter": "voter1@example.com", "given": 1}]');
  for i in 1 .. 6 loop
    perform tests.sign_in(v_emails[i]);
    perform tests.cast_ballot(v_private, array[v_ballots[i][1], v_ballots[i][2], v_ballots[i][3]]);
    perform tests.cast_ballot(v_named, array[v_ballots[i][1], v_ballots[i][2], v_ballots[i][3]]);
    perform tests.cast_ballot(v_weighted, array[v_ballots[i][1], v_ballots[i][2], v_ballots[i][3]]);
    perform tests.cast_ballot(v_sequential, array[v_ballots[i][1], v_ballots[i][2], v_ballots[i][3]]);
  end loop;
  perform tests.sign_in('creator@example.com');

  perform tests.assert_eq('the sheet is in the order the weights are given in',
    (select array_agg(x ->> 'voter') from jsonb_array_elements(poll_ballots(v_named) -> 'ballots') x),
    v_emails);

  s := get_poll_weighted(v_named, 'option', v_weights);
  perform tests.assert_eq('weighed, the best option is tacos', tests.placed_at(s, 1), array['tacos']);
  perform tests.assert_eq('as a question with those weighted voters says',
    tests.winner(get_poll_results(v_weighted)), 'tacos');
  perform tests.assert_eq('on its weighted total of 27',
    (s #>> '{0,options,0,total_score}')::numeric, 27::numeric);
  perform tests.assert_eq('multiple winners put sushi second, as the weighted question does',
    tests.placed_at(get_poll_weighted(v_named, 'ranking', v_weights), 2),
    tests.placed_at(get_poll_ranking(v_weighted), 2));

  m := get_poll_weighted(v_named, 'multiple', v_weights);
  perform tests.assert_eq('proportional winners: tacos first', tests.placed_at(m, 1), array['tacos']);
  perform tests.assert_eq('sushi second', tests.placed_at(m, 2), array['sushi']);
  perform tests.assert_eq('pizza third', tests.placed_at(m, 3), array['pizza']);
  perform tests.assert_eq('at the weighted question''s strengths',
    (select (o ->> 'total_score')::numeric
     from jsonb_array_elements(m) x, jsonb_array_elements(x -> 'options') o
     where (x ->> 'place')::int = 2),
    13.472222);

  perform tests.assert_eq('fractional winners give the weighted question''s shares',
    (select array_agg(round((x ->> 'share')::numeric, 4) order by x ->> 'name')
     from jsonb_array_elements(get_poll_weighted(v_named, 'fractional', v_weights)) x),
    (select array_agg(round((x ->> 'share')::numeric, 4) order by x ->> 'name')
     from jsonb_array_elements(get_poll_fractional_winners(v_weighted, '{}')) x));
  perform tests.assert_eq('which are not the unweighted shares',
    (select array_agg(round((x ->> 'share')::numeric, 4) order by x ->> 'name')
     from jsonb_array_elements(get_poll_weighted(v_named, 'fractional', v_weights)) x)
    = (select array_agg(round((x ->> 'share')::numeric, 4) order by x ->> 'name')
       from jsonb_array_elements(get_poll_fractional_winners(v_named, '{}')) x),
    false);

  perform tests.assert_eq('weights of one are the plain count',
    tests.placed_at(get_poll_weighted(v_named, 'option', array[1, 1, 1, 1, 1, 1]), 1),
    array['pizza']);
  perform tests.assert_eq('nothing stays weighed afterwards',
    tests.placed_at(get_poll_ranking(v_named), 1), array['pizza']);
  perform tests.assert_eq('and the poll itself is not weighted',
    (get_poll_results(v_named) ->> 'weighted')::boolean, false);
  perform tests.assert_eq('nor is its sheet',
    (select count(*)::int from jsonb_array_elements(poll_ballots(v_named) -> 'ballots') b where b ? 'weight'),
    0);

  perform tests.assert_raises('every ballot needs a weight',
    format('select get_poll_weighted(%L, %L, array[1, 2])', v_named, 'option'),
    'Give every ballot a weight');
  perform tests.assert_raises('above 0',
    format('select get_poll_weighted(%L, %L, array[1, 1, 1, 1, 1, 0])', v_named, 'option'),
    'A weight must be more than 0');
  perform tests.assert_raises('to two places',
    format('select get_poll_weighted(%L, %L, array[1, 1, 1, 1, 1, 1.005])', v_named, 'option'),
    'to two decimal places');
  perform tests.assert_raises('only for a result that reads weights',
    format('select get_poll_weighted(%L, %L, %L::numeric[])', v_named, 'consensus', v_weights),
    'Only the best option, multiple winners, proportional winners or fractional winners can be counted as a weighted poll');
  perform tests.assert_raises('only where the sheet names every ballot already',
    format('select get_poll_weighted(%L, %L, %L::numeric[])', v_private, 'option', v_weights),
    'Only a poll that publishes its ballots with names on them can be counted as a weighted poll');
  perform tests.assert_raises('not on a question whose voters are weighted already',
    format('select get_poll_weighted(%L, %L, %L::numeric[])', v_weighted, 'option', v_weights),
    'already carry weights');
  perform tests.assert_raises('nor on a sequential one',
    format('select get_poll_weighted(%L, %L, %L::numeric[])', v_sequential, 'option', v_weights),
    'already carry weights');

  perform tests.assert_eq('the count itself is not callable',
    has_function_privilege('authenticated', 'poll_weighted(uuid, text, numeric[])', 'execute'), false);
  perform tests.assert_eq('the link door is',
    has_function_privilege('anon', 'open_poll_weighted(uuid, text, numeric[])', 'execute'), true);
  perform tests.assert_eq('the account door is not anon''s',
    has_function_privilege('anon', 'get_poll_weighted(uuid, text, numeric[])', 'execute'), false);
  perform tests.assert_eq('nor is the setting it reads',
    has_function_privilege('authenticated', 'ballot_weight(uuid)', 'execute'), false);
end $$;

rollback;
