-- The home page's "Used for N polls and counting".
--
-- poll_count() is a running total, not a count of rows: making a poll adds
-- one, a group of questions adds one, and nothing takes any away -- not an
-- edit, not Delete poll, not the nightly purge. Each poll made tells the
-- poll-count topic, which anybody may listen on, and poll_count() answers a
-- reader with no session.

begin;

-- One question of update_poll's p_questions, as the form sends it.
create function pg_temp.q(p_title text, p_options text[])
returns jsonb language sql as $$
  select jsonb_build_object(
    'title', p_title,
    'kind', 'option',
    'options', (select jsonb_agg(jsonb_build_object('name', o)) from unnest(p_options) o));
$$;

do $$
declare
  v_start bigint := poll_count();
  v_poll uuid;
  v_group uuid[];
  v_old uuid;
begin
  -- ---- making polls -----------------------------------------------------------

  perform tests.forget_signals();
  v_poll := tests.seed_poll(array['Apple', 'Banana'], array[[5, 0]]);
  perform tests.assert_eq('a poll made adds one', poll_count(), v_start + 1);
  perform tests.assert_eq('and tells the poll-count topic, once',
    tests.signals('poll-count'), 1);

  v_group := tests.seed_group(array[
    row('Lunch', array['Pizza', 'Salad'])::tests.question,
    row('Time',  array['Noon',  'One'])::tests.question,
    row('Where', array['Here',  'There'])::tests.question
  ], array['voter1@example.com']);
  perform tests.assert_eq('a poll of three questions adds one',
    poll_count(), v_start + 2);

  -- ---- nothing takes one away ------------------------------------------------

  perform tests.sign_in('creator@example.com');
  perform update_poll(v_group[1], 'Lunch and more', null,
    jsonb_build_array(
      pg_temp.q('Lunch', array['Pizza', 'Salad']),
      pg_temp.q('Time', array['Noon', 'One']),
      pg_temp.q('Where', array['Here', 'There']),
      pg_temp.q('Who pays', array['Me', 'You'])),
    array['voter1@example.com'], 'invite', true, false, false, false);
  perform tests.assert_eq('an edit that adds a question adds nothing',
    poll_count(), v_start + 2);

  perform update_poll(v_group[1], 'Just lunch', null,
    jsonb_build_array(pg_temp.q(null, array['Pizza', 'Salad'])),
    array['voter1@example.com'], 'invite', true, false, false, false);
  perform tests.assert_eq('nor does one that leaves one question',
    poll_count(), v_start + 2);

  delete from polls where id = v_poll;
  perform tests.assert_eq('deleting a poll takes nothing away',
    poll_count(), v_start + 2);

  v_old := tests.seed_poll(array['Apple', 'Banana'], array[[5, 1]], 'Made last spring');
  perform tests.age_poll(v_old, interval '7 months');
  perform purge_old_polls();
  perform tests.assert_eq('nor does the purge',
    (select count(*)::int from polls where id = v_old), 0);
  perform tests.assert_eq('which leaves the count where the poll put it',
    poll_count(), v_start + 3);

  -- ---- a missing row starts again --------------------------------------------

  delete from poll_stats;
  perform tests.assert_eq('with no row the count reads 0', poll_count(), 0::bigint);
  perform tests.seed_poll(array['Apple', 'Banana'], array[[5, 0]]);
  perform tests.assert_eq('and the next poll starts it again', poll_count(), 1::bigint);

  -- ---- who may read it --------------------------------------------------------

  perform tests.assert_eq('a reader with no session may ask the count',
    has_function_privilege('anon', 'public.poll_count()', 'execute'), true);
  perform tests.assert_eq('but not read the table',
    has_table_privilege('anon', 'public.poll_stats', 'select')
      or has_table_privilege('authenticated', 'public.poll_stats', 'select'), false);
  perform tests.assert_eq('nor call the trigger''s function',
    has_function_privilege('anon', 'public.count_poll_created()', 'execute')
      or has_function_privilege('authenticated', 'public.count_poll_created()', 'execute'),
    false);
end $$;

rollback;
