-- A poll's settings may change until somebody answers it.
--
-- update_poll_settings changes who can vote, whether voters are shown and
-- ballots published, where the options come from and whether results show
-- live, on every question at once, while no question holds a ballot or a
-- confirmation and none is closed. What is under test: each change lands on
-- the whole group; what each change takes with it (the invite list, names,
-- the collecting stage); the combinations creation refuses are refused here
-- too; and the first answer, or a close, freezes the lot.

begin;

do $$
declare
  v_questions uuid[];
  v_q1 uuid;
  v_q2 uuid;
  v_named uuid;
  v_soliciting uuid;
  v_sequential uuid;
  v_assignment uuid;
  v_anon uuid;
  v_page jsonb;
begin
  v_questions := tests.seed_group(
    array[
      row('Where should we eat?', array['Pizza', 'Salad'])::tests.question,
      row('What time?',           array['Noon', 'One'])::tests.question
    ],
    array['voter1@example.com', 'voter2@example.com']);
  v_q1 := v_questions[1];
  v_q2 := v_questions[2];

  -- ---- what the creator's page is told ---------------------------------------

  perform tests.sign_in('creator@example.com');
  v_page := poll_page(v_q2);
  perform tests.assert_eq('the creator''s page says the settings can change',
    (v_page -> 'settings' ->> 'editable')::boolean, true);

  perform tests.sign_in('voter1@example.com');
  perform tests.assert_eq('an invitee''s page carries no settings',
    poll_page(v_q1) -> 'settings', 'null'::jsonb);

  perform tests.assert_raises('and an invitee cannot change them',
    format('select update_poll_settings(%L, %L, true, false, false, false)', v_q1, 'invite'),
    'Poll not found');

  -- ---- the whole group, from any question ------------------------------------

  perform tests.sign_in('creator@example.com');
  perform update_poll_settings(v_q2, 'invite', false, true, false, false);

  perform tests.assert_eq('a change made on one question is on every question',
    (select array_agg(show_voters::text || '/' || show_ballots::text order by question_position)
       from polls where id = any(v_questions)),
    array['false/true', 'false/true']);

  -- ---- becoming open takes the invite list with it ----------------------------

  perform update_poll_settings(v_q1, 'open', false, true, false, false);

  perform tests.assert_eq('an invite poll made open is open on every question',
    (select array_agg(mode order by question_position) from polls where id = any(v_questions)),
    array['open', 'open']);
  perform tests.assert_eq('and has no invite list left',
    (select count(*)::int from invited_voters where poll_id = any(v_questions)), 0);

  perform tests.sign_out();
  perform tests.assert_eq('anybody holding the link can now read it',
    poll_page(v_q1) ->> 'kind', 'open');

  -- And back: an invite poll with nobody on its list yet, which the creator
  -- fills from the roster as on any invite poll.
  perform tests.sign_in('creator@example.com');
  perform update_poll_settings(v_q1, 'invite', true, false, false, false);
  perform invite_voter(v_q1, 'voter3@example.com');
  perform tests.assert_eq('an open poll made invite takes invitees on every question',
    (select count(*)::int from invited_voters
      where poll_id = any(v_questions) and email = 'voter3@example.com'), 2);

  -- ---- the combinations creation refuses ---------------------------------------

  perform tests.assert_raises('live results show voters and ballots or neither',
    format('select update_poll_settings(%L, %L, true, false, false, true)', v_q1, 'invite'),
    'shows both who voted and the ballots, or neither');
  perform update_poll_settings(v_q1, 'invite', true, true, false, true);
  perform tests.assert_eq('and with both shown they are allowed',
    (select bool_and(live_results) from polls where id = any(v_questions)), true);

  perform tests.assert_raises('a mode the app does not have is refused',
    format('select update_poll_settings(%L, %L, true, true, false, false)', v_q1, 'secret'),
    'Unknown poll mode');

  -- An anonymous account cannot send invitations.
  v_anon := tests.sign_in_anonymously();
  v_q1 := create_poll('Anonymous', null, array['A', 'B'], null, 'open');
  perform tests.assert_raises('a poll made without an account cannot become an invite poll',
    format('select update_poll_settings(%L, %L, true, false, false, false)', v_q1, 'invite'),
    'Sign in to invite people by email');
  v_q1 := v_questions[1];

  perform tests.sign_in('creator@example.com');
  v_assignment := create_poll('Chores', null, array['Dishes', 'Bins'], array['voter1@example.com'],
    'invite', true, false, null, false, 'assignment');
  perform tests.assert_raises('an assignment cannot hide who voted',
    format('select update_poll_settings(%L, %L, false, false, false, false)', v_assignment, 'invite'),
    'must show who voted');

  v_sequential := create_poll('Sequel', null, array['A', 'B'], array['voter1@example.com'],
    'invite', true, true, null, false, 'option', null, null,
    '[{"voter": "voter1@example.com", "given": 3}]'::jsonb);
  perform tests.assert_raises('a sequential poll shows both or neither',
    format('select update_poll_settings(%L, %L, true, false, false, false)', v_sequential, 'invite'),
    'shows both who voted and the ballots, or neither');
  perform tests.assert_raises('and keeps who can vote, since its voters are addresses',
    format('select update_poll_settings(%L, %L, true, true, false, false)', v_sequential, 'open'),
    'lists its voters by address, so who can vote cannot change');
  perform update_poll_settings(v_sequential, 'invite', false, false, false, false);
  perform tests.assert_eq('but can hide both',
    (select show_voters or show_ballots from polls where id = v_sequential), false);

  -- ---- names ----------------------------------------------------------------

  v_named := create_poll('Named', null, array['A', 'B'],
    array['voter1@example.com', 'voter2@example.com'], 'invite', true, false, null, false,
    'option', null, null, null, null,
    '{"voter1@example.com": "Ann", "voter2@example.com": "Bo"}'::jsonb);

  perform update_poll_settings(v_named, 'invite', false, false, false, false);
  perform tests.assert_eq('hiding voters drops their names',
    (select count(*)::int from invited_voters where poll_id = v_named and name is not null), 0);

  perform tests.assert_raises('names are all or none, as at creation',
    format('select update_poll_settings(%L, %L, true, false, false, false, %L)', v_named, 'invite',
      '{"voter1@example.com": "Ann"}'),
    'Give every voter a name');
  perform update_poll_settings(v_named, 'invite', true, false, false, false,
    '{"voter1@example.com": "Ann", "voter2@example.com": "Cy"}'::jsonb);
  perform tests.assert_eq('showing voters can name them',
    (select array_agg(name order by email) from invited_voters where poll_id = v_named),
    array['Ann', 'Cy']);

  -- ---- where the options come from -------------------------------------------

  v_soliciting := create_poll('Ideas', null, array[]::text[], array['voter1@example.com'],
    'invite', true, false, null, true);
  perform tests.assert_raises('a list stops collecting only with two options on it',
    format('select update_poll_settings(%L, %L, true, false, false, false)', v_soliciting, 'invite'),
    'Add at least two options');

  perform suggest_options(v_soliciting, '[{"name": "Tea"}, {"name": "Coffee"}]'::jsonb);
  perform update_poll_settings(v_soliciting, 'invite', true, false, false, false);
  perform tests.assert_eq('and then it is a ballot',
    (select soliciting from poll_status(v_soliciting)), false);

  perform update_poll_settings(v_soliciting, 'invite', true, false, true, false);
  perform tests.assert_eq('and it can go back to collecting',
    (select soliciting from poll_status(v_soliciting)), true);

  -- ---- the first answer freezes it --------------------------------------------

  perform tests.sign_in('voter1@example.com');
  perform confirm_options(v_soliciting);
  perform tests.sign_in('creator@example.com');
  perform tests.assert_eq('a confirmation freezes the settings',
    (poll_page(v_soliciting) -> 'settings' ->> 'editable')::boolean, false);
  perform tests.assert_raises('and they are refused',
    format('select update_poll_settings(%L, %L, true, false, false, false)', v_soliciting, 'invite'),
    'Somebody has already answered this poll');

  perform tests.sign_in('voter3@example.com');
  perform tests.cast_ballot(v_q2, array[5, 0]);
  perform tests.sign_in('creator@example.com');
  perform tests.assert_raises('a ballot on any question freezes the whole poll',
    format('select update_poll_settings(%L, %L, true, true, false, false)', v_q1, 'invite'),
    'Somebody has already answered this poll');

  perform close_poll(v_assignment);
  perform tests.assert_raises('and so does closing it',
    format('select update_poll_settings(%L, %L, true, false, false, false)', v_assignment, 'invite'),
    'Somebody has already answered this poll');

  -- ---- one writer at a time, and nobody else -----------------------------------

  perform tests.assert_eq('the function is not executable by anon',
    has_function_privilege('anon',
      'update_poll_settings(uuid, text, boolean, boolean, boolean, boolean, jsonb)', 'execute'),
    false);
end $$;

rollback;
