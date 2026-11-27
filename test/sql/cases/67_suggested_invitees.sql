-- The create form suggests addresses its creator has invited before, each
-- with the name it last went by, and a question with weighted voters tells
-- its ballot that the name box is a list to pick from.
--
-- recent_invitees() reads only polls the caller made: whom somebody else
-- invited is theirs, even where the caller was on the same list. Never the
-- caller's own address. Newest first; a name from the latest poll that named
-- the address, the invitee's own name over the creator's.

begin;

do $$
declare
  v_old uuid;
  v_named uuid;
  v_plain uuid;
  v_s jsonb;
begin
  perform tests.sign_in('creator@example.com');

  v_old := create_poll('Old', null, array['Pizza', 'Salad'],
    array['ann@example.com', 'cy@example.com'], 'invite', true, true);
  perform tests.age_poll(v_old, interval '3 days');

  v_named := create_poll('Named', null, array['Pizza', 'Salad'],
    array['ann@example.com', 'ben@example.com', 'creator@example.com'], 'invite', true, true,
    p_invitee_names => jsonb_build_object(
      'ann@example.com', 'Ann', 'ben@example.com', 'Ben', 'creator@example.com', 'Me'));
  perform tests.age_poll(v_named, interval '2 days');

  -- The latest poll shows addresses, so it names nobody: Ann keeps her name.
  v_plain := create_poll('Plain', null, array['Pizza', 'Salad'],
    array['Ann@Example.com'], 'invite', true, true);

  -- Ben renames himself on the named poll.
  perform tests.sign_in('ben@example.com');
  perform set_voter_name(v_named, 'Benjamin');

  -- Somebody else's poll that the creator is only invited to.
  perform tests.sign_in('other@example.com');
  perform create_poll('Theirs', null, array['Pizza', 'Salad'],
    array['creator@example.com', 'secret@example.com'], 'invite', true, true);

  perform tests.sign_in('creator@example.com');
  v_s := recent_invitees();

  perform tests.assert_eq('the addresses the creator invited, newest first, once each',
    (select array_agg(x ->> 'email' order by o) from jsonb_array_elements(v_s) with ordinality a(x, o)),
    array['ann@example.com', 'ben@example.com', 'cy@example.com']);
  perform tests.assert_eq('a name from the latest poll that gave one',
    (select x ->> 'name' from jsonb_array_elements(v_s) x where x ->> 'email' = 'ann@example.com'),
    'Ann');
  perform tests.assert_eq('the invitee''s own name over the creator''s',
    (select x ->> 'name' from jsonb_array_elements(v_s) x where x ->> 'email' = 'ben@example.com'),
    'Benjamin');
  perform tests.assert_null('no name where no poll gave one',
    (select x ->> 'name' from jsonb_array_elements(v_s) x where x ->> 'email' = 'cy@example.com'));

  perform tests.sign_in('other@example.com');
  perform tests.assert_eq('each creator reads only their own',
    (select array_agg(x ->> 'email' order by x ->> 'email') from jsonb_array_elements(recent_invitees()) x),
    array['creator@example.com', 'secret@example.com']);

  perform tests.sign_in('nobody@example.com');
  perform tests.assert_eq('somebody who has invited nobody gets nothing',
    recent_invitees(), '[]'::jsonb);

  perform tests.sign_in_anonymously();
  perform tests.assert_eq('nor does an account without an address',
    recent_invitees(), '[]'::jsonb);

  perform tests.assert_eq('a share link cannot ask',
    has_function_privilege('anon', 'public.recent_invitees()', 'execute'), false);
  perform tests.assert_eq('PUBLIC cannot either',
    exists (select 1 from pg_proc p, aclexplode(p.proacl) a
            where p.proname = 'recent_invitees' and a.grantee = 0), false);
end $$;

-- The ballot is told when the name box is a list to pick from.
do $$
declare
  v_weighted uuid;
  v_sequential uuid;
  v_plain uuid;
begin
  perform tests.sign_in('creator@example.com');
  v_weighted := create_poll('Weighted', null, array['pizza', 'tacos'], null, 'open', true, true,
    null, false, 'option', null, null, '[{"voter": "Ana", "weight": 2}]');
  v_sequential := create_poll('Sequel', null, array['pizza', 'tacos'], null, 'open', true, true,
    null, false, 'option', null, null, '[{"voter": "Ana", "given": 5}]');
  v_plain := create_poll('Plain', null, array['pizza', 'tacos'], null, 'open', true, true);
  perform tests.sign_out();

  perform tests.assert_eq('weighted voters pick from the list',
    (open_poll_view(v_weighted) ->> 'weighs_voters')::boolean, true);
  perform tests.assert_eq('a sequence may type a new name',
    (open_poll_view(v_sequential) ->> 'weighs_voters')::boolean, false);
  perform tests.assert_eq('and a plain poll lists nobody',
    (open_poll_view(v_plain) ->> 'weighs_voters')::boolean, false);
end $$;

rollback;
