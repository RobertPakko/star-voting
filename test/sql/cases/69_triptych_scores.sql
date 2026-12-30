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
  p4 uuid := gen_random_uuid();
  p5 uuid := gen_random_uuid();
begin
  -- ---- who may call what ----------------------------------------------------

  perform tests.assert_eq('a player with no account may record a game',
    has_function_privilege('anon', 'public.triptych_submit_score(date, uuid, boolean[], boolean[])', 'execute'),
    true);
  -- Recreating a function hands it to PUBLIC unless the migration takes it back.
  perform tests.assert_eq('by a grant of its own, not one to PUBLIC',
    (select exists (
       select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
        where p.oid = 'public.triptych_submit_score(date, uuid, boolean[], boolean[])'::regprocedure
          and a.grantee = 0)), false);
  perform tests.assert_eq('and there is one function of that name, so three arguments are not ambiguous',
    (select count(*)::int from pg_proc
      where pronamespace = 'public'::regnamespace and proname = 'triptych_submit_score'), 1);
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
    v_summary, '{"players": 0, "scores": {}, "half_points": {}, "correct": [0,0,0,0,0,0,0,0,0,0]}'::jsonb);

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

  -- ---- near misses ---------------------------------------------------------

  -- Everything above was sent with three arguments, as an old client does.
  perform tests.assert_eq('a game sent without near misses has none',
    (select count(*)::int from triptych_scores where close = '{f,f,f,f,f}'), 3);
  perform tests.assert_eq('so its half points are twice its score',
    v_summary -> 'half_points', '{"6": 2, "20": 1}'::jsonb);

  -- Three right and one near miss, 3.5 points; then three right and two, 4.
  perform triptych_submit_score('2026-11-29', p1,
    array[true,false,true,false,true,false,false,false,false,false],
    array[true,false,false,false,false]);
  perform triptych_submit_score('2026-11-29', p2,
    array[true,false,true,false,true,false,false,false,false,false],
    array[false,false,false,false,true]);
  perform triptych_submit_score('2026-11-29', p3,
    array[true,false,true,false,true,false,false,false,false,false],
    array[false,true,true,false,false]);
  -- A near miss in one round beside a right movement in the others.
  perform triptych_submit_score('2026-11-29', p4,
    array[true,true,true,true,true,false,true,true,true,true],
    array[false,false,true,false,false]);
  perform triptych_submit_score('2026-11-29', p5,
    array[true,true,true,true,true,true,true,true,true,true]);
  -- The first finish stands for near misses too.
  perform triptych_submit_score('2026-11-29', p5,
    array[true,false,true,true,true,true,true,true,true,true],
    array[true,false,false,false,false]);

  perform tests.assert_eq('the near misses are kept by round',
    (select close from triptych_scores where puzzle_date = '2026-11-29' and player_id = p3),
    '{f,t,t,f,f}'::boolean[]);

  v_summary := triptych_score_summary('2026-11-29');
  perform tests.assert_eq('each near miss is worth one half point',
    v_summary -> 'half_points', '{"7": 2, "8": 1, "19": 1, "20": 1}'::jsonb);
  perform tests.assert_eq('and adds nothing to the whole scores',
    v_summary -> 'scores', '{"3": 3, "9": 1, "10": 1}'::jsonb);
  perform tests.assert_eq('nor to the right answers',
    v_summary -> 'correct', '[5,2,5,2,5,1,2,2,2,2]'::jsonb);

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
  perform tests.assert_raises('near misses for fewer than five rounds',
    $q$ select triptych_submit_score('2026-11-27', gen_random_uuid(),
          array_fill(false, array[10]), array[true,false,false,false]) $q$,
    'exactly five near-miss flags');
  perform tests.assert_raises('or for more than five',
    $q$ select triptych_submit_score('2026-11-27', gen_random_uuid(),
          array_fill(false, array[10]), array[true,false,false,false,false,false]) $q$,
    'exactly five near-miss flags');
  perform tests.assert_raises('a near miss left blank',
    $q$ select triptych_submit_score('2026-11-27', gen_random_uuid(),
          array_fill(false, array[10]), array[true,null,false,false,false]) $q$,
    'exactly five near-miss flags');
  perform tests.assert_raises('no near misses at all, said as null',
    $q$ select triptych_submit_score('2026-11-27', gen_random_uuid(),
          array_fill(false, array[10]), null) $q$,
    'exactly five near-miss flags');
  -- Round 4's movement is the eighth answer.
  perform tests.assert_raises('a movement both right and a near miss',
    $q$ select triptych_submit_score('2026-11-27', gen_random_uuid(),
          array[false,false,false,false,false,false,false,true,false,false],
          array[false,false,false,true,false]) $q$,
    'both correct and a near miss');
end $$;

rollback;
