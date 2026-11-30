-- A poll that shows its results live.
--
-- The rules under test: on a live poll the tally and the published sheet are
-- readable from a question's first ballot, through either door, while
-- everything that waits for the results to be final -- the kept winner,
-- results_available, the window for changing a vote -- still waits. A live
-- poll shows its voters and its ballots, or neither. A changed vote on a live
-- poll is announced, and on any other poll is not.

begin;

do $$
declare
  v_poll uuid;
  v_sealed uuid;
  v_open uuid;
  v_group uuid;
  v_page jsonb;
begin
  perform tests.sign_in('creator@example.com');

  -- ------------------------------------------------------------------
  -- Both or neither.
  -- ------------------------------------------------------------------
  perform tests.assert_raises('a live poll may not show voters with private ballots',
    $q$select create_poll('Lunch', null, array['Soup', 'Salad'], array['a@example.com'],
       'invite', true, false, p_live_results => true)$q$,
    'polls_live_results_ck');

  perform tests.assert_raises('nor publish ballots without voters',
    $q$select create_poll('Lunch', null, array['Soup', 'Salad'], null,
       'open', false, true, p_live_results => true)$q$,
    'polls_live_results_ck');

  -- ------------------------------------------------------------------
  -- An invite poll, live, showing both.
  -- ------------------------------------------------------------------
  v_poll := create_poll('Lunch', null, array['Soup', 'Salad'],
    array['a@example.com', 'b@example.com'], 'invite', true, true,
    p_live_results => true);
  v_sealed := create_poll('Dinner', null, array['Soup', 'Salad'],
    array['a@example.com', 'b@example.com'], 'invite', true, true);

  perform tests.assert_eq('the setting is kept',
    (select live_results from polls where id = v_poll), true);
  perform tests.assert_eq('and is off unless asked for',
    (select live_results from polls where id = v_sealed), false);

  perform tests.assert_raises('before any ballot there is nothing to read',
    'select get_poll_results(''' || v_poll || ''')',
    'No votes were cast in this poll');

  perform tests.sign_in('a@example.com');
  perform tests.cast_ballot(v_poll, array[5, 1]);
  perform tests.cast_ballot(v_sealed, array[5, 1]);

  perform tests.assert_eq('one ballot in, the tally is readable',
    tests.winner(get_poll_results(v_poll)), 'Soup');
  perform tests.assert_eq('and so is the sheet',
    jsonb_array_length(poll_ballots(v_poll) -> 'ballots'), 1);
  perform tests.assert_raises('a sealed poll still waits',
    'select get_poll_results(''' || v_sealed || ''')',
    'Results are not available until everyone has voted');

  v_page := poll_page(v_poll);
  perform tests.assert_eq('the page carries the tally',
    tests.winner(v_page -> 'results'), 'Soup');
  perform tests.assert_eq('and the sheet',
    jsonb_array_length(v_page -> 'ballots' -> 'ballots'), 1);
  perform tests.assert_eq('but the results are not final',
    (v_page -> 'status' ->> 'results_available')::boolean, false);
  perform tests.assert_null('nor is a winner kept',
    (select winner_settled_at from polls where id = v_poll));

  -- Still in the window for changing a vote, and the change is announced.
  perform tests.forget_signals();
  perform revise_ballot(v_poll, tests.open_scores(v_poll, array[0, 5]));
  perform tests.assert_eq('a changed vote is announced on a live poll',
    tests.signals(tests.poll_topic(v_poll)), 1);
  perform tests.assert_eq('and the tally follows it',
    tests.winner(get_poll_results(v_poll)), 'Salad');

  perform tests.forget_signals();
  perform revise_ballot(v_sealed, tests.open_scores(v_sealed, array[0, 5]));
  perform tests.assert_eq('but not on a sealed one',
    tests.signals(tests.poll_topic(v_sealed)), 0);

  -- The last ballot ends it as it ends any invite poll.
  perform tests.sign_in('b@example.com');
  perform tests.cast_ballot(v_poll, array[1, 5]);
  perform tests.assert_eq('the last ballot makes the results final',
    (select results_available from poll_status(v_poll)), true);
  perform tests.assert_eq('and keeps the winner',
    (select winner_name from polls where id = v_poll), 'Salad');
  perform tests.assert_eq('with no late-vote flag',
    (select votes_after_reveal from polls where id = v_poll), false);

  -- ------------------------------------------------------------------
  -- An open poll, live, showing neither.
  -- ------------------------------------------------------------------
  perform tests.sign_in('creator@example.com');
  v_open := create_poll('Film', null, array['Up', 'Heat'], null, 'open', false, false,
    p_live_results => true);

  perform tests.assert_eq('the link reads the setting',
    (open_poll_view(v_open, null) -> 'poll' ->> 'live_results')::boolean, true);

  perform tests.sign_out();
  perform open_poll_submit(v_open, tests.open_scores(v_open, array[2, 4]), 'key-1', null);

  perform tests.assert_eq('one ballot in, the link reads the tally',
    tests.winner(open_poll_results(v_open)), 'Heat');
  perform tests.assert_eq('and the page carries it',
    tests.winner(poll_page(v_open, 'key-1') -> 'results'), 'Heat');
  perform tests.assert_raises('the ballots stay private',
    'select open_poll_ballots(''' || v_open || ''')',
    'This poll does not publish individual ballots');
  perform tests.assert_eq('and the poll is still taking votes',
    (open_poll_view(v_open, 'key-1') ->> 'results_available')::boolean, false);

  -- ------------------------------------------------------------------
  -- A group is live on every question, each readable from its own ballot.
  -- ------------------------------------------------------------------
  perform tests.sign_in('creator@example.com');
  v_group := create_poll_group('Night out',
    null,
    jsonb_build_array(
      jsonb_build_object('title', 'Where', 'options', jsonb_build_array(
        jsonb_build_object('name', 'Park'), jsonb_build_object('name', 'Beach'))),
      jsonb_build_object('title', 'When', 'options', jsonb_build_array(
        jsonb_build_object('name', 'Noon'), jsonb_build_object('name', 'Dusk')))),
    null, 'open', true, true, p_live_results => true);

  perform tests.assert_eq('every question carries the setting',
    (select bool_and(live_results) from polls
      where group_id = (select group_id from polls where id = v_group)), true);

  perform tests.sign_out();
  perform open_poll_submit(v_group, tests.open_scores(v_group, array[5, 0]), 'key-2', 'Ana');
  perform tests.assert_eq('the answered question reads its tally',
    tests.winner(open_poll_results(v_group)), 'Park');
  perform tests.assert_eq('and its sheet',
    jsonb_array_length(open_poll_ballots(v_group) -> 'ballots'), 1);
end $$;

rollback;
