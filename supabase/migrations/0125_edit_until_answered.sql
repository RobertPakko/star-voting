-- A poll can be edited until somebody answers it.
--
-- Everything the create form sets -- the title and description, who can vote,
-- the settings, and the questions with their choices, variants and options --
-- is a promise to the people answering. Nobody has been promised anything
-- before the first ballot or confirmation, so until then the creator may
-- change any of it (update_poll, from the create form in edit mode), and
-- from then on it is frozen. Every rule creation applies is applied again.
--
-- Questions are slots by position. The row at position 1 is never removed or
-- moved: its id is the poll's link, the row the poll list shows, and where the
-- group's lock, announcements, reminder and archiving are filed. Each edit
-- rewrites every slot's content in place, adds rows at the end for new
-- questions, and deletes the rows past the last. With no ballots, nothing
-- ties a row's identity to what it asks.


-- The checks insert_poll_row makes of one row, apart from inserting it, so
-- update_poll can make them of a row it rewrites.
create or replace function public.validate_poll_row(
  p_title text,
  p_description text,
  p_kind text,
  p_show_voters boolean
)
returns void
language plpgsql security definer
set search_path to 'public'
as $$
begin
  -- A title is a line at the top of a card, and a description is the
  -- paragraph under it. Both callers have trimmed by the time they arrive.
  if length(p_title) > 100 then
    raise exception 'That title is too long';
  end if;

  if length(p_description) > 500 then
    raise exception 'That description is too long';
  end if;

  if p_kind = 'assignment' and not p_show_voters then
    raise exception 'An option assignment says who gets which option, so it must show who voted';
  end if;

  if p_kind in ('groups', 'mixed_groups') and not p_show_voters then
    raise exception 'Group formation says who is in which group, so it must show who voted';
  end if;
end;
$$;

alter function public.validate_poll_row(text, text, text, boolean) owner to postgres;

comment on function public.validate_poll_row(text, text, text, boolean) is
  'The checks of one poll row that do not depend on its options: the title and description lengths, and the kinds that must show who voted. Internal: insert_poll_row and update_poll.';

revoke all on function public.validate_poll_row(text, text, text, boolean) from public;


-- A row's option list, checked and inserted: insert_poll_row's half that
-- update_poll also needs.
create or replace function public.insert_poll_options(
  p_poll_id uuid,
  p_kind text,
  p_options jsonb,
  p_solicit_options boolean
)
returns void
language plpgsql security definer
set search_path to 'public'
as $$
declare
  v_opts jsonb;
  v_item jsonb;
  i int;
begin
  -- Drop blanks but keep the author's ordering, carrying each option's
  -- description along with it.
  select coalesce(jsonb_agg(
           jsonb_build_object(
             'name', trim(o ->> 'name'),
             'description', nullif(trim(coalesce(o ->> 'description', '')), ''),
             'cost', option_number(p_kind, o)
           ) order by ord), '[]'::jsonb)
  into v_opts
  from jsonb_array_elements(coalesce(p_options, '[]'::jsonb)) with ordinality as t(o, ord)
  where trim(coalesce(o ->> 'name', '')) <> '';

  -- A poll collecting its options is allowed to start with none; the same
  -- minimum is applied by finalize_options, when the list becomes a ballot.
  if not p_solicit_options and jsonb_array_length(v_opts) < 2 then
    raise exception 'Add at least two options';
  end if;

  -- The ceiling insert_option applies, applied here too, so a list sent
  -- whole is held to what a list built one option at a time is.
  if jsonb_array_length(v_opts) > 500 then
    raise exception 'A poll can hold 500 options; this one has %', jsonb_array_length(v_opts);
  end if;

  for i in 0 .. jsonb_array_length(v_opts) - 1 loop
    v_item := v_opts -> i;
    insert into candidates (poll_id, name, description, sort_order, kind_value)
    values (p_poll_id, v_item ->> 'name', v_item ->> 'description', i,
            option_cost(p_kind, v_item -> 'cost', v_item ->> 'name'));
  end loop;
end;
$$;

alter function public.insert_poll_options(uuid, text, jsonb, boolean) owner to postgres;

comment on function public.insert_poll_options(uuid, text, jsonb, boolean) is
  'Checks and inserts one poll row''s options, in order, dropping blanks: at least two unless the poll collects its options, at most 500, each with its description and its kind''s number. Internal: insert_poll_row and update_poll.';

