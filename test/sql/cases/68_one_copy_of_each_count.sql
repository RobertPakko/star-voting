-- One copy of each count: the rules that used to be written twice.
--
-- What makes a ballot's scores valid is one function, check_scores, on all
-- four ballot paths; before, the two submit paths had their own copy, which
-- let a ballot name one option twice and failed on the scores table's unique
-- constraint rather than saying why. Each refusal leaves no ballot behind.
--
-- The STAR round is one function: an unweighted poll runs the weighted round
-- at weight one, and its figures are still whole numbers.
--
-- The Nash solver is one function: fractional winners is the capped solver
-- with a cap of the whole on every option. Where every voter wants only one
-- option, that option takes the whole share, which is the case that once
-- divided by zero; a budget count reaches the same state when that option
-- costs the whole budget.

begin;

do $$
declare
  v_poll uuid;
  v_open uuid;
  v_other uuid;
  v_a uuid;
  v_b uuid;
  v_oa uuid;
  v_ob uuid;
  v_foreign uuid;
  v_tally jsonb;
  b jsonb;
begin
  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Lunch', null, array['Pizza', 'Sushi'],
                        array['voter1@example.com'], 'invite', true, false);
  v_open := create_poll('Films', null, array['Heat', 'Up'], null, 'open', true, false);
  v_other := create_poll('Dinner', null, array['Curry', 'Ramen'],
                         array['voter1@example.com'], 'invite', true, false);
  select id into v_a from candidates where poll_id = v_poll and name = 'Pizza';
  select id into v_b from candidates where poll_id = v_poll and name = 'Sushi';
  select id into v_oa from candidates where poll_id = v_open and name = 'Heat';
  select id into v_ob from candidates where poll_id = v_open and name = 'Up';
  select id into v_foreign from candidates where poll_id = v_other and name = 'Curry';

  perform tests.sign_in('voter1@example.com');

  perform tests.assert_raises('an invite ballot naming one option twice is refused in words',
    format('select submit_ballot(%L, %L)', v_poll, jsonb_build_array(
      jsonb_build_object('candidate_id', v_a, 'score', 5),
      jsonb_build_object('candidate_id', v_a, 'score', 1))),
    'Must submit a score for every option');
  perform tests.assert_raises('a score out of range',
    format('select submit_ballot(%L, %L)', v_poll, jsonb_build_array(
      jsonb_build_object('candidate_id', v_a, 'score', 6),
      jsonb_build_object('candidate_id', v_b, 'score', 1))),
    'Score must be between 0 and 5');
  perform tests.assert_raises('another poll''s option',
    format('select submit_ballot(%L, %L)', v_poll, jsonb_build_array(
      jsonb_build_object('candidate_id', v_a, 'score', 5),
      jsonb_build_object('candidate_id', v_foreign, 'score', 1))),
    'Invalid option for this poll');
  perform tests.assert_eq('and none of them left a ballot',
    (select count(*) from ballots where poll_id = v_poll)::int, 0);

  perform tests.sign_out();
  perform tests.assert_raises('a link ballot naming one option twice is refused in words',
    format('select open_poll_submit(%L, %L, %L, %L)', v_open, jsonb_build_array(
      jsonb_build_object('candidate_id', v_oa, 'score', 5),
      jsonb_build_object('candidate_id', v_oa, 'score', 1)), 'key-1', 'Sam'),
    'Must submit a score for every option');
  perform tests.assert_raises('a score out of range',
    format('select open_poll_submit(%L, %L, %L, %L)', v_open, jsonb_build_array(
      jsonb_build_object('candidate_id', v_oa, 'score', -1),
      jsonb_build_object('candidate_id', v_ob, 'score', 1)), 'key-1', 'Sam'),
    'Score must be between 0 and 5');
  perform tests.assert_raises('another poll''s option',
    format('select open_poll_submit(%L, %L, %L, %L)', v_open, jsonb_build_array(
      jsonb_build_object('candidate_id', v_oa, 'score', 5),
      jsonb_build_object('candidate_id', v_foreign, 'score', 1)), 'key-1', 'Sam'),
    'Invalid option for this poll');
  perform tests.assert_eq('and none of them left a ballot, or took the name',
    (select count(*) from ballots where poll_id = v_open)::int, 0);

  -- A good ballot goes in whole, and a revision naming an option twice is
  -- refused by the same rule.
  perform open_poll_submit(v_open, jsonb_build_array(
    jsonb_build_object('candidate_id', v_oa, 'score', 4),
    jsonb_build_object('candidate_id', v_ob, 'score', 2)), 'key-1', 'Sam');
  perform tests.assert_eq('a good ballot carries a score per option',
    (select array_agg(s.score::int order by c.name) from scores s
       join ballots bl on bl.id = s.ballot_id join candidates c on c.id = s.candidate_id
      where bl.poll_id = v_open), array[4, 2]);
  perform tests.assert_raises('a revision naming one option twice',
    format('select open_poll_revise(%L, %L, %L)', v_open, jsonb_build_array(
      jsonb_build_object('candidate_id', v_oa, 'score', 1),
      jsonb_build_object('candidate_id', v_oa, 'score', 1)), 'key-1'),
    'Must submit a score for every option');

  perform tests.assert_eq('the rule is internal',
    has_function_privilege('authenticated', 'public.check_scores(uuid, jsonb)', 'execute'), false);
  perform tests.assert_eq('to a link too',
    has_function_privilege('anon', 'public.check_scores(uuid, jsonb)', 'execute'), false);

  -- One STAR round. Three voters prefer A, so A wins on 10 stars to 9.
  v_poll := tests.seed_poll(array['A', 'B', 'C'],
    array[[5, 4, 0], [5, 0, 1], [0, 5, 3]]);
  perform close_poll(v_poll);
  v_tally := get_poll_results(v_poll);
  perform tests.assert_eq('an unweighted round still elects by STAR', tests.winner(v_tally), 'A');
  perform tests.assert_eq('its totals are whole numbers',
    (select o -> 'total_score' from jsonb_array_elements(v_tally -> 'options') o
      where o ->> 'name' = 'A'), '10'::jsonb);
  perform tests.assert_eq('and so is its runoff',
    v_tally #> '{runoff,prefers_a}', '2'::jsonb);
  perform tests.assert_eq('there is one round',
    to_regprocedure('public.star_round(uuid, uuid[])') is null, true);

  -- One solver. Every voter wants sushi alone: it takes the whole share.
  v_poll := tests.seed_poll(array['pizza', 'tacos', 'sushi'],
    array[[0, 3, 3], [0, 3, 5], [1, 1, 5]]);
  perform close_poll(v_poll);
  perform tests.assert_eq('the share goes to sushi whole',
    (select jsonb_object_agg(e ->> 'name', (e ->> 'share')::numeric)
       from jsonb_array_elements(get_poll_fractional_winners(v_poll)) e),
    '{"sushi": 1, "tacos": 0, "pizza": 0}'::jsonb);

  -- And with a budget. Sushi and tacos each cost the whole of it, and every
  -- voter gives sushi 5 and tacos 1, so each is served 5x + (1 - x) of the
  -- budget's worth, x going to sushi: largest at x = 1, sushi funded in full
  -- and tacos with nothing, which is the state that divided by zero.
  v_poll := tests.seed_poll(array['sushi', 'tacos'], array[[5, 1], [5, 1], [5, 1]]);
  perform close_poll(v_poll);
  b := get_poll_budget(v_poll, '{}',
    (select jsonb_object_agg(id, 100) from candidates where poll_id = v_poll), 100, 'fractional');
  perform tests.assert_eq('a budget funds sushi in full, at a cost of the whole budget',
    (select round((o ->> 'amount')::numeric, 3) from jsonb_array_elements(b -> 'options') o
      where o ->> 'name' = 'sushi'), 100.000);
end $$;

rollback;
