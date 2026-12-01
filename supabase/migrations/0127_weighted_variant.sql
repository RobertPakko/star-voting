-- The *Weighted variant*: any finished question whose ballots are published
-- with names on them, counted as though it had been a weighted poll, with the
-- weights a reader types beside each ballot of the sheet. It is to weighted
-- polls what poll_sequential is to sequential ones.
--
-- The typed weights reach the count as the sequential variant's N do: a
-- transaction-local setting (app.voter_weights) that poll_weighted sets and
-- clears, read through ballot_weight() wherever a count used to read
-- ballots.weight. So every count that weighs voters works unchanged.

create or replace function public.ballot_weight(p_poll_id uuid)
returns table(ballot_id uuid, weight numeric)
    language sql stable security definer
    set search_path to 'public'
    as $$
  select b.id,
         case when o.j ->> 'poll' = p_poll_id::text
              then (o.j -> 'weight' ->> b.id::text)::numeric
              else b.weight end
  from counted_ballots(p_poll_id) b,
       (select nullif(current_setting('app.voter_weights', true), '')::jsonb as j) o
  where b.poll_id = p_poll_id
$$;

alter function public.ballot_weight(uuid) owner to postgres;
revoke all on function public.ballot_weight(uuid) from public;
comment on function public.ballot_weight(uuid) is 'The weight each ballot of a question was cast at by its voter''s weight, or the one a weighted count after the fact gave it (app.voter_weights, set by poll_weighted). Null where its voter was given none. Internal.';


CREATE OR REPLACE FUNCTION "public"."poll_ballot_weights"("p_poll_id" "uuid") RETURNS TABLE("ballot_id" "uuid", "weight" numeric)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select g.ballot_id, coalesce(b.weight, 1) * (5 + m.low) / (5 + coalesce(g.given, 0))
  from ballot_given(p_poll_id) g
  join ballot_weight(p_poll_id) b on b.ballot_id = g.ballot_id,
       (select coalesce(min(given), 0) as low from ballot_given(p_poll_id)) m
$$;