revoke all on function public.insert_poll_options(uuid, text, jsonb, boolean) from public;

CREATE OR REPLACE FUNCTION "public"."insert_poll_row"("p_title" "text", "p_description" "text", "p_question_title" "text", "p_options" "jsonb", "p_emails" "text"[], "p_mode" "text", "p_show_voters" boolean, "p_show_ballots" boolean, "p_solicit_options" boolean, "p_group_id" "uuid" DEFAULT NULL::"uuid", "p_question_position" integer DEFAULT NULL::integer, "p_kind" "text" DEFAULT 'option'::"text", "p_schedule" "jsonb" DEFAULT NULL::"jsonb", "p_kind_value" numeric DEFAULT NULL::numeric) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_poll_id uuid;
  i int;
begin
  perform validate_poll_row(p_title, p_description, p_kind, p_show_voters);

  insert into polls (
    title, description, created_by, mode, show_voters, show_ballots,
    solicit_options, group_id, question_position, question_title, kind, schedule, kind_value
  )
  values (
    p_title, p_description, auth.uid(), p_mode, p_show_voters, p_show_ballots,
    p_solicit_options, p_group_id, p_question_position, p_question_title, p_kind, p_schedule,
    p_kind_value
  )
  returning id into v_poll_id;

  perform insert_poll_options(v_poll_id, p_kind, p_options, p_solicit_options);

  -- Every question carries the whole invite list, because that list is what
  -- the row-level security on this question's options and ballots reads.
  if p_mode = 'invite' then
    for i in 1 .. coalesce(array_length(p_emails, 1), 0) loop
      insert into invited_voters (poll_id, email) values (v_poll_id, p_emails[i]);
    end loop;
  end if;

  return v_poll_id;
end;
$$;


create or replace function public.poll_editable(p_poll public.polls)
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

alter function public.poll_editable(public.polls) owner to postgres;

comment on function public.poll_editable(public.polls) is
  'Whether the poll may still be edited (update_poll): no question of it is closed or holds a ballot or a confirmation. Internal.';

revoke all on function public.poll_editable(public.polls) from public;


create or replace function public.update_poll(
  p_poll_id uuid,
  p_title text,
  p_description text,
  p_questions jsonb,
  p_emails text[],
  p_mode text,
  p_show_voters boolean,
  p_show_ballots boolean,
  p_solicit_options boolean,
  p_live_results boolean,
  p_invitee_names jsonb default null
)
returns uuid
language plpgsql security definer
set search_path to 'public'
as $$
declare
  v_poll polls;
  v_first polls;
  v_rows uuid[];
  v_ids uuid[] := array[]::uuid[];
  v_had int;
  v_count int;
  v_group uuid;
  v_mails text[];
  v_title text := trim(coalesce(p_title, ''));
  v_description text := nullif(trim(coalesce(p_description, '')), '');
  v_question jsonb;
  v_question_title text;
  v_kind text;
  v_kind_value numeric;
  v_schedule jsonb;
  v_number int;
  v_id uuid;
  v_was_collecting boolean;
  v_collecting boolean;
  v_short record;
  i int;
