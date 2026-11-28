-- Triptych's community scores.
--
-- NOT PART OF THIS APP. This table and its two functions belong to Triptych,
-- a separate daily art-guessing game (https://github.com/RobertPakko/triptych)
-- that shares this Supabase project rather than having one of its own.
-- Nothing in star-voting reads or writes them, and nothing here touches any
-- star-voting table. They are named triptych_* so they are never mistaken for
-- part of the poll schema.
--
-- One row per finished game: which of the ten answers (artist then movement,
-- for each of five rounds) a player got right. Triptych has no accounts; a
-- player is a random uuid the game keeps in localStorage, so a device counts
-- once per puzzle. That is a courtesy, not a defence -- anyone can invent
-- uuids -- and nothing rides on these numbers but a histogram.
--
-- The table has RLS on, no policies and no grants, like every other table
-- here. `anon` reaches it only through triptych_submit_score and
-- triptych_score_summary.

create table public.triptych_scores (
  puzzle_date date not null,
  player_id uuid not null,
  -- [round 1 artist, round 1 movement, round 2 artist, ...]
  correct boolean[] not null,
  score smallint not null,
  created_at timestamptz not null default now(),
  primary key (puzzle_date, player_id),
  constraint triptych_scores_correct_ck
    check (cardinality(correct) = 10 and array_position(correct, null) is null),
  constraint triptych_scores_score_ck check (score between 0 and 10)
);

comment on table public.triptych_scores is
  'Used only by Triptych (https://github.com/RobertPakko/triptych), not by star-voting. One finished game per device per puzzle. Written by triptych_submit_score, read by triptych_score_summary.';

alter table public.triptych_scores enable row level security;
revoke all on table public.triptych_scores from anon, authenticated;


create function public.triptych_submit_score(p_date date, p_player uuid, p_correct boolean[])
returns void
language plpgsql volatile security definer
set search_path = public
as $$
begin
  if p_date is null or p_player is null then
    raise exception 'A puzzle date and a player are required';
  end if;

  -- Puzzles roll over at the player's local midnight, so a player east of
  -- UTC can be up to a day ahead of the server. Triptych #1 is 2026-11-27.
  if p_date < date '2026-11-27' or p_date > (now() at time zone 'utc')::date + 1 then
    raise exception 'There is no puzzle on %', p_date;
  end if;

  if cardinality(p_correct) is distinct from 10 or array_position(p_correct, null) is not null then
    raise exception 'A finished game has exactly ten answers';
  end if;

  -- The first finish from a device stands; replaying from the archive or
  -- retrying after a dropped connection changes nothing.
  insert into triptych_scores (puzzle_date, player_id, correct, score)
  values (
    p_date, p_player, p_correct,
    (select count(*) from unnest(p_correct) c where c)
  )
  on conflict (puzzle_date, player_id) do nothing;
end $$;

comment on function public.triptych_submit_score(date, uuid, boolean[]) is
  'Triptych only (https://github.com/RobertPakko/triptych): records a finished game.';


-- Everything the score screen shows, in one read:
--   players  how many finished games the puzzle has
--   scores   {"<score>": <games>} for each score anyone reached
--   correct  ten counts, in the same order as triptych_scores.correct, of the
--            games that got each answer right
create function public.triptych_score_summary(p_date date)
returns jsonb
language sql stable security definer
set search_path = public
as $$
  select jsonb_build_object(
    'players', (select count(*) from triptych_scores where puzzle_date = p_date),
    'scores', coalesce(
      (select jsonb_object_agg(score, n)
         from (select score, count(*) n from triptych_scores
                where puzzle_date = p_date group by score) s),
      '{}'::jsonb),
    'correct', (
      select jsonb_agg(coalesce(n, 0) order by i)
        from generate_series(1, 10) i
        left join (
          select u.i, count(*) filter (where u.c) n
            from triptych_scores t, unnest(t.correct) with ordinality u(c, i)
           where t.puzzle_date = p_date
           group by u.i
        ) x using (i))
  );
$$;

comment on function public.triptych_score_summary(date) is
  'Triptych only (https://github.com/RobertPakko/triptych): the score histogram and per-answer counts for one puzzle.';


revoke all on function public.triptych_submit_score(date, uuid, boolean[]) from public;
revoke all on function public.triptych_score_summary(date) from public;
grant execute on function public.triptych_submit_score(date, uuid, boolean[]) to anon, authenticated, service_role;
grant execute on function public.triptych_score_summary(date) to anon, authenticated, service_role;
