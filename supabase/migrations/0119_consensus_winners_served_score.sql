-- Consensus winners: each winner also reports the stars it is given by the
-- voters it serves best (best_for_score), so the card can say how well each
-- winner suits its own group. An average over every voter made each winner
-- look disliked, when the point of the set is that every voter has something
-- they like in it. Same signature and return type, so grants are kept.


CREATE OR REPLACE FUNCTION "public"."poll_consensus_winners"("p_poll_id" "uuid", "p_excluded" "uuid"[], "p_winners" integer) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_kind text;
  v_kind_value numeric;
  v_k int;
  v_voters int;
  v_options int;
  v_second bigint[];
  v_pick int[];
  v_chosen uuid[];
  v_served int[];
  v_floor int;
  v_single int;
  v_winners jsonb;
begin
  -- A poll has at most a few hundred options; anything longer is not a list
  -- a reader built by pressing buttons.
  if coalesce(array_length(p_excluded, 1), 0) > 1000 then
    raise exception 'Too many options left out';
  end if;

  select kind, kind_value into v_kind, v_kind_value from polls where id = p_poll_id;

  v_k := coalesce(
    p_winners,
    case when v_kind = 'consensus_winners' then v_kind_value::int end,
    2);
  perform validate_winner_count(v_k);

  select count(*) into v_voters from counted_ballots(p_poll_id) where poll_id = p_poll_id;
  if v_voters = 0 then
    raise exception 'No votes were cast in this poll';
  end if;

  -- The search's weights are powers of the number of voters, and must fit a
  -- bigint summed over every voter.
  if v_voters > 5000 then
    raise exception 'This poll has too many ballots to choose its consensus winners';
  end if;

  -- Every option counted, numbered in the order the search starts from (most
  -- stars first), with one mask per star level over the ballots in a fixed
  -- order. A missing score reads as 0, as the tally reads it.
  drop table if exists _consensus_masks;
  create temp table _consensus_masks on commit drop as
  select
    (row_number() over (order by t.total desc, t.name, t.id))::int as o,
    t.id,
    t.name,
    t.total,
    (t.total::bigint << 32) + ('x' || substr(md5(p_poll_id::text || t.id::text), 1, 7))::bit(28)::bigint as second,
    t.m1, t.m2, t.m3, t.m4, t.m5
  from (
    select
      c.id,
      c.name,
      coalesce(sum(s.score), 0)::int as total,
      string_agg(case when coalesce(s.score, 0) >= 1 then '1' else '0' end, '' order by b.id)::bit varying as m1,
      string_agg(case when coalesce(s.score, 0) >= 2 then '1' else '0' end, '' order by b.id)::bit varying as m2,
      string_agg(case when coalesce(s.score, 0) >= 3 then '1' else '0' end, '' order by b.id)::bit varying as m3,
      string_agg(case when coalesce(s.score, 0) >= 4 then '1' else '0' end, '' order by b.id)::bit varying as m4,
      string_agg(case when coalesce(s.score, 0) >= 5 then '1' else '0' end, '' order by b.id)::bit varying as m5
    from candidates c
    join counted_ballots(p_poll_id) b on b.poll_id = p_poll_id
    left join scores s on s.ballot_id = b.id and s.candidate_id = c.id
    where c.poll_id = p_poll_id
      and not (c.id = any(coalesce(p_excluded, '{}'::uuid[])))
    group by c.id, c.name
  ) t;

  alter table _consensus_masks add primary key (o);

  select count(*)::int, array_agg(second order by o) into v_options, v_second from _consensus_masks;

  if v_options = 0 then
    raise exception 'Every option has been left out';
  end if;

  v_pick := consensus_set_search(v_voters, v_second, v_k);

  select array_agg(id) into v_chosen from _consensus_masks where o = any(v_pick);

  -- What each voter is served: the most stars they gave any option chosen.
  drop table if exists _consensus_served;
  create temp table _consensus_served on commit drop as
  select b.id as bid, coalesce(max(s.score), 0)::int as served
  from counted_ballots(p_poll_id) b
  left join scores s on s.ballot_id = b.id and s.candidate_id = any(v_chosen)
  where b.poll_id = p_poll_id
  group by b.id;

  select min(served) into v_floor from _consensus_served;

  select array_agg((select count(*)::int from _consensus_served where served = level) order by level)
  into v_served
  from generate_series(0, 5) level;

  -- The consensus option's floor: the best one option alone could do.
  select max(f) into v_single
  from (
    select min(coalesce(s.score, 0)) as f
    from _consensus_masks c
    join counted_ballots(p_poll_id) b on b.poll_id = p_poll_id
    left join scores s on s.ballot_id = b.id and s.candidate_id = c.id
    group by c.id
  ) floors;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', w.id,
    'name', w.name,
    'total_score', w.total,
    'best_for', w.best_for,
    'best_for_score', w.best_for_score
  ) order by w.best_for desc, w.total desc, w.name, w.id), '[]'::jsonb)
  into v_winners
  from (
    -- The voters each winner serves best (each, where several tie), and the
    -- stars they gave it, which is what each of them is served.
    select c.id, c.name, c.total, best.n as best_for, best.stars as best_for_score
    from _consensus_masks c
    cross join lateral (
      select count(*)::int as n, coalesce(sum(v.served), 0)::int as stars
        from _consensus_served v
        join scores s on s.ballot_id = v.bid and s.candidate_id = c.id
       where v.served > 0 and s.score = v.served
    ) best
    where c.id = any(v_chosen)
  ) w;

  return jsonb_build_object(
    'winners', v_winners,
    'winner_count', cardinality(v_chosen),
    'floor', v_floor,
    'served', to_jsonb(v_served),
    'single_floor', v_single,
    'option_count', v_options,
    'voter_count', v_voters
  );
end;
$$;