begin
  -- Before anything is read: a first ballot racing this waits for it, and is
  -- then cast under whatever it left.
  perform lock_poll(p_poll_id);

  select * into v_poll from polls where id = p_poll_id and created_by = auth.uid();

  if not found then
    raise exception 'Poll not found';
  end if;

  if not poll_editable(v_poll) then
    raise exception 'Somebody has already answered this poll, so it can no longer be edited';
  end if;

  -- create_poll's and create_poll_group's checks, in their words.
  if p_mode is null or p_mode not in ('invite', 'open') then
    raise exception 'Unknown poll mode';
  end if;

  if p_show_voters is null or p_show_ballots is null or p_solicit_options is null
     or p_live_results is null then
    raise exception 'Every setting needs a value';
  end if;

  if v_title = '' then
    raise exception 'Title is required';
  end if;

  if p_questions is null or jsonb_typeof(p_questions) <> 'array' then
    raise exception 'A poll needs a list of questions';
  end if;

  v_count := jsonb_array_length(p_questions);

  if v_count < 1 then
    raise exception 'A poll needs a question';
  end if;

  if v_count > 20 then
    raise exception 'A poll can ask 20 questions; this one asks %', v_count;
  end if;

  -- guard_anonymous_polls asks this of a row being inserted; the rows kept
  -- here are updated, so it is asked again.
  if p_mode = 'invite' and is_anonymous_session() then
    raise exception 'Sign in to invite people by email. A poll made without an account is open to anyone with its link.';
  end if;

  if p_live_results and p_show_voters <> p_show_ballots then
    raise exception 'A poll showing in-progress results shows both who voted and the ballots, or neither';
  end if;

  if p_mode = 'invite' then
    v_mails := normalize_invite_emails(p_emails);
  end if;

  select array_agg(q.id order by q.question_position nulls first)
  into v_rows
  from poll_group_members(v_poll) q;

  select * into v_first from polls where id = v_rows[1];
  v_had := array_length(v_rows, 1);
  v_was_collecting := v_first.solicit_options and v_first.options_finalized_at is null;
  -- Whether the poll is collecting once this lands: it starts soliciting, or
  -- goes on collecting. One soliciting and already open for voting stays
  -- open, so its options are a ballot and are held to two.
  v_collecting := p_solicit_options and (v_was_collecting or not v_first.solicit_options);
  -- One question is a poll, not a group of one; see create_poll_group.
  v_group := case when v_count > 1 then coalesce(v_first.group_id, gen_random_uuid()) end;

  -- Questions past the last go first, so nothing below is checked against
  -- them. Their readers are told the question has gone (broadcast_poll_gone).
  if v_had > v_count then
    delete from polls where id = any(v_rows[v_count + 1 : v_had]);
  end if;

  for i in 0 .. v_count - 1 loop
    v_question := p_questions -> i;
    v_number := case when v_count > 1 then i + 1 end;

    if jsonb_typeof(v_question) is distinct from 'object' then
      raise exception 'Question % is not a question', i + 1;
    end if;

    v_question_title := null;
    if v_count > 1 then
      v_question_title := nullif(trim(coalesce(v_question ->> 'title', '')), '');

      if v_question_title is null then
        raise exception 'Question % needs a title', i + 1;
      end if;

      if length(v_question_title) > 100 then
        raise exception 'The title of question % is too long', i + 1;
      end if;
    end if;

    v_kind := coalesce(nullif(trim(coalesce(v_question ->> 'kind', '')), ''), 'option');
    if jsonb_typeof(v_question -> 'kind_value') not in ('number', 'null') then
      raise exception 'The number on question % is not a number', i + 1;
    end if;
    v_kind_value := (v_question ->> 'kind_value')::numeric;
    perform validate_kind(v_kind, v_kind_value, v_number);

    v_schedule := nullif(v_question -> 'schedule', 'null'::jsonb);
    if v_schedule is not null then
      perform validate_calendar_kind(v_kind, v_number);
      perform validate_schedule(v_schedule);
    end if;

    if i < v_had then
      -- A slot kept: its content rewritten in place.
      v_id := v_rows[i + 1];
      perform validate_poll_row(v_title, v_description, v_kind, p_show_voters);

      -- The options and the listed voters are the question's, so they go
      -- with what it asked. guard_options_frozen stands aside for the poll
      -- named here, as for creator_edit_options.
      perform set_config('app.editing_options', v_id::text, true);
      delete from candidates where poll_id = v_id;
      perform set_config('app.editing_options', '', true);
      delete from carried_weights where poll_id = v_id;

      -- Collecting is options_finalized_at being null on a soliciting poll,
      -- so a poll that stops soliciting loses the column
      -- (polls_options_finalized_ck) and one that starts again collects.
      update polls set
        title = v_title,
        description = v_description,
        question_title = v_question_title,
        group_id = v_group,
        question_position = v_number,
        kind = v_kind,
        schedule = v_schedule,
        kind_value = v_kind_value,
        mode = p_mode,
        show_voters = p_show_voters,
        show_ballots = p_show_ballots,
        solicit_options = p_solicit_options,
        live_results = p_live_results,
        options_finalized_at = case when p_solicit_options then options_finalized_at end
      where id = v_id;

      perform insert_poll_options(v_id, v_kind, v_question -> 'options', v_collecting);
    else
      -- A new slot, at the end. Its invitees are inserted with it, and are
      -- not emailed: only the first question is (trg_send_invite_email).
      v_id := insert_poll_row(
        v_title, v_description, v_question_title, v_question -> 'options', v_mails, p_mode,
        p_show_voters, p_show_ballots, p_solicit_options, v_group, v_number, v_kind,
        v_schedule, v_kind_value
      );

      -- One poll, one retention date (poll_expires_at), and one stage: a
      -- question added to a poll already open for voting is open too.
      update polls set
        created_at = v_first.created_at,
        live_results = p_live_results,
        options_finalized_at = case when p_solicit_options and not v_collecting
          then v_first.options_finalized_at end
      where id = v_id;
    end if;

    v_ids := v_ids || v_id;
  end loop;

  -- insert_poll_row let a new question of a soliciting poll start short, as
  -- creation does; where the poll is open for voting it is a ballot already,
  -- and held to finalize_options' floor, named the same way.
  if not v_collecting then
    select q.question_title into v_short
    from polls q
    left join candidates c on c.poll_id = q.id
    where q.id = any(v_ids)
    group by q.id, q.question_position, q.question_title
    having count(c.id) < 2
    order by min(q.question_position) nulls first
    limit 1;

    if found then
      if v_short.question_title is null then
        raise exception 'Add at least two options';
      end if;
      raise exception 'Add at least two options to "%"', v_short.question_title;
    end if;
  end if;

  -- The invite list, on every question. An open poll has none
  -- (guard_invitee_changes); an invite poll keeps the rows of people still
  -- on it and adds the rest, so only the people newly on it are emailed --
  -- by the first question's insert, as at creation. Their invitation is
  -- read off the poll as it now stands (poll_invite_kind).
  if p_mode = 'open' then
    delete from invited_voters where poll_id = any(v_ids);
  else
    delete from invited_voters
    where poll_id = any(v_ids) and email <> all(coalesce(v_mails, array[]::text[]));

    for i in 1 .. array_length(v_ids, 1) loop
      insert into invited_voters (poll_id, email)
      select v_ids[i], m
      from unnest(coalesce(v_mails, array[]::text[])) with ordinality as t(m, ord)
      where not exists (
        select 1 from invited_voters iv where iv.poll_id = v_ids[i] and iv.email = m
      )
      order by ord;
    end loop;
  end if;

  -- Names are the poll's and are given again whole, all or none, as at
  -- creation (apply_invitee_names). Nobody has answered, so no invitee has
  -- a name of their own worth keeping.
  update invited_voters set name = null, voter_name = null
  where poll_id = any(v_ids) and (name is not null or voter_name is not null);

  if p_mode = 'invite' then
    perform apply_invitee_names(v_ids[1], p_invitee_names);
  end if;

  -- After the invite list, which an invite poll's listed voters are checked
  -- against.
  for i in 1 .. array_length(v_ids, 1) loop
    perform insert_carried_weights(
      v_ids[i], p_questions -> (i - 1) -> 'carried', case when v_count > 1 then i end
    );
  end loop;

  -- The invitations asked for options and the poll now asks for votes: the
  -- same news finalize_options sends.
  if v_was_collecting and not p_solicit_options then
    perform notify_poll_opened(v_ids[1], false);
  end if;

  return v_ids[1];
end;
$$;

alter function public.update_poll(uuid, text, text, jsonb, text[], text, boolean, boolean, boolean, boolean, jsonb) owner to postgres;

comment on function public.update_poll(uuid, text, text, jsonb, text[], text, boolean, boolean, boolean, boolean, jsonb) is
  'The creator edits the whole poll -- title, description, invite list, settings and questions, in create_poll_group''s shape -- until anybody has answered it (poll_editable), under every rule creation applies. Questions are slots by position: the first row is kept (its id is the link), each kept row is rewritten in place with fresh options, new questions are added at the end and questions past the last are deleted. Only people newly on the invite list are emailed. A poll that stops collecting is announced as open for voting. Returns the first question''s id.';

revoke all on function public.update_poll(uuid, text, text, jsonb, text[], text, boolean, boolean, boolean, boolean, jsonb) from public;
grant all on function public.update_poll(uuid, text, text, jsonb, text[], text, boolean, boolean, boolean, boolean, jsonb) to authenticated;


-- The creator's page says whether the poll can still be edited, so offering
-- *Edit poll* costs no request of its own.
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
      'editable', case when v_creator then poll_editable(v_poll) else null end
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
