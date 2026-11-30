-- A poll's settings may change until somebody answers it.
--
-- Who can vote, whether voters are shown, whether ballots are published,
-- where the options come from and whether results show live are each a
-- promise to the people answering. Nobody has been promised anything before
-- the first ballot or confirmation, so until then the creator may change any
-- of them (update_poll_settings), and from then on they are frozen. Every
-- rule creation applies to the combination is applied again here.

create or replace function public.poll_settings_editable(p_poll public.polls)
returns boolean
language sql stable security definer
set search_path to 'public'
as $$
  -- The whole group: a ballot on question 3 was cast under the poll's terms,
  -- which are the same on every question. A closed poll has finished, and
  -- Reopen is the way back to one that can change.
  select not exists (
    select 1
    from poll_group_members(p_poll) q
    where q.closed_at is not null
       or exists (select 1 from ballots b where b.poll_id = q.id)
       or exists (select 1 from option_confirmations c where c.poll_id = q.id)
  );
$$;

alter function public.poll_settings_editable(public.polls) owner to postgres;

comment on function public.poll_settings_editable(public.polls) is
  'Whether the poll''s settings may still change: no question of it is closed or holds a ballot or a confirmation. Internal.';

revoke all on function public.poll_settings_editable(public.polls) from public;


-- What the creator's settings form needs to know about the poll beyond its
-- own row: whether it may change at all, and which combinations its
-- questions rule out (the same ones the create form rules out).
create or replace function public.poll_settings_info(p_poll public.polls)
returns jsonb
language sql stable security definer
set search_path to 'public'
as $$
  select jsonb_build_object(
    'editable', poll_settings_editable(p_poll),
    'names_voters', exists (
      select 1 from poll_group_members(p_poll) q
      where q.kind in ('assignment', 'groups', 'mixed_groups')
    ),
    'sequential', exists (
      select 1 from poll_group_members(p_poll) q
      join carried_weights w on w.poll_id = q.id
      where w.given is not null
    ),
    'weighted', exists (
      select 1 from poll_group_members(p_poll) q
      join carried_weights w on w.poll_id = q.id
      where w.weight is not null
    )
  );
$$;

alter function public.poll_settings_info(public.polls) owner to postgres;

comment on function public.poll_settings_info(public.polls) is
  'For the creator''s settings form: whether the settings may still change (poll_settings_editable) and which of the questions tie them (an assignment or group formation shows voters; a sequence shows voters and ballots or neither; weighted voters show both). Internal: carried by poll_page.';

revoke all on function public.poll_settings_info(public.polls) from public;


create or replace function public.update_poll_settings(
  p_poll_id uuid,
  p_mode text,
  p_show_voters boolean,
  p_show_ballots boolean,
  p_solicit_options boolean,
  p_live_results boolean,
  p_invitee_names jsonb default null
)
returns void
language plpgsql security definer
set search_path to 'public'
as $$
declare
  v_poll polls;
  v_first polls;
  v_info jsonb;
  v_short record;
  v_was_collecting boolean;
begin
  -- Before anything is read: a first ballot racing this waits for it, and
  -- then is cast under whatever it left.
  perform lock_poll(p_poll_id);

  select * into v_poll from polls where id = p_poll_id and created_by = auth.uid();

  if not found then
    raise exception 'Poll not found';
  end if;

  if p_mode is null or p_mode not in ('invite', 'open') then
    raise exception 'Unknown poll mode';
  end if;

  if p_show_voters is null or p_show_ballots is null or p_solicit_options is null
     or p_live_results is null then
    raise exception 'Every setting needs a value';
  end if;

  if not poll_settings_editable(v_poll) then
    raise exception 'Somebody has already answered this poll, so its settings can no longer change';
  end if;

  select q.* into v_first from poll_group_members(v_poll) q limit 1;
  v_info := poll_settings_info(v_poll);

  -- The checks create_poll and create_poll_group make, in their words.
  if p_mode = 'invite' and v_poll.mode <> 'invite' and is_anonymous_session() then
    raise exception 'Sign in to invite people by email. A poll made without an account is open to anyone with its link.';
  end if;

  -- A sequence's or a weighting's voters are addresses on an invite poll and
  -- typed names on an open one, and nothing turns one into the other.
  if p_mode <> v_poll.mode
     and ((v_info ->> 'sequential')::boolean or (v_info ->> 'weighted')::boolean) then
    raise exception 'This poll lists its voters by %, so who can vote cannot change',
      case when v_poll.mode = 'invite' then 'address' else 'name' end;
  end if;

  if (v_info ->> 'names_voters')::boolean and not p_show_voters then
    raise exception 'An option assignment or group formation says who got what, so it must show who voted';
  end if;

  if (v_info ->> 'weighted')::boolean and not (p_show_voters and p_show_ballots) then
    raise exception 'A poll with weighted voters shows who voted and publishes the ballots';
  end if;

  if (v_info ->> 'sequential')::boolean and p_show_voters <> p_show_ballots then
    raise exception 'A sequential poll shows both who voted and the ballots, or neither';
  end if;

  if p_live_results and p_show_voters <> p_show_ballots then
    raise exception 'A poll showing in-progress results shows both who voted and the ballots, or neither';
  end if;

  -- A poll that stops collecting has a ballot at once, and a ballot needs
  -- two options: finalize_options' floor, named the same way.
  if not p_solicit_options then
    select q.question_title
    into v_short
    from poll_group_members(v_poll) q
    left join candidates c on c.poll_id = q.id
    group by q.id, q.question_position, q.question_title
    having count(c.id) < 2
    order by min(q.question_position)
    limit 1;

    if found then
      if v_short.question_title is null then
        raise exception 'Add at least two options before turning off soliciting options';
      end if;
      raise exception 'Add at least two options to "%" before turning off soliciting options',
        v_short.question_title;
    end if;
  end if;

  v_was_collecting := v_poll.solicit_options and v_poll.options_finalized_at is null;

  -- An open poll has no invite list (guard_invitee_changes refuses one), so
  -- it goes, from every question. Its people were sent the poll's link,
  -- which still opens it.
  if p_mode = 'open' and v_poll.mode = 'invite' then
    delete from invited_voters
    where poll_id in (select q.id from poll_group_members(v_poll) q);
  end if;

  -- A name is how a roster shows somebody, so only a poll that shows its
  -- voters keeps them (see invited_voters.name).
  if not p_show_voters then
    update invited_voters set name = null, voter_name = null
    where poll_id in (select q.id from poll_group_members(v_poll) q)
      and (name is not null or voter_name is not null);
  end if;

  -- Collecting is options_finalized_at being null on a soliciting poll, so a
  -- poll that stops soliciting loses the column (polls_options_finalized_ck)
  -- and one that starts again begins collecting.
  update polls set
    mode = p_mode,
    show_voters = p_show_voters,
    show_ballots = p_show_ballots,
    solicit_options = p_solicit_options,
    live_results = p_live_results,
    options_finalized_at = case when p_solicit_options then options_finalized_at end
  where id in (select q.id from poll_group_members(v_poll) q);

  -- Names given now are given as at creation: all or none, and only to a
  -- poll that has none, since one that has them already keeps them.
  if p_invitee_names is not null and not poll_names_voters(v_first.id) then
    perform apply_invitee_names(v_first.id, p_invitee_names);
  end if;

  -- The invitations asked for options and the poll now asks for votes: the
  -- same news finalize_options sends.
  if v_was_collecting and not p_solicit_options then
    perform notify_poll_opened(v_first.id, false);
  end if;