CREATE OR REPLACE FUNCTION "public"."poll_is_weighted"("p_poll_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (select 1 from ballot_given(p_poll_id) where given is not null)
      or exists (select 1 from ballot_weight(p_poll_id) b where b.weight is not null)
$$;



CREATE OR REPLACE FUNCTION "public"."poll_multiple_winners"("p_poll_id" "uuid", "p_excluded" "uuid"[]) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_ballots uuid[];
  v_given numeric[];
  v_shares numeric[];
  v_weights numeric[];
  v_scale numeric;
  v_pool uuid[];
  v_round jsonb;
  v_finalists uuid[];
  v_winner uuid;
  v_placed uuid[];
  v_placed_json jsonb;
  v_finalist_names jsonb;
  v_spots jsonb := '[]'::jsonb;
  v_place int := 1;
begin
  -- A poll has at most a few hundred options; anything longer is not a list
  -- a reader built by pressing buttons.
  if coalesce(array_length(p_excluded, 1), 0) > 1000 then
    raise exception 'Too many options left out';
  end if;

  -- The stars each ballot has given the winners so far, in v_ballots' order:
  -- those it was cast with, on a sequential question, and nothing otherwise;
  -- and the weight its voter was given, on a question with weighted voters,
  -- one otherwise. A ballot's strength is its weight times 5 / (5 + SUM).
  select coalesce(array_agg(g.id order by g.id), '{}'::uuid[]),
         coalesce(array_agg(coalesce(g.given, 0) order by g.id), '{}'::numeric[]),
         coalesce(array_agg(coalesce(b.weight, 1) order by g.id), '{}'::numeric[]),
         5 + coalesce(min(g.given), 0)
  into v_ballots, v_given, v_shares, v_scale
  from ballot_given(p_poll_id) g(id, given)
  join ballot_weight(p_poll_id) b on b.ballot_id = g.id;

  if coalesce(array_length(v_ballots, 1), 0) = 0 then
    raise exception 'No votes were cast in this poll';
  end if;

  select coalesce(array_agg(id), '{}'::uuid[]) into v_pool
  from candidates
  where poll_id = p_poll_id
    and not (id = any(coalesce(p_excluded, '{}'::uuid[])));

  while coalesce(array_length(v_pool, 1), 0) > 0 and v_place <= poll_results_rows() loop
    select array_agg(w * v_scale / (5 + g) order by ord) into v_weights
    from unnest(v_given, v_shares) with ordinality u(g, w, ord);

    v_round := weighted_star_round(p_poll_id, v_pool, v_ballots, v_weights);

    select coalesce(array_agg(x::uuid), '{}'::uuid[]) into v_finalists
    from jsonb_array_elements_text(v_round->'finalists') x;

    v_winner := (v_round->>'winner_id')::uuid;

    if v_winner is null then
      v_placed := v_finalists;
    else
      v_placed := array[v_winner];
    end if;

    exit when coalesce(array_length(v_placed, 1), 0) = 0;

    -- Each placed option at the weighted total it was elected on.
    select jsonb_agg(jsonb_build_object('id', r.cid, 'name', r.name, 'total_score', r.total)
                     order by r.total desc, r.name)
    into v_placed_json
    from _wround r where r.cid = any(v_placed);

    select coalesce(jsonb_agg(t.name order by f.ord), '[]'::jsonb)
    into v_finalist_names
    from unnest(v_finalists) with ordinality f(cid, ord)
    join candidates t on t.id = f.cid;

    v_spots := v_spots || jsonb_build_array(jsonb_build_object(
      'place', v_place,
      'options', v_placed_json,
      'finalists', v_round->'finalists',
      'finalist_names', v_finalist_names,
      'runoff', v_round->'runoff',
      'tiebreaks', v_round->'tiebreaks'));

    v_place := v_place + array_length(v_placed, 1);

    -- Every ballot is charged the stars it gave whatever was placed.
    select array_agg(u.g + coalesce((
             select sum(s.score) from scores s
             where s.ballot_id = v_ballots[u.ord::int] and s.candidate_id = any(v_placed)), 0)
           order by u.ord)
    into v_given
    from unnest(v_given) with ordinality u(g, ord);

    select coalesce(array_agg(x), '{}'::uuid[]) into v_pool
    from unnest(v_pool) x
    where not (x = any(v_placed));
  end loop;

  return v_spots;
end;
$$;



CREATE OR REPLACE FUNCTION "public"."poll_fractional_winners"("p_poll_id" "uuid", "p_excluded" "uuid"[]) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_pool uuid[];
  v_k int;
  v_counts float8[];
  v_scores float8[];
  v_p float8[];
  v_sum float8 := 0;
  j int;
begin
  -- A poll has at most a few hundred options; anything longer is not a list
  -- a reader built by pressing buttons.
  if coalesce(array_length(p_excluded, 1), 0) > 1000 then
    raise exception 'Too many options left out';
  end if;

  if not exists (select 1 from counted_ballots(p_poll_id) where poll_id = p_poll_id) then
    raise exception 'No votes were cast in this poll';
  end if;

  -- The pool: the options with the most stars, ties on stars going to more
  -- five-star votes, then by id, so the same ballots give the same pool.
  -- Stars and votes at each ballot's weight, on a question with weighted
  -- voters; every other ballot weighs one.
  select coalesce(array_agg(cid order by total desc, five_stars desc, cid), '{}'::uuid[])
  into v_pool
  from (
    select cand.id as cid,
           coalesce(sum(s.score * coalesce(bw.weight, 1)), 0) as total,
           coalesce(sum(coalesce(bw.weight, 1)) filter (where s.score = 5), 0) as five_stars
    from candidates cand
    left join counted_scores(p_poll_id) s on s.candidate_id = cand.id
    left join ballot_weight(p_poll_id) bw on bw.ballot_id = s.ballot_id
    where cand.poll_id = p_poll_id
      and not (cand.id = any(coalesce(p_excluded, '{}'::uuid[])))
    group by cand.id
    order by total desc, five_stars desc, cand.id
    limit poll_results_rows()
  ) top;

  v_k := coalesce(array_length(v_pool, 1), 0);
  if v_k = 0 then
    return '[]'::jsonb;
  end if;

  -- Every ballot's scores for the pool, in the pool's order (a missing score
  -- is 0), folded into distinct patterns. A pattern of all zeros is dropped.
  -- A pattern counts the weight of the ballots that cast it: one each, or on
  -- a question with weighted voters the weight each voter was given, which
  -- makes the product being maximised each voter's satisfaction raised to
  -- their weight. (A sequential ballot's weight is not read: a sequential
  -- question cannot ask for a split.)
  select coalesce(array_agg(n::float8 order by pattern), '{}'),
         coalesce(array_agg(pattern order by pattern), '{}')
  into v_counts, v_scores
  from (
    select pattern, sum(weight) as n
    from (
      select bl.id,
             coalesce(bw.weight, 1) as weight,
             array_agg(coalesce(s.score, 0)::float8 order by o.ord) as pattern
      from counted_ballots(p_poll_id) bl
      join ballot_weight(p_poll_id) bw on bw.ballot_id = bl.id
      cross join unnest(v_pool) with ordinality o(cid, ord)
      left join scores s on s.ballot_id = bl.id and s.candidate_id = o.cid
      where bl.poll_id = p_poll_id
      group by bl.id, bw.weight
    ) per_ballot
    where pattern <> array_fill(0::float8, array[v_k])
    group by pattern
  ) patterns;

  -- array_agg of arrays makes a two-dimensional array; flatten it, so that
  -- pattern i's score for option j is v_scores[(i - 1) * k + j].
  select coalesce(array_agg(x), '{}') into v_scores from unnest(v_scores) x;

  -- Nobody starred any of them: there is nothing to share.
  if coalesce(array_length(v_counts, 1), 0) = 0 then
    return (
      select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name, 'share', 0)
                       order by o.name, o.id)
      from candidates o where o.id = any(v_pool));
  end if;

  -- No share can be more than the whole, so a cap of one on every option is
  -- the unbudgeted problem.
  v_p := nash_capped_shares(v_scores, v_counts, array_fill(1::float8, array[v_k]));

  -- Shares too small to matter are 0, and the rest are scaled back up to sum
  -- to 1.
  for j in 1..v_k loop
    if v_p[j] < 1e-6 then
      v_p[j] := 0;
    end if;
    v_sum := v_sum + v_p[j];
  end loop;

  return (
    select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name,
                                        'share', round((s.share / v_sum)::numeric, 6))
                     order by s.share desc, o.name, o.id)
    from unnest(v_pool, v_p) s(cid, share)
    join candidates o on o.id = s.cid);
