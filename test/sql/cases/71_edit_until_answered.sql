-- A poll can be edited until somebody answers it.
--
-- update_poll takes the whole create form -- title, description, invite list,
-- settings, and the questions in create_poll_group's shape -- and rewrites the
-- poll in place while no question holds a ballot or a confirmation and none is
-- closed. What is under test: questions are slots by position, with the first
-- row kept; options, invitees, names and listed voters follow the edit; only
-- people newly invited are emailed; every rule creation applies is applied;
-- and the first answer, or a close, freezes the lot.

begin;

-- One question of p_questions, as the form sends it.
create function pg_temp.q(p_title text, p_options text[], p_kind text default 'option')
returns jsonb language sql as $$
  select jsonb_build_object(
    'title', p_title,
    'kind', p_kind,
    'options', coalesce((select jsonb_agg(jsonb_build_object('name', o)) from unnest(p_options) o),
                        '[]'::jsonb));
$$;

do $$
declare
  v_poll uuid;
  v_q2 uuid;
  v_q3 uuid;
  v_ids uuid[];
  v_created timestamptz;
  v_sent int;
  v_anon uuid;
  v_open uuid;
  v_collect uuid;
begin
  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Dinner', null, array['Pizza', 'Salad'], array['voter1@example.com']);
  v_created := (select created_at from polls where id = v_poll);
  v_sent := (select sent from invitations_sent where account_id = auth.uid());

  -- ---- what the pages are told -----------------------------------------------

  perform tests.assert_eq('the creator''s page says the poll can be edited',
    (poll_page(v_poll) ->> 'editable')::boolean, true);

  perform tests.sign_in('voter1@example.com');
  perform tests.assert_eq('an invitee''s page does not',
    poll_page(v_poll) -> 'editable', 'null'::jsonb);
  perform tests.assert_raises('and an invitee cannot edit it',
    format('select update_poll(%L, %L, null, %L, null, %L, true, false, false, false)',
      v_poll, 'Dinner', jsonb_build_array(pg_temp.q(null, array['A', 'B'])), 'open'),
    'Poll not found');

  -- ---- one question becomes two ----------------------------------------------

  perform tests.sign_in('creator@example.com');
  perform update_poll(v_poll, 'Dinner and a film', 'Friday',
    jsonb_build_array(
      pg_temp.q('Where?', array['Pizza', 'Salad', 'Tacos']),
      pg_temp.q('Which film?', array['Up', 'Heat'])),
    array['voter1@example.com', 'voter2@example.com'], 'invite', true, false, false, false);

  v_ids := tests.group_questions(v_poll);
  perform tests.assert_eq('the poll keeps its first row, which is its link',
    v_ids[1], v_poll);
  perform tests.assert_eq('and now asks two questions',
    (select array_agg(question_title order by question_position) from polls where id = any(v_ids)),
    array['Where?', 'Which film?']);
  perform tests.assert_eq('each with its own options',
    (select array_agg(name order by sort_order) from candidates where poll_id = v_ids[2]),
    array['Up', 'Heat']);
  perform tests.assert_eq('the title and description are on every question',
    (select count(*)::int from polls
      where id = any(v_ids) and title = 'Dinner and a film' and description = 'Friday'), 2);
  perform tests.assert_eq('a question added keeps the poll''s retention date',
    (select created_at from polls where id = v_ids[2]), v_created);
  perform tests.assert_eq('the invite list is on every question',
    (select count(*)::int from invited_voters where poll_id = any(v_ids)), 4);
  perform tests.assert_eq('and only the person newly on it is invited',
    (select sent from invitations_sent where account_id = auth.uid()), v_sent + 1);

  -- ---- questions are slots by position ----------------------------------------

  perform update_poll(v_poll, 'Dinner and a film', null,
    jsonb_build_array(
      pg_temp.q('Where?', array['Pizza', 'Salad']),
      pg_temp.q('Which film?', array['Up', 'Heat']),
      pg_temp.q('Dessert?', array['Cake', 'Fruit'])),
    array['voter1@example.com', 'voter2@example.com'], 'invite', true, false, false, false);
  v_ids := tests.group_questions(v_poll);
  v_q2 := v_ids[2];
  v_q3 := v_ids[3];

  -- The second question removed: its row takes the third's content, and the
  -- third row goes.
  perform update_poll(v_poll, 'Dinner and a film', null,
    jsonb_build_array(
      pg_temp.q('Where?', array['Pizza', 'Salad']),
      pg_temp.q('Dessert?', array['Cake', 'Fruit'])),
    array['voter1@example.com', 'voter2@example.com'], 'invite', true, false, false, false);
  perform tests.assert_eq('removing a question moves the later ones up a slot',
    (select question_title from polls where id = v_q2), 'Dessert?');
  perform tests.assert_eq('and deletes the last row',
    (select count(*)::int from polls where id = v_q3), 0);

  -- Back to one question: no group of one.
  perform update_poll(v_poll, 'Dinner', null,
    jsonb_build_array(pg_temp.q('ignored', array['Pizza', 'Salad'], 'consensus')),
    array['voter1@example.com', 'voter2@example.com'], 'invite', true, false, false, false);
  perform tests.assert_eq('one question left is a poll, not a group of one',
    (select group_id is null and question_title is null and question_position is null
       from polls where id = v_poll), true);
  perform tests.assert_eq('and its choice can change',
    (select kind from polls where id = v_poll), 'consensus');
  perform tests.assert_eq('with its other rows gone',
    (select count(*)::int from polls where id = v_q2), 0);

  -- ---- who can vote, and names ---------------------------------------------------

  perform update_poll(v_poll, 'Dinner', null,
    jsonb_build_array(pg_temp.q(null, array['Pizza', 'Salad'])),
    array['voter1@example.com', 'voter2@example.com'], 'invite', true, false, false, false,
    '{"voter1@example.com": "Ann", "voter2@example.com": "Bo"}'::jsonb);
  perform tests.assert_eq('voters can be given names',
    (select array_agg(name order by email) from invited_voters where poll_id = v_poll),
    array['Ann', 'Bo']);

  perform update_poll(v_poll, 'Dinner', null,
    jsonb_build_array(pg_temp.q(null, array['Pizza', 'Salad'])),
    array['voter1@example.com'], 'invite', false, false, false, false);
  perform tests.assert_eq('an address taken off the list is uninvited, and names are given again',
    (select array_agg(coalesce(name, email)) from invited_voters where poll_id = v_poll),
    array['voter1@example.com']);

  perform update_poll(v_poll, 'Dinner', null,
    jsonb_build_array(pg_temp.q(null, array['Pizza', 'Salad'])),
    null, 'open', false, false, false, false);
  perform tests.assert_eq('an open poll has no invite list',
    (select count(*)::int from invited_voters where poll_id = v_poll), 0);
  perform tests.sign_out();
  perform tests.assert_eq('and anybody with the link can read it',
    poll_page(v_poll) ->> 'kind', 'open');

  perform tests.sign_in('creator@example.com');
  v_sent := (select sent from invitations_sent where account_id = auth.uid());
  perform update_poll(v_poll, 'Dinner', null,
    jsonb_build_array(pg_temp.q(null, array['Pizza', 'Salad'])),
    array['voter3@example.com'], 'invite', true, false, false, false);
  perform tests.assert_eq('an open poll made an invite poll invites its list',
    (select sent from invitations_sent where account_id = auth.uid()), v_sent + 1);

  -- ---- creation's rules ---------------------------------------------------------

  perform tests.assert_raises('a title is required',
    format('select update_poll(%L, %L, null, %L, null, %L, true, false, false, false)',
      v_poll, ' ', jsonb_build_array(pg_temp.q(null, array['A', 'B'])), 'open'),
    'Title is required');
  perform tests.assert_raises('as is a title on each question of several',
    format('select update_poll(%L, %L, null, %L, null, %L, true, false, false, false)',
      v_poll, 'Dinner', jsonb_build_array(pg_temp.q('One', array['A', 'B']),
                                           pg_temp.q('', array['A', 'B'])), 'open'),
    'Question 2 needs a title');
  perform tests.assert_raises('a ballot needs two options',
    format('select update_poll(%L, %L, null, %L, null, %L, true, false, false, false)',
      v_poll, 'Dinner', jsonb_build_array(pg_temp.q(null, array['A'])), 'open'),
    'Add at least two options');
  perform tests.assert_raises('live results show voters and ballots or neither',
    format('select update_poll(%L, %L, null, %L, null, %L, true, false, false, true)',
      v_poll, 'Dinner', jsonb_build_array(pg_temp.q(null, array['A', 'B'])), 'open'),
    'shows both who voted and the ballots, or neither');
  perform tests.assert_raises('an assignment shows who voted',
    format('select update_poll(%L, %L, null, %L, null, %L, false, false, false, false)',
      v_poll, 'Dinner', jsonb_build_array(pg_temp.q(null, array['A', 'B'], 'assignment')), 'open'),
    'must show who voted');
  perform tests.assert_raises('a sequential poll shows both or neither',
    format('select update_poll(%L, %L, null, %L, %L, %L, true, false, false, false)',
      v_poll, 'Dinner',
      jsonb_build_array(pg_temp.q(null, array['A', 'B'])
        || '{"carried": [{"voter": "voter3@example.com", "given": 2}]}'::jsonb),
      array['voter3@example.com'], 'invite'),
    'shows both who voted and the ballots, or neither');
  perform tests.assert_eq('and a refused edit leaves the poll as it was',
    (select array_agg(name order by sort_order) from candidates where poll_id = v_poll),
    array['Pizza', 'Salad']);

  perform update_poll(v_poll, 'Dinner', null,
    jsonb_build_array(pg_temp.q(null, array['A', 'B'])
      || '{"carried": [{"voter": "voter3@example.com", "given": 2}]}'::jsonb),
    array['voter3@example.com'], 'invite', true, true, false, false);
  perform tests.assert_eq('a question can become sequential',
    (select given from carried_weights where poll_id = v_poll), 2::numeric);

  v_anon := tests.sign_in_anonymously();
  v_open := create_poll('Anonymous', null, array['A', 'B'], null, 'open');
  perform tests.assert_raises('a poll made without an account cannot become an invite poll',
    format('select update_poll(%L, %L, null, %L, %L, %L, true, false, false, false)',
      v_open, 'Anonymous', jsonb_build_array(pg_temp.q(null, array['A', 'B'])),
      array['voter1@example.com'], 'invite'),
    'Sign in to invite people by email');

  -- ---- where the options come from ----------------------------------------------

  perform tests.sign_in('creator@example.com');
  v_collect := create_poll('Ideas', null, array[]::text[], array['voter1@example.com'],
    'invite', true, false, null, true);
  perform update_poll(v_collect, 'Ideas', null,
    jsonb_build_array(pg_temp.q(null, array['Tea', 'Coffee'])),
    array['voter1@example.com'], 'invite', true, false, false, false);
  perform tests.assert_eq('a poll that stops collecting is a ballot',
    (select soliciting from poll_status(v_collect)), false);

  perform update_poll(v_collect, 'Ideas', null,
    jsonb_build_array(pg_temp.q(null, array['Tea', 'Coffee'])),
    array['voter1@example.com'], 'invite', true, false, true, false);
  perform tests.assert_eq('and one that starts soliciting collects',
    (select soliciting from poll_status(v_collect)), true);
  perform finalize_options(v_collect);

  perform tests.assert_raises('a question added to a poll open for voting needs two options',
    format('select update_poll(%L, %L, null, %L, %L, %L, true, false, true, false)',
      v_collect, 'Ideas', jsonb_build_array(pg_temp.q('Drinks', array['Tea', 'Coffee']),
                                            pg_temp.q('Snacks', array[]::text[])),
      array['voter1@example.com'], 'invite'),
    'Add at least two options to "Snacks"');
  perform update_poll(v_collect, 'Ideas', null,
    jsonb_build_array(pg_temp.q('Drinks', array['Tea', 'Coffee']),
                      pg_temp.q('Snacks', array['Crisps', 'Nuts'])),
    array['voter1@example.com'], 'invite', true, false, true, false);
  perform tests.assert_eq('and is open for voting with the rest',
    (select soliciting from poll_status((tests.group_questions(v_collect))[2])), false);

  -- ---- the first answer freezes it ----------------------------------------------

  perform tests.sign_in('voter1@example.com');
  perform tests.cast_ballot((tests.group_questions(v_collect))[2], array[5, 0]);
  perform tests.sign_in('creator@example.com');
  perform tests.assert_eq('a ballot on any question freezes the poll',
    (poll_page(v_collect) ->> 'editable')::boolean, false);
  perform tests.assert_raises('and an edit is refused',
    format('select update_poll(%L, %L, null, %L, %L, %L, true, false, true, false)',
      v_collect, 'Ideas', jsonb_build_array(pg_temp.q(null, array['Tea', 'Coffee'])),
      array['voter1@example.com'], 'invite'),
    'Somebody has already answered this poll');

  v_collect := create_poll('More ideas', null, array[]::text[], array['voter1@example.com'],
    'invite', true, false, null, true);
  perform tests.sign_in('voter1@example.com');
  perform confirm_options(v_collect);
  perform tests.sign_in('creator@example.com');
  perform tests.assert_eq('so does a confirmation',
    (poll_page(v_collect) ->> 'editable')::boolean, false);

  perform close_poll(v_poll);
  perform tests.assert_eq('and closing it',
    (poll_page(v_poll) ->> 'editable')::boolean, false);

  perform tests.assert_eq('the function is not executable by anon',
    has_function_privilege('anon',
      'update_poll(uuid, text, text, jsonb, text[], text, boolean, boolean, boolean, boolean, jsonb)',
      'execute'),
    false);
end $$;

rollback;