end;
$$;

alter function public.update_poll_settings(uuid, text, boolean, boolean, boolean, boolean, jsonb) owner to postgres;

comment on function public.update_poll_settings(uuid, text, boolean, boolean, boolean, boolean, jsonb) is
  'The creator changes the poll''s settings -- who can vote, whether voters are shown and ballots published, whether options are solicited, whether results show live -- on every question at once, until anybody has answered (poll_settings_editable). Applies the rules creation applies to the combination. Becoming open removes the invite list; hiding voters drops their names; p_invitee_names names an invite poll''s voters as create_poll does. A poll that stops collecting is announced as open for voting.';

revoke all on function public.update_poll_settings(uuid, text, boolean, boolean, boolean, boolean, jsonb) from public;
grant all on function public.update_poll_settings(uuid, text, boolean, boolean, boolean, boolean, jsonb) to authenticated;


-- The creator's page carries what the settings form needs, so offering
-- *Edit configuration* costs no request of its own.
CREATE OR REPLACE FUNCTION "public"."poll_page"("p_poll_id" "uuid", "p_voter_key" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_poll polls;
  v_creator boolean;
  v_revealed boolean;
  v_readable boolean;
begin
  select p.* into v_poll from polls p where p.id = p_poll_id;

  if not found then
    return jsonb_build_object('kind', 'unreadable');
  end if;

  v_creator := is_poll_creator(v_poll.id);
  v_revealed := poll_results_revealed(v_poll);
  v_readable := poll_results_readable(v_poll);

  if v_creator or is_invited_to_poll(v_poll.id) then
    return jsonb_build_object(
      'kind', 'account',
      'poll', to_jsonb(v_poll),
      'options', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'id', c.id,
          'poll_id', c.poll_id,
          'name', c.name,
          'description', c.description,
          'sort_order', c.sort_order,
          'cost', case when v_poll.kind in ('budget', 'ranking_budget', 'fractional_budget') then c.kind_value end,
          'places', case when v_poll.kind = 'assignment' then c.kind_value end
        ) order by c.sort_order, c.name), '[]'::jsonb)
        from candidates c where c.poll_id = v_poll.id
      ),
      'status', (select to_jsonb(s) from poll_status(v_poll.id) s),
      'questions', poll_group(v_poll.id),
      'view', case
        when v_poll.mode = 'open' then open_poll_view(v_poll.id, p_voter_key)
        else null
      end,
      'results', case when v_readable then get_poll_results(v_poll.id) else null end,
      'ballots', case
        when v_readable and v_poll.show_ballots then poll_ballots(v_poll.id)
        else null
      end,
      'invitees', case
        when v_poll.mode = 'invite' and (v_creator or v_poll.show_voters) then (
          select coalesce(jsonb_agg(to_jsonb(i) order by i.email), '[]'::jsonb)
          from poll_invitees(v_poll.id) i
        )
        else null
      end,
      'your_scores', case
        when v_revealed
          and v_poll.mode = 'invite'
          and not v_poll.show_ballots
          and exists (
            select 1 from ballots b
            where b.poll_id = v_poll.id and b.voter_id = auth.uid()
          )
        then poll_ballot_scores(v_poll.id)
        else null
      end,
      'removed', poll_is_removed(v_poll.id),
      'settings', case when v_creator then poll_settings_info(v_poll) else null end
    );
  end if;

  if v_poll.mode = 'open' then
    return jsonb_build_object(
      'kind', 'open',
      'view', open_poll_view(v_poll.id, p_voter_key),
      'questions', open_poll_group(v_poll.id),
      'results', case when v_readable then open_poll_results(v_poll.id) else null end,
      'ballots', case
        when v_readable and v_poll.show_ballots then open_poll_ballots(v_poll.id)
        else null
      end,
      'removed', poll_is_removed(v_poll.id)
    );
  end if;

  return jsonb_build_object('kind', 'unreadable');
end;
$$;
