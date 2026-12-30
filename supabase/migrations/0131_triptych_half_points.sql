-- Triptych (https://github.com/RobertPakko/triptych) gives half a point for a
-- wrong movement guess that is a near miss, so its community scores record
-- which rounds had one and can be read in half points.
--
-- `score` stays the count of exactly right answers, and the summary's
-- `players`, `scores` and `correct` stay as they are: cached copies of the
-- old client still read them, and still submit without p_close.

alter table public.triptych_scores
  add column close boolean[] not null default '{f,f,f,f,f}',
  add constraint triptych_scores_close_ck
    check (cardinality(close) = 5 and array_position(close, null) is null);

comment on column public.triptych_scores.close is
  'One flag per round: the movement guess was wrong but a near miss, worth half a point. `score` does not count these.';

-- Dropped rather than overloaded: beside a four-argument function with a
-- default, a three-argument call would be ambiguous.
drop function public.triptych_submit_score(date, uuid, boolean[]);

create function public.triptych_submit_score(
  p_date date,
  p_player uuid,
  p_correct boolean[],
  -- Cached copies of the old client send three arguments.
  p_close boolean[] default '{f,f,f,f,f}'
) returns void
language plpgsql security definer
set search_path to 'public'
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

  if cardinality(p_close) is distinct from 5 or array_position(p_close, null) is not null then
    raise exception 'A finished game has exactly five near-miss flags';
  end if;

  -- p_correct runs artist, movement, artist, movement, so round i's movement
  -- is answer i * 2. Matched by ordinality rather than subscript, since an
  -- array's subscripts need not start at one.
  if exists (
    select 1
      from unnest(p_close) with ordinality r(is_close, i)
      join unnest(p_correct) with ordinality a(is_correct, n) on a.n = r.i * 2
     where r.is_close and a.is_correct
  ) then
    raise exception 'A movement cannot be both correct and a near miss';
  end if;

  -- The first finish from a device stands; replaying from the archive or
  -- retrying after a dropped connection changes nothing.
  insert into triptych_scores (puzzle_date, player_id, correct, score, close)
  values (
    p_date, p_player, p_correct,
    (select count(*) from unnest(p_correct) c where c),
    p_close
  )
  on conflict (puzzle_date, player_id) do nothing;
end $$;

comment on function public.triptych_submit_score(date, uuid, boolean[], boolean[]) is
  'Triptych only (https://github.com/RobertPakko/triptych): records a finished game.';

revoke all on function public.triptych_submit_score(date, uuid, boolean[], boolean[]) from public;
grant execute on function public.triptych_submit_score(date, uuid, boolean[], boolean[])
  to anon, authenticated, service_role;

create or replace function public.triptych_score_summary(p_date date) returns jsonb
language sql stable security definer
set search_path to 'public'
as $$
  select jsonb_build_object(
    'players', (select count(*) from triptych_scores where puzzle_date = p_date),
    'scores', coalesce(
      (select jsonb_object_agg(score, n)
         from (select score, count(*) n from triptych_scores
                where puzzle_date = p_date group by score) s),
      '{}'::jsonb),
    -- Keyed by total half points, 0 to 20: two for each right answer and one
    -- for each near miss.
    'half_points', coalesce(
      (select jsonb_object_agg(half_points, n)
         from (select t.score * 2 + (select count(*) from unnest(t.close) c where c) half_points,
                      count(*) n
                 from triptych_scores t
                where t.puzzle_date = p_date group by 1) h),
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
  'Triptych only (https://github.com/RobertPakko/triptych): the score histograms (whole answers, and half points) and per-answer counts for one puzzle.';
