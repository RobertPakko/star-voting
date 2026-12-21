-- The creator may change what a question asks for -- its choice and the
-- choice's number -- after people have answered, until the results are out.
--
-- The ballot never shows the kind, so nobody voted under it: changing it
-- changes which result the page opens on, and on a live poll which result is
-- drawn under the question. What stays fixed is everything a voter can see
-- or was promised (the settings), and the variant, which is either the
-- ballot itself (a calendar), or bound up with every ballot already cast (a
-- sequence's or a weighted poll's weights, claimed when each was cast), or
-- with every option (a budget's costs). Within its variant a question may
-- take any choice that variant takes.
--
-- One exception, for privacy: a question whose ballots are private cannot
-- become an option assignment. On another kind of question an assignment is
-- offered only where ballots are published (see poll_assignment), because a
-- count shaped by its reader names each voter's favourite; the same holds
-- for a creator choosing the shape after the votes are in.

create or replace function public.poll_choice_kinds(p_poll public.polls)
returns text[]
language sql stable security definer
set search_path to 'public'
as $$
  -- In the order the create form offers them (CHOICE_ORDER), each budget
  -- kind with the choice it budgets.
  select coalesce(array_agg(k order by ord), array[]::text[])
  from unnest(array[
    'option', 'consensus', 'consensus_winners', 'ranking', 'ranking_budget', 'multiple',
    'budget', 'fractional', 'fractional_budget', 'assignment', 'groups', 'mixed_groups'
  ]) with ordinality as t(k, ord)
  where p_poll.closed_at is null
    and not poll_results_revealed(p_poll)
    -- The budget variant: its options carry costs, so it keeps them.
    and (k in ('budget', 'ranking_budget', 'fractional_budget'))
      = (p_poll.kind in ('budget', 'ranking_budget', 'fractional_budget'))
    -- A calendar takes every choice but a budget, which the line above
    -- already keeps it from (validate_calendar_kind).
    -- Weighted voters and a sequence take the kinds insert_carried_weights
    -- lets them.
    and (k in ('option', 'ranking', 'multiple', 'fractional')
         or not exists (select 1 from carried_weights w
                        where w.poll_id = p_poll.id and w.weight is not null))
    and (k in ('option', 'ranking', 'multiple')
         or not exists (select 1 from carried_weights w
                        where w.poll_id = p_poll.id and w.given is not null))
    -- The kinds that name voters need a poll that shows them (validate_poll_row).
    and (k not in ('assignment', 'groups', 'mixed_groups') or p_poll.show_voters)
    -- See the head of this file.
    and (k <> 'assignment' or p_poll.show_ballots or p_poll.kind = 'assignment');
$$;

alter function public.poll_choice_kinds(public.polls) owner to postgres;

comment on function public.poll_choice_kinds(public.polls) is 'The kinds a question may be changed to by change_poll_choice: none once it is closed or its results are out; otherwise every kind its variant takes (a budget keeps to budget kinds, weighted or sequential voters to the kinds that weigh them), less the kinds that name voters on a poll hiding them, and less an option assignment on a poll whose ballots are private. Internal.';

revoke all on function public.poll_choice_kinds(public.polls) from public;


create or replace function public.poll_choice_kinds(p_poll_id uuid)
returns text[]
language plpgsql stable security definer
set search_path to 'public'
as $$
declare
  v_poll polls;
begin
  select * into v_poll from polls where id = p_poll_id and created_by = auth.uid();

  if not found then
    raise exception 'Poll not found';
  end if;

  return poll_choice_kinds(v_poll);
end;
$$;

alter function public.poll_choice_kinds(uuid) owner to postgres;

comment on function public.poll_choice_kinds(uuid) is 'For the creator: the kinds this question may be changed to now (change_poll_choice), in the order the create form offers them. Empty once the results are out.';

revoke all on function public.poll_choice_kinds(uuid) from public;
grant all on function public.poll_choice_kinds(uuid) to authenticated;


create or replace function public.change_poll_choice(p_poll_id uuid, p_kind text, p_kind_value numeric default null)
returns void
language plpgsql security definer
set search_path to 'public'
as $$
declare
  v_poll polls;
  v_budget boolean;
begin
  perform lock_poll(p_poll_id);

  select * into v_poll from polls where id = p_poll_id and created_by = auth.uid();

  if not found then
    raise exception 'Poll not found';
  end if;

  if v_poll.closed_at is not null or poll_results_revealed(v_poll) then
    raise exception 'The results are out, so what this question asks for can no longer change';
  end if;

  perform validate_kind(p_kind, p_kind_value);
  perform validate_poll_row(v_poll.title, v_poll.description, p_kind, v_poll.show_voters);

  v_budget := v_poll.kind in ('budget', 'ranking_budget', 'fractional_budget');

  if (p_kind in ('budget', 'ranking_budget', 'fractional_budget')) <> v_budget then
    raise exception 'A budget poll stays a budget poll, and any other poll stays what it is, once somebody has answered';
  end if;

  if p_kind = 'assignment' and not v_poll.show_ballots and v_poll.kind <> 'assignment' then
    raise exception 'An option assignment names each voter''s favourite, so a poll whose ballots are private cannot become one';
  end if;

  -- Every other rule, in one place; the messages above are the ones a
  -- reader is likeliest to meet.
  if not p_kind = any(poll_choice_kinds(v_poll)) then
    raise exception 'This question cannot be changed to that';
  end if;

  -- An option's number means what its kind says (option_cost): places on an
  -- assignment, a cost on a budget. A budget keeps its costs; places mean
  -- nothing to any other kind, so they go.
  if v_poll.kind = 'assignment' and p_kind <> 'assignment' then
    update candidates set kind_value = null
    where poll_id = p_poll_id and kind_value is not null;
  end if;

  -- Announced by polls_broadcast_update, so a live poll's readers re-read
  -- the result it now opens on.
  update polls set kind = p_kind, kind_value = p_kind_value
  where id = p_poll_id
    and (kind, kind_value) is distinct from (p_kind, p_kind_value);
end;
$$;

alter function public.change_poll_choice(uuid, text, numeric) owner to postgres;

comment on function public.change_poll_choice(uuid, text, numeric) is 'The creator changes what one question asks for -- its kind and the kind''s number -- until its results are out, answered or not. The ballot never shows the kind, so nothing a voter saw changes. Limited to poll_choice_kinds: the variant stays, and a poll with private ballots cannot become an option assignment. An assignment''s places are dropped when it stops being one.';

revoke all on function public.change_poll_choice(uuid, text, numeric) from public;
grant all on function public.change_poll_choice(uuid, text, numeric) to authenticated;
