-- The creator may change what a question asks for after people have answered,
-- until its results are out (change_poll_choice).
--
-- What is under test: only the creator, only before the results are out;
-- the number is held to the kind's rules; the variant stays (a budget keeps
-- to budget kinds, weighted voters to the kinds that weigh); kinds that name
-- voters need a poll showing them; a poll with private ballots cannot become
-- an option assignment; an assignment's places go when it stops being one;
-- the change marks nothing on the results; and a live poll's readers are told.

begin;

do $$
declare
  v_poll uuid;
  v_live uuid;
  v_budget uuid;
  v_weighted uuid;
  v_hidden uuid;
  v_assign uuid;
begin
  -- ---- an invite poll with private ballots and a vote in ---------------------

  perform tests.sign_in('creator@example.com');
  v_poll := create_poll('Fruit', null, array['Apple', 'Banana', 'Cherry'],
    array['voter1@example.com', 'voter2@example.com']);
  perform tests.sign_in('voter1@example.com');
  perform tests.cast_ballot(v_poll, array[5, 3, 0]);
  perform tests.sign_in('creator@example.com');

  perform tests.assert_eq('the creator is offered every kind but a budget and an assignment',
    poll_choice_kinds(v_poll),
    array['option', 'consensus', 'consensus_winners', 'ranking', 'multiple', 'fractional',
          'groups', 'mixed_groups']);

  perform change_poll_choice(v_poll, 'consensus');
  perform tests.assert_eq('and may change it with a vote in',
    (select kind from polls where id = v_poll), 'consensus');

  perform change_poll_choice(v_poll, 'ranking', 3);
  perform tests.assert_eq('the number comes with it',
    (select kind || ' ' || kind_value from polls where id = v_poll), 'ranking 3');

  perform change_poll_choice(v_poll, 'option');
  perform tests.assert_null('and goes when the kind takes none',
    (select kind_value from polls where id = v_poll));

  perform tests.assert_eq('nothing is marked on the results',
    (select options_edited_after_votes or votes_after_reveal from polls where id = v_poll), false);

  perform tests.assert_raises('the number is held to the kind''s rules',
    format('select change_poll_choice(%L, %L)', v_poll, 'consensus_winners'),
    'Say how many winners to choose');
  perform tests.assert_raises('and a kind takes only its own number',
    format('select change_poll_choice(%L, %L, 3)', v_poll, 'consensus'),
    'Only multiple winners, proportional winners, consensus winners, a budget poll, an option assignment or group formation takes a number');
  perform tests.assert_raises('a private poll cannot become an assignment',
    format('select change_poll_choice(%L, %L)', v_poll, 'assignment'),
    'An option assignment names each voter''s favourite, so a poll whose ballots are private cannot become one');
  perform tests.assert_raises('nor a budget poll',
    format('select change_poll_choice(%L, %L, 100)', v_poll, 'budget'),
    'A budget poll stays a budget poll, and any other poll stays what it is, once somebody has answered');

  perform tests.sign_in('voter1@example.com');
  perform tests.assert_raises('an invitee cannot change it',
    format('select change_poll_choice(%L, %L)', v_poll, 'consensus'), 'Poll not found');
  perform tests.assert_raises('or ask what it could be',
    format('select poll_choice_kinds(%L::uuid)', v_poll), 'Poll not found');
  perform tests.assert_eq('and the function is no door for a link',
    has_function_privilege('anon', 'public.change_poll_choice(uuid, text, numeric)', 'execute'),
    false);

  -- ---- once the results are out ------------------------------------------------

  perform tests.sign_in('creator@example.com');
  perform close_poll(v_poll);

  perform tests.assert_eq('nothing is offered once the results are out',
    poll_choice_kinds(v_poll), array[]::text[]);
  perform tests.assert_raises('and nothing changes',
    format('select change_poll_choice(%L, %L)', v_poll, 'consensus'),
    'The results are out, so what this question asks for can no longer change');

  -- ---- a live poll ---------------------------------------------------------------

  v_live := create_poll('Live', null, array['Apple', 'Banana'], null, 'open', true, true,
    null, false, 'option', null, null, null, null, null, true);
  perform tests.sign_out();
  perform open_poll_submit(v_live, tests.open_scores(v_live, array[5, 2]), 'key-1', 'Ann');

  perform tests.sign_in('creator@example.com');
  perform tests.forget_signals();
  perform change_poll_choice(v_live, 'consensus');
  perform tests.assert_eq('a live poll''s readers are told',
    tests.signals(tests.poll_topic(v_live)) > 0, true);
  perform tests.assert_eq('and its tally opens on the new result',
    (get_poll_results(v_live) -> 'kind_result') is not null, true);

  perform tests.forget_signals();
  perform change_poll_choice(v_live, 'consensus');
  perform tests.assert_eq('a change to what it already is says nothing',
    tests.signals(tests.poll_topic(v_live)), 0);

  -- ---- a published poll becomes, and stops being, an assignment -----------------

  v_assign := create_poll('Chores', null, array['Dishes', 'Bins'], null, 'open', true, true,
    null, false, 'assignment', null, 2, null, array[2, null]::numeric[]);
  perform tests.sign_out();
  perform open_poll_submit(v_assign, tests.open_scores(v_assign, array[5, 2]), 'key-2', 'Bea');

  perform tests.sign_in('creator@example.com');
  perform change_poll_choice(v_assign, 'option');
  perform tests.assert_eq('an assignment''s places go when it stops being one',
    (select count(*)::int from candidates where poll_id = v_assign and kind_value is not null), 0);
  perform change_poll_choice(v_assign, 'assignment', 1);
  perform tests.assert_eq('and a published poll may become one',
    (select kind from polls where id = v_assign), 'assignment');

  -- ---- a budget poll keeps to budget kinds -------------------------------------

  v_budget := create_poll('Dinner', null, array['pizza', 'tacos', 'sushi'], array['voter1@example.com', 'voter2@example.com'],
    'invite', true, false, null, false, 'ranking_budget', null, 50, null, array[20, 30, 25]);
  perform tests.sign_in('voter1@example.com');
  perform tests.cast_ballot(v_budget, array[5, 3, 0]);

  perform tests.sign_in('creator@example.com');
  perform tests.assert_eq('a budget poll is offered the budget kinds',
    poll_choice_kinds(v_budget), array['ranking_budget', 'budget', 'fractional_budget']);
  perform change_poll_choice(v_budget, 'fractional_budget', 50);
  perform tests.assert_eq('and keeps its costs',
    (select array_agg(kind_value order by sort_order) from candidates where poll_id = v_budget),
    array[20, 30, 25]::numeric[]);
  perform tests.assert_raises('but cannot stop being one',
    format('select change_poll_choice(%L, %L)', v_budget, 'option'),
    'A budget poll stays a budget poll, and any other poll stays what it is, once somebody has answered');

  -- ---- weighted voters keep to the kinds that weigh them ----------------------

  v_weighted := create_poll('Co-op', null, array['a', 'b'], array['voter1@example.com', 'voter2@example.com'],
    'invite', true, true, null, false, 'option', null, null,
    jsonb_build_array(jsonb_build_object('voter', 'voter1@example.com', 'weight', 2),
                      jsonb_build_object('voter', 'voter2@example.com', 'weight', 1)));
  perform tests.sign_in('voter1@example.com');
  perform tests.cast_ballot(v_weighted, array[5, 0]);

  perform tests.sign_in('creator@example.com');
  perform tests.assert_eq('weighted voters are offered the kinds that weigh them',
    poll_choice_kinds(v_weighted), array['option', 'ranking', 'multiple', 'fractional']);
  perform tests.assert_raises('and nothing else',
    format('select change_poll_choice(%L, %L)', v_weighted, 'consensus'),
    'This question cannot be changed to that');

  -- ---- a poll hiding its voters --------------------------------------------------

  v_hidden := create_poll('Quiet', null, array['a', 'b'], null, 'open', false, true);
  perform tests.assert_eq('a poll hiding its voters is offered nothing that names them',
    'groups' = any(poll_choice_kinds(v_hidden)) or 'assignment' = any(poll_choice_kinds(v_hidden)),
    false);
  perform tests.assert_raises('and cannot be made to',
    format('select change_poll_choice(%L, %L, 2)', v_hidden, 'groups'),
    'Group formation says who is in which group, so it must show who voted');
end $$;

rollback;
