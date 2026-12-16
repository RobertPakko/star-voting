-- How many polls ChoiceLab has been used for, for the home page's
-- "Used for N polls and counting".
--
-- A running total rather than a count of `polls`: polls are purged at six
-- months and deleted with their creator, so a count of rows would go down,
-- and "and counting" promises it never does. Only an insert moves it. A
-- group of questions is one poll, counted on its first question; an edit
-- rewrites the first question in place and adds later ones, so it counts
-- nothing.
--
-- The total starts from the polls alive when this runs. Polls purged before
-- it are gone and cannot be counted.

create table public.poll_stats (
  id boolean primary key default true check (id),
  polls_created bigint not null default 0
);

alter table public.poll_stats owner to postgres;
alter table public.poll_stats enable row level security;
revoke all on table public.poll_stats from anon, authenticated;
comment on table public.poll_stats is 'One row: how many polls have ever been made (a group counting once), for the home page. Raised by count_poll_created, never lowered: deleting or purging a poll leaves it alone. RLS on, no policies, no grants; read through poll_count.';

-- Seeded in the same transaction as the trigger, so no poll is missed or
-- counted twice. Restated in after-squash.sql, since a squash keeps the
-- table and not its row.
insert into public.poll_stats (polls_created)
  select count(*) from public.polls where question_position is null or question_position = 1
on conflict (id) do nothing;


create function public.count_poll_created() returns trigger
    language plpgsql security definer
    set search_path to 'public'
    as $$
begin
  -- An upsert, so a database whose row went missing starts counting again
  -- rather than updating nothing for ever.
  insert into poll_stats (polls_created) values (1)
  on conflict (id) do update set polls_created = poll_stats.polls_created + 1;
  -- Once per transaction, however many polls it made.
  perform announce('poll-count', 'poll_created');
  return null;
end;
$$;

alter function public.count_poll_created() owner to postgres;
revoke all on function public.count_poll_created() from public;
comment on function public.count_poll_created() is 'Adds a new poll to poll_stats and tells the poll-count topic. Internal.';

create trigger polls_count_created
  after insert on public.polls
  for each row
  when (new.question_position is null or new.question_position = 1)
  execute function public.count_poll_created();


create function public.poll_count() returns bigint
    language sql stable security definer
    set search_path to 'public'
    as $$
  select coalesce((select polls_created from poll_stats), 0)
$$;

alter function public.poll_count() owner to postgres;
revoke all on function public.poll_count() from public;
grant execute on function public.poll_count() to anon, authenticated, service_role;
comment on function public.poll_count() is 'How many polls have ever been made, for the home page. Never goes down.';


-- The home page listens on `poll-count` as well as the topics it always
-- could, with the same rule: received by anybody, sent by nobody but the
-- database. Restated in after-squash.sql.
drop policy if exists "live updates are received, never sent" on realtime.messages;
create policy "live updates are received, never sent" on realtime.messages
  for select to anon, authenticated
  using (
    realtime.messages.extension = 'broadcast'
    and (
      realtime.topic() like 'poll:%'
      or realtime.topic() = 'poll-count'
      or realtime.topic() = 'user:' || (select auth.uid())::text
    )
  );