end;
$$;



create or replace function public.poll_weighted(p_poll_id uuid, p_kind text, p_weights numeric[])
returns jsonb
    language plpgsql security definer
    set search_path to 'public'
    as $$
declare
  v_poll polls;
  v_ballots uuid[];
  v_map jsonb;
  v_result jsonb;
  w numeric;
begin
  select * into v_poll from polls where id = p_poll_id;

  -- A weight on one ballot moves the result by that ballot's scores, so
  -- comparing counts would read a private ballot off them; on a named sheet
  -- every ballot is in plain view already.
  if not (v_poll.show_voters and v_poll.show_ballots) then
    raise exception 'Only a poll that publishes its ballots with names on them can be counted as a weighted poll';
  end if;

  if v_poll.schedule is not null then
    raise exception 'A time poll cannot be counted as a weighted poll';
  end if;

  -- One variant per question: a sequence's or the creator's weights are
  -- already on its ballots.
  if poll_is_weighted(p_poll_id) then
    raise exception 'A poll whose ballots already carry weights cannot be counted as a weighted poll';
  end if;

  if p_kind is null or p_kind not in ('option', 'ranking', 'multiple', 'fractional') then
    raise exception 'Only the best option, multiple winners, proportional winners or fractional winners can be counted as a weighted poll';
  end if;

  -- The sheet's order, which is how the reader gave the weights.
  select coalesce(array_agg(b.id order by lower(ballot_voter_label(b)), b.id), '{}'::uuid[])
  into v_ballots
  from ballots b
  where b.poll_id = p_poll_id;

  if cardinality(v_ballots) = 0 then
    raise exception 'No votes were cast in this poll';
  end if;

  if coalesce(cardinality(p_weights), 0) <> cardinality(v_ballots) then
    raise exception 'Give every ballot a weight';
  end if;

  foreach w in array p_weights loop
    perform validate_voter_weight(w, 'A weight');
  end loop;

  select jsonb_object_agg(u.b::text, u.w) into v_map
  from unnest(v_ballots, p_weights) u(b, w);

  perform set_config('app.voter_weights',
                     jsonb_build_object('poll', p_poll_id, 'weight', v_map)::text, true);

  v_result := case p_kind
                when 'multiple' then poll_multiple_winners(p_poll_id, '{}')
                when 'fractional' then poll_fractional_winners(p_poll_id, '{}')
                else poll_ranking(p_poll_id) end;

  perform set_config('app.voter_weights', '', true);

  return v_result;
end;
$$;

alter function public.poll_weighted(uuid, text, numeric[]) owner to postgres;
revoke all on function public.poll_weighted(uuid, text, numeric[]) from public;
comment on function public.poll_weighted(uuid, text, numeric[]) is 'A finished question counted as a weighted poll, every ballot at the weight given for it in the sheet''s order: the best option or multiple winners (the ranking), proportional winners, or fractional winners. Only on a question publishing its ballots with names on them. Nothing is stored. Internal.';


create or replace function public.get_poll_weighted(p_poll_id uuid, p_kind text, p_weights numeric[])
returns jsonb
    language plpgsql security definer
    set search_path to 'public'
    as $$
begin
  perform assert_results_readable(p_poll_id);
  return poll_weighted(p_poll_id, p_kind, p_weights);
end;
$$;

alter function public.get_poll_weighted(uuid, text, numeric[]) owner to postgres;
revoke all on function public.get_poll_weighted(uuid, text, numeric[]) from public;
grant all on function public.get_poll_weighted(uuid, text, numeric[]) to authenticated;


create or replace function public.open_poll_weighted(p_poll_id uuid, p_kind text, p_weights numeric[])
returns jsonb
    language plpgsql security definer
    set search_path to 'public'
    as $$
begin
  perform assert_open_results_readable(p_poll_id);
  return poll_weighted(p_poll_id, p_kind, p_weights);
end;
$$;

alter function public.open_poll_weighted(uuid, text, numeric[]) owner to postgres;
revoke all on function public.open_poll_weighted(uuid, text, numeric[]) from public;
grant all on function public.open_poll_weighted(uuid, text, numeric[]) to anon;
grant all on function public.open_poll_weighted(uuid, text, numeric[]) to authenticated;
