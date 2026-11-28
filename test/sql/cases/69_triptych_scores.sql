-- Triptych's community scores (see 0122_triptych_scores.sql): a table this app
-- hosts for another one and never reads. What is recorded, what is refused,
-- what the summary says, and that the table is reachable only through its
-- two functions.

begin;

do $$
declare
  v_summary jsonb;
  p1 uuid := gen_random_uuid();
  p2 uuid := gen_random_uuid();
  p3 uuid := gen_random_uuid();
begin
  -- ---- who may call what ----------------------------------------------------

  perform tests.assert_eq('a player with no account may record a game',
    has_function_privilege('anon', 'public.triptych_submit_score(date, uuid, boolean[])', 'execute'),
    true);
  perform tests.assert_eq('and read the summary',
    has_function_privilege('anon', 'public.triptych_score_summary(date)', 'execute'), true);
  perform tests.assert_eq('but not read the table past the function',
    has_table_privilege('anon', 'public.triptych_scores', 'select')
      or has_table_privilege('authenticated', 'public.triptych_scores', 'select'), false);
  perform tests.assert_eq('nor write to it',
    has_table_privilege('anon', 'public.triptych_scores', 'insert')
      or has_table_privilege('authenticated', 'public.triptych_scores', 'update')
      or has_table_privilege('anon', 'public.triptych_scores', 'delete'), false);

  -- ---- an empty puzzle -----------------------------------------------------

  v_summary := triptych_score_summary('2026-11-27');
  perform tests.assert_eq('nobody has played yet',
    v_summary, '{"players": 0, "scores": {}, "correct": [0,0,0,0,0,0,0,0,0,0]}'::jsonb);

  -- ---- games go in ---------------------------------------------------------

  perform triptych_submit_score('2026-11-27', p1, array[true,true,true,true,true,true,true,true,true,true]);
  perform triptych_submit_score('2026-11-27', p2, array[true,false,true,false,true,false,false,false,false,false]);
  perform triptych_submit_score('2026-11-27', p3, array[true,false,true,false,true,false,false,false,false,false]);
  -- A second finish from the same device, as from the archive, changes nothing.
  perform triptych_submit_score('2026-11-27', p1, array[false,false,false,false,false,false,false,false,false,false]);

  perform tests.assert_eq('the score is counted from the answers',
    (select score from triptych_scores where player_id = p1), 10::smallint);
  perform tests.assert_eq('and the first finish stands',
    (select count(*)::int from triptych_scores where player_id = p1), 1);

  v_summary := triptych_score_summary('2026-11-27');
  perform tests.assert_eq('three players', (v_summary ->> 'players')::int, 3);
  perform tests.assert_eq('scores by how many reached them',
    v_summary -> 'scores', '{"3": 2, "10": 1}'::jsonb);
  perform tests.assert_eq('and each answer by how many got it right',
    v_summary -> 'correct', '[3,1,3,1,3,1,1,1,1,1]'::jsonb);
  perform tests.assert_eq('another puzzle is untouched',
    (triptych_score_summary('2026-11-28') ->> 'players')::int, 0);

  -- ---- what is refused -----------------------------------------------------

  perform tests.assert_raises('a game short of ten answers',
    $q$ select triptych_submit_score('2026-11-27', gen_random_uuid(), array[true,false]) $q$,
    'exactly ten answers');
  perform tests.assert_raises('an answer left blank',
    $q$ select triptych_submit_score('2026-11-27', gen_random_uuid(),
          array[true,null,true,true,true,true,true,true,true,true]) $q$,
    'exactly ten answers');
  perform tests.assert_raises('a day before the first puzzle',
    $q$ select triptych_submit_score('2026-01-01', gen_random_uuid(),
          array[true,true,true,true,true,true,true,true,true,true]) $q$,
    'no puzzle');
  perform tests.assert_raises('a day that has not come anywhere yet',
    $q$ select triptych_submit_score(current_date + 3, gen_random_uuid(),
          array[true,true,true,true,true,true,true,true,true,true]) $q$,
    'no puzzle');
  perform tests.assert_raises('a game with no player',
    $q$ select triptych_submit_score('2026-11-27', null,
          array[true,true,true,true,true,true,true,true,true,true]) $q$,
    'are required');
end $$;

rollback;
