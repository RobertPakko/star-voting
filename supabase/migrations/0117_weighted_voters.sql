-- Weighted voters: a question whose creator gives every voter a weight up
-- front -- units in a building, shares in a co-op, a household voting as
-- one -- and counts each ballot at it.
--
-- The weights ride the machinery a sequential question already has. The
-- creator's list is carried_weights, each row now holding either the stars
-- its voter gave earlier winners (given, a sequential question) or a weight
-- (weight, this one), never both; a ballot claims its row by its voter's
-- name or address as a sequential ballot does, and keeps the weight on
-- ballots.weight. Every count reads its weights through poll_ballot_weights,
-- which now multiplies the two: a sequential ballot's 5 / (5 + N) at a
-- weight of one, or a weighted ballot's weight at N = 0. So the best
-- option, multiple winners, the kept winner and All scores need nothing
-- else. Proportional winners starts each ballot at its weight and charges
-- on top (weight x 5 / (5 + SUM)), and fractional winners folds its
-- patterns by weight rather than by head, which is Nash welfare with each
-- voter's satisfaction raised to their weight.
--
-- The rules that make it its own variant:
--
--   * Only listed voters vote. A ballot whose voter has no row is refused,
--     not counted as a newcomer: a weight is the creator's to give.
--   * Who voted and the ballots are both shown. A creator who chooses the
--     weights freely could choose 1, 10 and 100 and read three private
--     ballots straight off the totals, so "neither" is not on offer here as
--     it is on a sequential poll; and on a poll hiding its voters a refused
--     name ("has already voted") would itself be a roster.
--   * A weight is a number above 0 and at most 1,000,000,000, to two places.
--     It is shown as entered: nothing is scaled, so a total reads in the
--     creator's own units.
--   * It goes on the best option, multiple winners, proportional winners or
--     fractional winners, and on nothing else that a question can take: not
--     a calendar, a sequence or a budget (one variant per question).
--   * The weights are frozen with the poll. An invitee added later must be
--     given one (invite_voter), and one removed takes their row with them.


-- ---------------------------------------------------------------------------
-- 1. The columns
-- ---------------------------------------------------------------------------

ALTER TABLE "public"."carried_weights" ALTER COLUMN "given" DROP NOT NULL;
ALTER TABLE "public"."carried_weights" ADD COLUMN "weight" numeric;
ALTER TABLE "public"."carried_weights"
  ADD CONSTRAINT "carried_weights_one_number_ck" CHECK ((("given" IS NULL) <> ("weight" IS NULL)));
ALTER TABLE "public"."carried_weights"
  ADD CONSTRAINT "carried_weights_weight_ck" CHECK ((("weight" IS NULL) OR ((("weight" > (0)::numeric) AND ("weight" <= (1000000000)::numeric)) AND ("weight" = "round"("weight", 2)))));

ALTER TABLE "public"."ballots" ADD COLUMN "weight" numeric;
ALTER TABLE "public"."ballots"
  ADD CONSTRAINT "ballots_weight_ck" CHECK ((("weight" IS NULL) OR ("weight" > (0)::numeric)));
ALTER TABLE "public"."ballots"
  ADD CONSTRAINT "ballots_one_weighting_ck" CHECK ((("given" IS NULL) OR ("weight" IS NULL)));

COMMENT ON TABLE "public"."carried_weights" IS 'The voters a question lists, each with one number: on a sequential question the stars it gave earlier winners (given), on a question with weighted voters its weight (weight). A name on an open poll, a lowercased address on an invite poll. Written by create_poll and create_poll_group, and by invite_voter and uninvite_voter for a weight; claimed by the first ballot that matches it, and let go again when an open ballot''s name is changed away from it. RLS on, no policies, no grants: which rows are claimed would be a list of who has voted.';

COMMENT ON COLUMN "public"."ballots"."weight" IS 'On a question with weighted voters, the weight the creator gave this ballot''s voter: the carried row its name or address claimed. Every count weighs the ballot by it (poll_ballot_weights). Null on every ballot of any other question. Set when cast; a revision moves it only by changing the name on an open poll''s ballot.';


-- ---------------------------------------------------------------------------
-- 2. Which questions weigh their voters, and a weight's rules
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "public"."poll_weighs_voters"("p_poll_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (
    select 1 from carried_weights where poll_id = p_poll_id and weight is not null
  )
$$;

ALTER FUNCTION "public"."poll_weighs_voters"("p_poll_id" "uuid") OWNER TO "postgres";

COMMENT ON FUNCTION "public"."poll_weighs_voters"("p_poll_id" "uuid") IS 'Whether this question gives its voters weights: the weighted voters variant. Internal.';

REVOKE ALL ON FUNCTION "public"."poll_weighs_voters"("p_poll_id" "uuid") FROM PUBLIC;


CREATE OR REPLACE FUNCTION "public"."validate_voter_weight"("p_value" numeric, "p_what" "text") RETURNS "void"
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO 'public'
    AS $$
begin
  if p_value is null or p_value <= 0 or p_value > 1000000000 or p_value <> round(p_value, 2) then
    raise exception '% must be more than 0 and at most 1,000,000,000, to two decimal places', p_what;
  end if;
end;
$$;

ALTER FUNCTION "public"."validate_voter_weight"("p_value" numeric, "p_what" "text") OWNER TO "postgres";

COMMENT ON FUNCTION "public"."validate_voter_weight"("p_value" numeric, "p_what" "text") IS 'Refuses a voter''s weight that is not above 0, is over 1,000,000,000, or has more than two decimal places, naming what it was. carried_weights_weight_ck holds the table to the same.';

REVOKE ALL ON FUNCTION "public"."validate_voter_weight"("p_value" numeric, "p_what" "text") FROM PUBLIC;


-- ---------------------------------------------------------------------------
-- 3. Claiming a weight
-- ---------------------------------------------------------------------------

-- The sequential claim, unchanged but for asking about sequential rows only:
-- a question with weighted voters has rows too, and must not hand its
-- ballots a newcomer's N.
CREATE OR REPLACE FUNCTION "public"."claim_carried_weight"("p_poll_id" "uuid", "p_voter" "text") RETURNS numeric
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_voter text := nullif(trim(coalesce(p_voter, '')), '');
  v_given numeric;
begin
  if not exists (select 1 from carried_weights where poll_id = p_poll_id and given is not null) then
    return null;
  end if;

  if v_voter is not null then
    update carried_weights
    set claimed = true
    where poll_id = p_poll_id and lower(voter) = lower(v_voter) and not claimed
    returning given into v_given;

    if found then
      return v_given;
    end if;
  end if;

  return newcomer_given(p_poll_id);
end;
$$;


CREATE OR REPLACE FUNCTION "public"."newcomer_given"("p_poll_id" "uuid") RETURNS numeric
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select trim_scale(round(5 / avg(5 / (5 + given)) - 5, 6))
  from carried_weights
  where poll_id = p_poll_id and given is not null
  having count(*) > 0
$$;


-- A ballot's weight on a question with weighted voters: the listed voter's,
-- claimed once. Anybody not listed is refused rather than counted as a
-- newcomer, and a name already claimed is the name somebody else voted
-- under, which the voter it belongs to will see when they come to vote.
CREATE OR REPLACE FUNCTION "public"."claim_voter_weight"("p_poll_id" "uuid", "p_voter" "text") RETURNS numeric
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_voter text := nullif(trim(coalesce(p_voter, '')), '');
  v_weight numeric;
  v_mode text;
begin
  if not poll_weighs_voters(p_poll_id) then
    return null;
  end if;

  select mode into v_mode from polls where id = p_poll_id;

  if v_voter is not null then
    update carried_weights
    set claimed = true
    where poll_id = p_poll_id and lower(voter) = lower(v_voter) and not claimed and weight is not null
    returning weight into v_weight;

    if found then
      return v_weight;
    end if;

    if exists (
      select 1 from carried_weights
      where poll_id = p_poll_id and lower(voter) = lower(v_voter) and weight is not null
    ) then
      raise exception '"%" has already voted in this poll. If that is not you, tell the poll''s creator.', v_voter;
    end if;
  end if;

  if v_mode = 'invite' then
    raise exception 'This poll gives each voter a weight, and you have none. Ask the poll''s creator to give you one.';
  end if;
  raise exception 'Only the voters this poll lists can vote in it. Choose your name from the list.';
end;
$$;

ALTER FUNCTION "public"."claim_voter_weight"("p_poll_id" "uuid", "p_voter" "text") OWNER TO "postgres";

COMMENT ON FUNCTION "public"."claim_voter_weight"("p_poll_id" "uuid", "p_voter" "text") IS 'On a question with weighted voters, claims the row matching a ballot''s name or address and returns its weight; refuses a voter with no row, and a name already claimed. Null on any other question. Internal.';

REVOKE ALL ON FUNCTION "public"."claim_voter_weight"("p_poll_id" "uuid", "p_voter" "text") FROM PUBLIC;


-- ---------------------------------------------------------------------------
-- 4. Counting at the weights
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "public"."poll_is_weighted"("p_poll_id" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select exists (select 1 from ballot_given(p_poll_id) where given is not null)
      or exists (select 1 from counted_ballots(p_poll_id) b where b.weight is not null)
$$;


-- A sequential ballot's 5 / (5 + N), scaled so the strongest ballot counts as
-- one, times its voter's weight: a sequential ballot has none (one), and a
-- weighted ballot has no N (so the first factor is one). So a weight is
-- counted as the creator wrote it.
CREATE OR REPLACE FUNCTION "public"."poll_ballot_weights"("p_poll_id" "uuid") RETURNS TABLE("ballot_id" "uuid", "weight" numeric)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
  select g.ballot_id, coalesce(b.weight, 1) * (5 + m.low) / (5 + coalesce(g.given, 0))
  from ballot_given(p_poll_id) g
  join ballots b on b.id = g.ballot_id,
       (select coalesce(min(given), 0) as low from ballot_given(p_poll_id)) m
$$;


-- ---------------------------------------------------------------------------
-- 5. The creator's list
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "public"."insert_carried_weights"("p_poll_id" "uuid", "p_carried" "jsonb", "p_question" integer DEFAULT NULL::integer) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_which text := case when p_question is null then '' else format(' on question %s', p_question) end;
  v_poll polls;
  v_item jsonb;
  v_voter text;
  v_given numeric;
  v_weight numeric;
  v_weighs boolean;
  v_missing text;
begin
  if p_carried is null or p_carried = 'null'::jsonb then
    return;
  end if;

  if jsonb_typeof(p_carried) <> 'array' then
    raise exception 'The earlier voters must be a list%', v_which;
  end if;

  if jsonb_array_length(p_carried) = 0 then
    return;
  end if;

  select * into v_poll from polls where id = p_poll_id;

  -- One list is one variant: every row a weight (weighted voters), or every
  -- row the stars for earlier winners (a sequential poll).
  v_weighs := coalesce(jsonb_typeof(p_carried -> 0) = 'object' and (p_carried -> 0) ? 'weight', false);

  if exists (
    select 1 from jsonb_array_elements(p_carried) x
    where jsonb_typeof(x) <> 'object' or (x ? 'weight') <> v_weighs or (v_weighs and x ? 'given')
  ) then
    raise exception 'Give every voter a weight, or every voter the stars they gave earlier winners%', v_which;
  end if;

  if jsonb_array_length(p_carried) > 500 then
    raise exception 'A poll can list 500 voters%', v_which;
  end if;

  if v_weighs then
    if v_poll.kind not in ('option', 'ranking', 'multiple', 'fractional') then
      raise exception 'Only the best option, multiple winners, proportional winners or fractional winners can weigh its voters%', v_which;
    end if;

    -- A question takes one variant at most.
    if v_poll.schedule is not null then
      raise exception 'A poll with weighted voters cannot also be a time poll%', v_which;
    end if;

    -- See the head of this migration: chosen weights can read private
    -- ballots off the totals.
    if not (v_poll.show_voters and v_poll.show_ballots) then
      raise exception 'A poll with weighted voters shows who voted and publishes the ballots';
    end if;
  else
    if v_poll.kind not in ('option', 'ranking', 'multiple') then
      raise exception 'Only a question decided by STAR can be a sequential poll%', v_which;
    end if;

    -- A question takes one variant at most: a calendar, a sequence or a budget.
    if v_poll.schedule is not null then
      raise exception 'A sequential poll cannot also be a time poll%', v_which;
    end if;

    if v_poll.show_voters <> v_poll.show_ballots then
      raise exception 'A sequential poll shows both who voted and the ballots, or neither';
    end if;
  end if;

  for v_item in select * from jsonb_array_elements(p_carried) loop
    v_voter := nullif(trim(coalesce(v_item ->> 'voter', '')), '');

    if v_voter is null then
      raise exception 'Every % needs a name%', case when v_weighs then 'voter' else 'earlier voter' end, v_which;
    end if;

    v_given := null;
    v_weight := null;

    if v_weighs then
      if jsonb_typeof(v_item -> 'weight') is distinct from 'number' then
        raise exception 'A voter''s weight must be a number%', v_which;
      end if;

      v_weight := (v_item ->> 'weight')::numeric;
      perform validate_voter_weight(v_weight, format('The weight of %s%s', v_voter, v_which));
    else
      if jsonb_typeof(v_item -> 'given') is distinct from 'number' then
        raise exception 'Stars given to previous winners must be a number%', v_which;
      end if;

      v_given := (v_item ->> 'given')::numeric;

      if v_given < 0 or v_given > 10000 then
        raise exception 'Stars given to previous winners must be from 0 to 10000%', v_which;
      end if;
    end if;

    if v_poll.mode = 'invite' then
      v_voter := lower(v_voter);
      if not exists (select 1 from invited_voters where poll_id = p_poll_id and email = v_voter) then
        raise exception '% is not on the invite list', v_voter;
      end if;
    elsif length(v_voter) > 60 then
      raise exception 'That name is too long: %', v_voter;
    end if;

    if exists (select 1 from carried_weights where poll_id = p_poll_id and lower(voter) = lower(v_voter)) then
      raise exception '"%" is listed twice%', v_voter, v_which;
    end if;

    insert into carried_weights (poll_id, voter, given, weight)
    values (p_poll_id, v_voter, v_given, v_weight);
  end loop;

  -- Only listed voters vote, so an invitee left off the list could never
  -- vote at all.
  if v_weighs and v_poll.mode = 'invite' then
    select iv.email into v_missing
    from invited_voters iv
    where iv.poll_id = p_poll_id
      and not exists (
        select 1 from carried_weights cw
        where cw.poll_id = p_poll_id and lower(cw.voter) = iv.email
      )
    order by iv.email
    limit 1;

    if v_missing is not null then
      raise exception 'Give % a weight%: only the voters with one can vote', v_missing, v_which;
    end if;
  end if;
end;
$$;


-- The creator's own list of weights, every row whether claimed or not, for
-- Duplicate, Create sequel and the invite list's own weights. It says
-- nothing the creator did not type, and not who has voted.
CREATE OR REPLACE FUNCTION "public"."get_poll_voter_weights"("p_poll_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_poll polls;
begin
  select * into v_poll from polls where id = p_poll_id;

  if not found or v_poll.created_by is distinct from auth.uid() then
    raise exception 'Poll not found';
  end if;

  return (
    select coalesce(jsonb_agg(jsonb_build_object('voter', voter, 'weight', trim_scale(weight))
                              order by lower(voter)), '[]'::jsonb)
    from carried_weights
    where poll_id = p_poll_id and weight is not null
  );
end;
$$;

ALTER FUNCTION "public"."get_poll_voter_weights"("p_poll_id" "uuid") OWNER TO "postgres";

COMMENT ON FUNCTION "public"."get_poll_voter_weights"("p_poll_id" "uuid") IS 'The voters a question with weighted voters lists, each with its weight, for the poll''s creator only. Empty on any other question.';

REVOKE ALL ON FUNCTION "public"."get_poll_voter_weights"("p_poll_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_poll_voter_weights"("p_poll_id" "uuid") TO "authenticated";


-- One address onto the creator's own poll, as before, and on a poll with
-- weighted voters its weight too: only listed voters vote, so an invitee
-- without one could never vote. One weight for every weighted question, as
-- one person has one name across the poll.
DROP FUNCTION "public"."invite_voter"("p_poll_id" "uuid", "p_email" "text", "p_name" "text");

CREATE OR REPLACE FUNCTION "public"."invite_voter"("p_poll_id" "uuid", "p_email" "text", "p_name" "text" DEFAULT NULL::"text", "p_weight" numeric DEFAULT NULL::numeric) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $_$
declare
  v_poll polls;
  v_email text := lower(trim(coalesce(p_email, '')));
  v_question uuid;
  v_name text := nullif(trim(coalesce(p_name, '')), '');
  v_weighs boolean;
begin
  perform lock_poll(p_poll_id);

  select * into v_poll from polls where id = p_poll_id and created_by = auth.uid();

  -- The same 'not found' a poll that exists but isn't yours gets everywhere
  -- else.
  if not found then
    raise exception 'Poll not found';
  end if;

  -- The shape invited_voters_email_ck holds the table to, said in words
  -- before the constraint can say it in its own.
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then
    raise exception 'That does not look like an email address';
  end if;

  -- A poll whose voters were given names gives everybody one, so the roster
  -- never shows a name beside an address; a poll that shows addresses gives
  -- nobody one, since a name would make it the other kind of poll.
  if poll_names_voters(p_poll_id) then
    if v_name is null then
      raise exception 'Give % a name: this poll shows its voters by name', v_email;
    end if;
    perform validate_invitee_name(p_poll_id, v_name, v_email);
  elsif v_name is not null then
    raise exception 'This poll shows its voters by email address, so they are not given names';
  end if;

  select bool_or(poll_weighs_voters(q.id)) into v_weighs from poll_group_members(v_poll) q;

  if v_weighs then
    if p_weight is null then
      raise exception 'Give % a weight: this poll weighs its voters', v_email;
    end if;
    perform validate_voter_weight(p_weight, format('The weight of %s', v_email));
  elsif p_weight is not null then
    raise exception 'This poll does not weigh its voters, so they are not given weights';
  end if;

  -- First question first, which is the one the invitation is sent about; see
  -- trg_send_invite_email. An address already on a question is left as it
  -- is, so inviting somebody again completes a list that was left lopsided
  -- rather than refusing to touch it. Everything else -- an open poll, a
  -- closed one, results that are out, the ceilings -- is
  -- guard_invitee_changes', asked of every row.
  --
  -- Asked first rather than left to `on conflict`: the guard is a BEFORE
  -- trigger, and would count an invitation for a row that was never written.
  for v_question in select q.id from poll_group_members(v_poll) q loop
    if not exists (
      select 1 from invited_voters where poll_id = v_question and email = v_email
    ) then
      insert into invited_voters (poll_id, email, name) values (v_question, v_email, v_name);
    end if;

    -- A row already there keeps its weight: it is the one this invitee was
    -- given, and may already be claimed.
    if poll_weighs_voters(v_question) and not exists (
      select 1 from carried_weights where poll_id = v_question and lower(voter) = v_email
    ) then
      insert into carried_weights (poll_id, voter, weight) values (v_question, v_email, p_weight);
    end if;
  end loop;
end;
$_$;

ALTER FUNCTION "public"."invite_voter"("p_poll_id" "uuid", "p_email" "text", "p_name" "text", "p_weight" numeric) OWNER TO "postgres";

COMMENT ON FUNCTION "public"."invite_voter"("p_poll_id" "uuid", "p_email" "text", "p_name" "text", "p_weight" numeric) IS 'Adds one address to the creator''s own poll, on every question of it, and invites them once. The only way onto an invite list after the poll is made. A poll that shows its voters by name needs a name with the address; any other poll refuses one. A poll with weighted voters needs a weight with it; any other poll refuses one.';

REVOKE ALL ON FUNCTION "public"."invite_voter"("p_poll_id" "uuid", "p_email" "text", "p_name" "text", "p_weight" numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."invite_voter"("p_poll_id" "uuid", "p_email" "text", "p_name" "text", "p_weight" numeric) TO "authenticated";


-- ---------------------------------------------------------------------------
-- 6. The functions restated with the weights in them
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION "public"."submit_ballot"("p_poll_id" "uuid", "p_scores" "jsonb") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_ballot_id uuid;
  v_item jsonb;
  v_candidate_id uuid;
  v_score int;
  v_candidate_count int;
  v_given numeric;
  v_weight numeric;
begin
  perform lock_poll(p_poll_id);

  if auth.uid() is null then
    raise exception 'Not authenticated';
  end if;

  if exists (select 1 from polls where id = p_poll_id and closed_at is not null) then
    raise exception 'This poll has been closed and is no longer accepting votes';
  end if;

  if exists (
    select 1 from polls
    where id = p_poll_id and solicit_options and options_finalized_at is null
  ) then
    raise exception 'This poll is still collecting options, so voting has not started';
  end if;

  if not exists (
    select 1 from invited_voters
    where poll_id = p_poll_id and email = lower(auth.jwt() ->> 'email')
  ) then
    raise exception 'You are not invited to this poll';
  end if;

  if exists (
    select 1 from ballots where poll_id = p_poll_id and voter_id = auth.uid()
  ) then
    raise exception 'You have already voted in this poll';
  end if;

  select count(*) into v_candidate_count from candidates where poll_id = p_poll_id;

  if jsonb_array_length(p_scores) is distinct from v_candidate_count then
    raise exception 'Must submit a score for every option';
  end if;

  -- An invitee is known by their address, so a sequential question finds
  -- their earlier weight without asking, and a question with weighted
  -- voters the weight they were given.
  v_given := claim_carried_weight(p_poll_id, lower(auth.jwt() ->> 'email'));
  v_weight := claim_voter_weight(p_poll_id, lower(auth.jwt() ->> 'email'));

  insert into ballots (poll_id, voter_id, given, weight)
  values (p_poll_id, auth.uid(), v_given, v_weight)
  returning id into v_ballot_id;

  for v_item in select * from jsonb_array_elements(p_scores)
  loop
    v_candidate_id := (v_item ->> 'candidate_id')::uuid;
    v_score := (v_item ->> 'score')::int;

    if v_score < 0 or v_score > 5 then
      raise exception 'Score must be between 0 and 5';
    end if;

    if not exists (select 1 from candidates where id = v_candidate_id and poll_id = p_poll_id) then
      raise exception 'Invalid option for this poll';
    end if;

    insert into scores (ballot_id, candidate_id, score) values (v_ballot_id, v_candidate_id, v_score);
  end loop;

  -- Here rather than in a trigger on the insert above, because the scores this
  -- ballot is made of were written after it.
  perform settle_winner(p_poll_id);
end;
$$;


CREATE OR REPLACE FUNCTION "public"."open_poll_submit"("p_poll_id" "uuid", "p_scores" "jsonb", "p_voter_key" "text", "p_voter_name" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_poll polls;
  v_name text;
  v_key text;
  v_ballot_id uuid;
  v_option_count int;
  v_cast int;
  v_item jsonb;
  v_candidate_id uuid;
  v_score int;
  v_given numeric;
  v_weight numeric;
begin
  perform lock_poll(p_poll_id);

  select * into v_poll from polls
  where id = p_poll_id and mode = 'open';

  if not found then
    raise exception 'Poll not found';
  end if;

  if v_poll.closed_at is not null then
    raise exception 'This poll has been closed and is no longer accepting votes';
  end if;

  if v_poll.solicit_options and v_poll.options_finalized_at is null then
    raise exception 'This poll is still collecting options, so voting has not started';
  end if;

  if p_voter_key is null or trim(p_voter_key) = '' then
    raise exception 'Missing voter key';
  end if;

  if v_poll.show_voters then
    v_name := nullif(trim(coalesce(p_voter_name, '')), '');
    if v_name is null then
      raise exception 'Enter your name so the group can see who has voted';
    end if;
    if length(v_name) > 60 then
      raise exception 'That name is too long';
    end if;
  else
    -- A poll that hides respondents must not store one, whatever the client
    -- sends.
    v_name := null;
  end if;

  -- This reader's ballot, however they are known: by their account on
  -- another device, or by this browser's key. See open_ballot_of.
  if open_ballot_of(v_poll.id, p_voter_key) is not null then
    raise exception 'You have already voted in this poll';
  end if;

  -- After "you have already voted", so somebody who has is told that rather
  -- than this. Changing a vote is another door and is never refused here.
  select count(*) into v_cast from ballots where poll_id = v_poll.id;
  select count(*) into v_option_count from candidates where poll_id = v_poll.id;

  if v_cast >= 2000 or v_cast >= 250000 / greatest(v_option_count, 1) then
    raise exception 'This poll has as many votes as it can count';
  end if;

  -- The key goes on the ballot unless another account's ballot already holds
  -- it -- a shared browser, the next person signed in. Their ballot is found
  -- by their account, so it needs no key, and a key cannot be on two ballots.
  v_key := p_voter_key;
  if exists (select 1 from ballots where poll_id = v_poll.id and voter_key = p_voter_key) then
    v_key := null;
  end if;

  if jsonb_array_length(p_scores) is distinct from v_option_count then
    raise exception 'Must submit a score for every option';
  end if;

  -- A sequential question matches the name the reader gave, even on a poll
  -- that hides names: there the name finds the weight and is then thrown
  -- away, as every name on such a poll is.
  v_given := claim_carried_weight(v_poll.id, p_voter_name);
  -- A question with weighted voters shows who voted, so v_name is the name.
  v_weight := claim_voter_weight(v_poll.id, v_name);

  begin
    insert into ballots (poll_id, voter_id, account_id, voter_name, voter_key, given, weight)
    values (v_poll.id, null, auth.uid(), v_name, v_key, v_given, v_weight)
    returning id into v_ballot_id;
  exception when unique_violation then
    -- Either the name is taken, or this reader raced themselves (a
    -- double-click, or two devices at once) past the check above.
    if v_name is null or open_ballot_of(v_poll.id, p_voter_key) is not null then
      raise exception 'You have already voted in this poll';
    end if;
    raise exception '"%" has already voted in this poll. Add a last initial if that is not you.', v_name;
  end;

  for v_item in select * from jsonb_array_elements(p_scores)
  loop
    v_candidate_id := (v_item ->> 'candidate_id')::uuid;
    v_score := (v_item ->> 'score')::int;

    if v_score < 0 or v_score > 5 then
      raise exception 'Score must be between 0 and 5';
    end if;

    if not exists (select 1 from candidates where id = v_candidate_id and poll_id = v_poll.id) then
      raise exception 'Invalid option for this poll';
    end if;

    insert into scores (ballot_id, candidate_id, score) values (v_ballot_id, v_candidate_id, v_score);
  end loop;

  -- As in submit_ballot, and for the same reason. An open poll reveals only
  -- on close, so this settles nothing today -- but the gate is read from one
  -- function and this keeps the two ballot paths saying the same thing.
  perform settle_winner(v_poll.id);
end;
$$;


CREATE OR REPLACE FUNCTION "public"."open_poll_revise"("p_poll_id" "uuid", "p_scores" "jsonb", "p_voter_key" "text", "p_voter_name" "text" DEFAULT NULL::"text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_poll polls;
  v_ballot_id uuid;
  v_name text;
  v_old_name text;
begin
  perform lock_poll(p_poll_id);

  select * into v_poll from polls
  where id = p_poll_id and mode = 'open';

  if not found then
    raise exception 'Poll not found';
  end if;

  if p_voter_key is null or trim(p_voter_key) = '' then
    raise exception 'Missing voter key';
  end if;

  if v_poll.closed_at is not null then
    raise exception 'This poll has been closed and is no longer accepting votes';
  end if;

  -- An open poll reveals on close and only on close, so the line above has
  -- already caught every poll this could catch. It is here because the rule
  -- being kept is "not while the results are out", and a rule worth stating
  -- is worth stating on both paths rather than left implied by another one.
  if poll_results_revealed(v_poll) then
    raise exception 'The results are out, so votes can no longer be changed';
  end if;

  -- Found the way the view found it, so the ballot a reader was handed back
  -- is the ballot their change lands on -- on whichever device they cast it.
  v_ballot_id := open_ballot_of(v_poll.id, p_voter_key);

  if v_ballot_id is null then
    raise exception 'You have not voted in this poll yet';
  end if;

  select voter_name into v_old_name from ballots where id = v_ballot_id;

  -- Null keeps the name; a poll that hides respondents never takes one.
  if v_poll.show_voters and p_voter_name is not null then
    v_name := nullif(trim(p_voter_name), '');
    if v_name is null then
      raise exception 'Enter your name so the group can see who has voted';
    end if;
    if length(v_name) > 60 then
      raise exception 'That name is too long';
    end if;
  else
    v_name := v_old_name;
  end if;

  perform replace_scores(v_ballot_id, v_poll.id, p_scores);

  begin
    update ballots set revised_at = now(), voter_name = v_name where id = v_ballot_id;
  exception when unique_violation then
    raise exception '"%" has already voted in this poll. Add a last initial if that is not you.', v_name;
  end;

  -- On a sequential question the ballot's N follows its name: the row the old
  -- name claimed goes back to the list, and the new name claims its own or
  -- makes the ballot a newcomer. After the update above, so a name another
  -- ballot holds has been refused before any row moves. A change of case
  -- alone names the same row and moves nothing.
  if lower(v_name) is distinct from lower(v_old_name)
     and exists (select 1 from carried_weights where poll_id = v_poll.id and given is not null) then
    update carried_weights set claimed = false
    where poll_id = v_poll.id and lower(voter) = lower(v_old_name) and claimed;

    update ballots set given = claim_carried_weight(v_poll.id, v_name)
    where id = v_ballot_id;
  end if;

  -- On a question with weighted voters the weight follows the name the same
  -- way, except that a name off the list, or one another ballot has claimed,
  -- is refused (claim_voter_weight), which takes the whole revision with it.
  if lower(v_name) is distinct from lower(v_old_name) and poll_weighs_voters(v_poll.id) then
    update carried_weights set claimed = false
    where poll_id = v_poll.id and lower(voter) = lower(v_old_name) and claimed;

    update ballots set weight = claim_voter_weight(v_poll.id, v_name)
    where id = v_ballot_id;
  end if;

  -- There is no trigger on an UPDATE of ballots (a changed vote says nothing;
  -- see AGENTS.md), so a roster that moved is announced here.
  if v_name is distinct from v_old_name then
    perform broadcast_poll_change(v_poll.id);
  end if;
end;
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
  join ballots b on b.id = g.id;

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
  v_m int;
  v_counts float8[];
  v_scores float8[];
  v_total float8;
  v_live boolean[];
  v_active boolean[];
  v_p float8[];
  v_try float8[];
  v_u float8[];
  v_g float8[];
  v_idx int[];
  v_n int;
  v_h float8[];      -- the augmented system [H | g | 1]: n rows of n + 2
  v_w int;
  v_x float8[];
  v_y float8[];
  v_d float8[];
  v_lambda float8;
  v_decrement float8;
  v_trace float8;
  v_alpha float8;
  v_alpha_max float8;
  v_hit int;
  v_f0 float8;
  v_best int;
  v_best_g float8;
  v_sum float8;
  v_tmp float8;
  v_pivot int;
  v_step int := 0;
  i int;
  j int;
  a int;
  b int;
  c int;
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
    left join ballots bw on bw.id = s.ballot_id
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
             coalesce(bl.weight, 1) as weight,
             array_agg(coalesce(s.score, 0)::float8 order by o.ord) as pattern
      from counted_ballots(p_poll_id) bl
      cross join unnest(v_pool) with ordinality o(cid, ord)
      left join scores s on s.ballot_id = bl.id and s.candidate_id = o.cid
      where bl.poll_id = p_poll_id
      group by bl.id, bl.weight
    ) per_ballot
    where pattern <> array_fill(0::float8, array[v_k])
    group by pattern
  ) patterns;

  -- array_agg of arrays makes a two-dimensional array; flatten it, so that
  -- pattern i's score for option j is v_scores[(i - 1) * k + j].
  select coalesce(array_agg(x), '{}') into v_scores from unnest(v_scores) x;
  v_m := coalesce(array_length(v_counts, 1), 0);

  -- Nobody starred any of them: there is nothing to share.
  if v_m = 0 then
    return (
      select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name, 'share', 0)
                       order by o.name, o.id)
      from candidates o where o.id = any(v_pool));
  end if;

  select sum(x) into v_total from unnest(v_counts) x;

  -- Start every option somebody starred at an equal share. An option nobody
  -- starred adds nothing to anybody, so stays at 0 throughout.
  v_live := array_fill(false, array[v_k]);
  for j in 1..v_k loop
    for i in 1..v_m loop
      if v_scores[(i - 1) * v_k + j] > 0 then
        v_live[j] := true;
        exit;
      end if;
    end loop;
  end loop;
  v_active := v_live;
  v_n := (select count(*) from unnest(v_live) x where x);
  v_p := array_fill(0::float8, array[v_k]);
  for j in 1..v_k loop
    if v_live[j] then
      v_p[j] := 1.0 / v_n;
    end if;
  end loop;

  loop
    v_step := v_step + 1;
    exit when v_step > 100;

    -- Every pattern's average stars, and the gradient of the log welfare.
    v_u := array_fill(0::float8, array[v_m]);
    for i in 1..v_m loop
      v_sum := 0;
      for j in 1..v_k loop
        v_sum := v_sum + v_p[j] * v_scores[(i - 1) * v_k + j];
      end loop;
      v_u[i] := v_sum;
    end loop;

    v_g := array_fill(0::float8, array[v_k]);
    for j in 1..v_k loop
      if v_live[j] then
        v_sum := 0;
        for i in 1..v_m loop
          v_sum := v_sum + v_counts[i] * v_scores[(i - 1) * v_k + j] / v_u[i];
        end loop;
        v_g[j] := v_sum;
      end if;
    end loop;

    v_idx := '{}';
    for j in 1..v_k loop
      if v_active[j] then
        v_idx := v_idx || j;
      end if;
    end loop;
    v_n := coalesce(array_length(v_idx, 1), 0);
    v_w := v_n + 2;

    -- [H | g | 1], H being minus the Hessian on the active set, with a
    -- whisker added to its diagonal so that options scored alike (which make
    -- it singular) still solve.
    v_h := array_fill(0::float8, array[v_n * v_w]);
    v_trace := 0;
    for a in 1..v_n loop
      for b in a..v_n loop
        v_sum := 0;
        for i in 1..v_m loop
          v_sum := v_sum + v_counts[i]
                   * v_scores[(i - 1) * v_k + v_idx[a]] * v_scores[(i - 1) * v_k + v_idx[b]]
                   / (v_u[i] * v_u[i]);
        end loop;
        v_h[(a - 1) * v_w + b] := v_sum;
        v_h[(b - 1) * v_w + a] := v_sum;
      end loop;
      v_trace := v_trace + v_h[(a - 1) * v_w + a];
      v_h[(a - 1) * v_w + v_n + 1] := v_g[v_idx[a]];
      v_h[(a - 1) * v_w + v_n + 2] := 1;
    end loop;
    for a in 1..v_n loop
      v_h[(a - 1) * v_w + a] := v_h[(a - 1) * v_w + a] + 1e-10 * v_trace / v_n;
    end loop;

    -- Gaussian elimination with partial pivoting, both right-hand sides at
    -- once.
    for c in 1..v_n loop
      v_pivot := c;
      for a in c + 1..v_n loop
        if abs(v_h[(a - 1) * v_w + c]) > abs(v_h[(v_pivot - 1) * v_w + c]) then
          v_pivot := a;
        end if;
      end loop;
      if v_pivot <> c then
        for b in 1..v_w loop
          v_tmp := v_h[(c - 1) * v_w + b];
          v_h[(c - 1) * v_w + b] := v_h[(v_pivot - 1) * v_w + b];
          v_h[(v_pivot - 1) * v_w + b] := v_tmp;
        end loop;
      end if;
      for a in c + 1..v_n loop
        v_tmp := v_h[(a - 1) * v_w + c] / v_h[(c - 1) * v_w + c];
        for b in c..v_w loop
          v_h[(a - 1) * v_w + b] := v_h[(a - 1) * v_w + b] - v_tmp * v_h[(c - 1) * v_w + b];
        end loop;
      end loop;
    end loop;

    v_x := array_fill(0::float8, array[v_n]);
    v_y := array_fill(0::float8, array[v_n]);
    for a in reverse v_n..1 loop
      v_sum := v_h[(a - 1) * v_w + v_n + 1];
      v_tmp := v_h[(a - 1) * v_w + v_n + 2];
      for b in a + 1..v_n loop
        v_sum := v_sum - v_h[(a - 1) * v_w + b] * v_x[b];
        v_tmp := v_tmp - v_h[(a - 1) * v_w + b] * v_y[b];
      end loop;
      v_x[a] := v_sum / v_h[(a - 1) * v_w + a];
      v_y[a] := v_tmp / v_h[(a - 1) * v_w + a];
    end loop;

    -- The Newton step kept to a sum of 1: d = H^-1 (g - lambda), lambda
    -- chosen so that d sums to 0.
    v_sum := 0;
    v_tmp := 0;
    for a in 1..v_n loop
      v_sum := v_sum + v_x[a];
      v_tmp := v_tmp + v_y[a];
    end loop;
    v_lambda := v_sum / v_tmp;

    v_d := array_fill(0::float8, array[v_k]);
    v_decrement := 0;
    for a in 1..v_n loop
      v_d[v_idx[a]] := v_x[a] - v_lambda * v_y[a];
      v_decrement := v_decrement + v_g[v_idx[a]] * v_d[v_idx[a]];
    end loop;

    if v_decrement < 1e-12 * v_total then
      -- Nothing left to gain inside the set. At the optimum every share
      -- above 0 has gradient v_total and every other at most that; an option
      -- beating it comes back in.
      v_best := null;
      v_best_g := v_total * (1 + 1e-9);
      for j in 1..v_k loop
        if v_live[j] and not v_active[j] and v_g[j] > v_best_g then
          v_best := j;
          v_best_g := v_g[j];
        end if;
      end loop;
      exit when v_best is null;
      v_active[v_best] := true;
      continue;
    end if;

    -- As far as the step goes before a share reaches 0.
    v_alpha_max := 1;
    v_hit := null;
    for a in 1..v_n loop
      j := v_idx[a];
      if v_d[j] < 0 and -v_p[j] / v_d[j] < v_alpha_max then
        v_alpha_max := -v_p[j] / v_d[j];
        v_hit := j;
      end if;
    end loop;

    -- Halved until the welfare rises enough (Armijo's rule).
    v_f0 := nash_log_welfare(v_p, v_scores, v_counts);
    v_alpha := v_alpha_max;
    loop
      v_try := v_p;
      for a in 1..v_n loop
        j := v_idx[a];
        v_try[j] := greatest(0, v_p[j] + v_alpha * v_d[j]);
      end loop;
      exit when nash_log_welfare(v_try, v_scores, v_counts) >= v_f0 + 1e-4 * v_alpha * v_decrement
             or v_alpha < 1e-12;
      v_alpha := v_alpha / 2;
    end loop;

    exit when v_alpha < 1e-12;

    v_p := v_try;
    if v_alpha = v_alpha_max and v_hit is not null then
      v_p[v_hit] := 0;
      v_active[v_hit] := false;
    end if;

    v_sum := 0;
    for j in 1..v_k loop
      v_sum := v_sum + v_p[j];
    end loop;
    for j in 1..v_k loop
      v_p[j] := v_p[j] / v_sum;
    end loop;
  end loop;

  -- Shares too small to matter are 0, and the rest are scaled back up to sum
  -- to 1.
  v_sum := 0;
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


CREATE OR REPLACE FUNCTION "public"."poll_tally"("p_poll_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_invited int;
  v_voted int;
  v_closed boolean;
  v_mode text;
  v_edited boolean;
  v_late boolean;
  v_kind text;
  v_kind_value numeric;
  v_kind_result jsonb;
  v_options jsonb;
  v_option_count int;
  v_pool uuid[];
  v_head jsonb;
  v_head_finalists uuid[];
  v_weighted boolean;
  v_strength numeric;
  v_voters_shown boolean;
  v_calendar boolean;
  v_ballots_shown boolean;
begin
  select count(*) into v_invited from invited_voters where poll_id = p_poll_id;
  select count(*) into v_voted from counted_ballots(p_poll_id) where poll_id = p_poll_id;

  select closed_at is not null, mode, options_edited_after_votes, votes_after_reveal,
         kind, kind_value, show_voters, schedule is not null, show_ballots
  into v_closed, v_mode, v_edited, v_late, v_kind, v_kind_value, v_voters_shown, v_calendar,
       v_ballots_shown
  from polls where id = p_poll_id;

  if v_voted = 0 then
    raise exception 'No votes were cast in this poll';
  end if;

  v_weighted := poll_is_weighted(p_poll_id);

  -- What an average is taken over: the ballots, or their total weight.
  select sum(weight) into v_strength from poll_ballot_weights(p_poll_id);

  -- Names and totals for the whole poll, for the score-round list. The round
  -- recomputes its own pool-scoped copy; these two never disagree, since a
  -- total is a per-option sum that no elimination can change.
  drop table if exists _tally;
  create temp table _tally on commit drop as
  select
    c.id as cid,
    c.name,
    c.description,
    case when v_weighted
         then trim_scale(round(coalesce(sum(s.score * w.weight), 0), 6))
         else coalesce(sum(s.score), 0) end as total
  from candidates c
  left join counted_scores(p_poll_id) s on s.candidate_id = c.id
  left join poll_ballot_weights(p_poll_id) w on w.ballot_id = s.ballot_id
  where c.poll_id = p_poll_id
  group by c.id, c.name, c.description;

  select coalesce(array_agg(cid), '{}'::uuid[]), count(*)::int
  into v_pool, v_option_count
  from _tally;

  -- The head round is the whole of STAR: the score round, its tie-breaks and
  -- the runoff. Everything below first place is poll_ranking's, and is not
  -- computed here unless the question asked for it.
  v_head := poll_round(p_poll_id, v_pool);

  select coalesce(array_agg(x::uuid), '{}'::uuid[]) into v_head_finalists
  from jsonb_array_elements_text(v_head->'finalists') x;

  -- Order the score list so a tie-break winner sits above the option it
  -- beat, rather than falling alphabetically below it. That ordering is also
  -- what makes the cut safe: the two finalists are always the first two rows,
  -- so every option the page names is in the list.
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', cid,
    'name', name,
    -- Null on nearly every option ever created; the results page shows
    -- nothing at all for those rather than an empty affordance.
    'description', description,
    'total_score', total,
    'average_score', round(total::numeric / v_strength, 2)
  ) order by rn), '[]'::jsonb)
  into v_options
  from (
    select *, row_number() over (
      order by total desc, (case when cid = any(v_head_finalists) then 0 else 1 end), name) as rn
    from _tally
  ) t
  where rn <= poll_results_rows();

  -- Last, since the functions below build temp tables of their own. A
  -- group's own tally (poll_group_count) carries none: it is one group's
  -- STAR, read to draw that group's results, and the question's result is
  -- about everybody.
  v_kind_result := case
    when counting_a_group() then null
    when v_kind = 'ranking' and v_option_count >= 3 then poll_ranking(p_poll_id)
    when v_kind = 'multiple' and v_option_count >= 3 then poll_multiple_winners(p_poll_id, '{}')
    when v_kind = 'fractional' and v_option_count >= 2 then poll_fractional_winners(p_poll_id, '{}')
    when v_kind = 'consensus' and v_option_count >= 2 then poll_consensus(p_poll_id, '{}')
    when v_kind = 'budget' and v_option_count >= 2 then poll_budget(p_poll_id, '{}', null, null, true)
    when v_kind = 'ranking_budget' and v_option_count >= 2 then poll_budget(p_poll_id, '{}', null, null, false)
    when v_kind = 'fractional_budget' and v_option_count >= 2 then poll_fractional_budget(p_poll_id, '{}', null, null)
    else null
  end;

  -- Refused only for size (or a poll somebody made sequential by hand); the
  -- page then opens on STAR's winner, and *More results* says why.
  -- Refused only for size, as the assignment is.
  if v_kind = 'consensus_winners' and v_option_count >= 3 then
    begin
      v_kind_result := poll_consensus_winners(p_poll_id, '{}', null);
    exception when raise_exception then
      v_kind_result := null;
    end;
  end if;

  -- Group formation names voters, so it is never made without them shown,
  -- and refused only for size.
  if v_kind in ('groups', 'mixed_groups') and v_voters_shown and not counting_a_group() then
    begin
      v_kind_result := poll_groups(p_poll_id, v_kind_value::int, v_kind = 'groups');
    exception when raise_exception then
      v_kind_result := null;
    end;
  end if;

  if v_kind = 'assignment' and v_option_count >= 2 and v_voters_shown and not counting_a_group() then
    begin
      v_kind_result := poll_assignment(p_poll_id, '{}', null);
    exception when raise_exception then
      v_kind_result := null;
    end;
  end if;

  return jsonb_build_object(
    'options', v_options,
    -- The size of the field the list above was cut from.
    'option_count', v_option_count,
    'finalists', case when jsonb_array_length(v_head->'finalists') = 2
                      then v_head->'finalists'
                      else '[]'::jsonb end,
    'tie', jsonb_array_length(v_head->'tiebreaks') > 0,
    'tiebreaks', v_head->'tiebreaks',
    'runoff', v_head->'runoff',
    'winner_id', v_head->'winner_id',
    'voter_count', v_voted,
    'invited_count', v_invited,
    'mode', v_mode,
    'closed_early', v_closed and v_voted < v_invited,
    -- The two caveats, travelling with the tally they are about. Everyone who
    -- can read the result reads them, through whichever door they came in by:
    -- get_poll_results and open_poll_results are two gates over this one
    -- function.
    'options_edited_after_votes', coalesce(v_edited, false),
    'votes_after_reveal', coalesce(v_late, false),
    'kind', v_kind,
    -- Whether the options are a calendar's windows, which the results name
    -- as times and which a budget is never offered on.
    'calendar', v_calendar,
    'kind_value', v_kind_value,
    'kind_result', v_kind_result,
    'weighted', v_weighted,
    -- Whether the weights are the ones the creator gave the voters rather
    -- than a sequence's, which *More results* needs: a split counts the
    -- one and not the other.
    'voter_weights', poll_weighs_voters(p_poll_id),
    'voters_shown', v_voters_shown,
    -- Whether the ballots are published, so a sheet names every ballot and
    -- *More results* may offer to weigh them (poll_sequential).
    'ballots_shown', v_ballots_shown
  );
end;
$$;


CREATE OR REPLACE FUNCTION "public"."poll_sequential"("p_poll_id" "uuid", "p_kind" "text", "p_given" numeric[]) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_poll polls;
  v_ballots uuid[];
  v_map jsonb;
  v_result jsonb;
begin
  select * into v_poll from polls where id = p_poll_id;

  if not (v_poll.show_voters and v_poll.show_ballots) then
    raise exception 'Only a poll that publishes its ballots with names on them can be counted as a sequential poll';
  end if;

  if v_poll.schedule is not null then
    raise exception 'A time poll cannot be counted as a sequential poll';
  end if;

  -- One variant per question, and its ballots already carry weights the
  -- sequence would multiply into.
  if poll_weighs_voters(p_poll_id) then
    raise exception 'A poll with weighted voters cannot be counted as a sequential poll';
  end if;

  if p_kind is null or p_kind not in ('option', 'ranking', 'multiple') then
    raise exception 'Only the best option, multiple winners or proportional winners can be counted as a sequential poll';
  end if;

  -- The sheet's order, which is how the reader gave the N.
  select coalesce(array_agg(b.id order by lower(ballot_voter_label(b)), b.id), '{}'::uuid[])
  into v_ballots
  from ballots b
  where b.poll_id = p_poll_id;

  if cardinality(v_ballots) = 0 then
    raise exception 'No votes were cast in this poll';
  end if;

  if coalesce(cardinality(p_given), 0) <> cardinality(v_ballots) then
    raise exception 'Give every ballot the stars its voter gave earlier winners';
  end if;

  if exists (select 1 from unnest(p_given) g where g is null or g < 0 or g > 10000) then
    raise exception 'Stars given to previous winners must be from 0 to 10000';
  end if;

  select jsonb_object_agg(u.b::text, u.g) into v_map
  from unnest(v_ballots, p_given) u(b, g);

  perform set_config('app.sequential_given',
                     jsonb_build_object('poll', p_poll_id, 'given', v_map)::text, true);

  v_result := case when p_kind = 'multiple'
                   then poll_multiple_winners(p_poll_id, '{}')
                   else poll_ranking(p_poll_id) end;

  perform set_config('app.sequential_given', '', true);

  return v_result;
end;
$$;


CREATE OR REPLACE FUNCTION "public"."ballot_sheet"("p_poll_id" "uuid", "p_named" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_options jsonb;
  v_ballots jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name)
                            order by c.sort_order, c.name), '[]'::jsonb)
  into v_options
  from candidates c
  where c.poll_id = p_poll_id;

  select coalesce(jsonb_agg(x.ballot order by x.sort_key, x.id), '[]'::jsonb)
  into v_ballots
  from (
    select
      jsonb_build_object(
        -- No ballot id in the payload: on an unnamed sheet it would be the
        -- one field that could be correlated with anything else, and the
        -- client only ever needs a row's position.
        'voter', case when p_named then ballot_voter_label(b) end,
        'scores', coalesce(
          (select jsonb_object_agg(s.candidate_id::text, s.score)
           from scores s where s.ballot_id = b.id),
          '{}'::jsonb)
      ) || case when p_named and g.given is not null
                then jsonb_build_object('given', trim_scale(g.given))
                else '{}'::jsonb end
        -- A weighted voter's weight as the creator gave it. A question with
        -- weighted voters always names its ballots, so this is never on an
        -- unnamed sheet.
        || case when p_named and b.weight is not null
                then jsonb_build_object('weight', trim_scale(b.weight))
                else '{}'::jsonb end as ballot,
      case
        when p_named then lower(ballot_voter_label(b))
        else md5(b.id::text)
      end as sort_key,
      b.id
    from ballots b
    -- The N each ballot is counted at, which a sequential count may have set.
    join ballot_given(p_poll_id) g on g.ballot_id = b.id
    where b.poll_id = p_poll_id
  ) x;

  return jsonb_build_object(
    'voters_named', p_named,
    'options', v_options,
    'ballots', v_ballots
  );
end;
$$;


CREATE OR REPLACE FUNCTION "public"."uninvite_voter"("p_poll_id" "uuid", "p_email" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'public'
    AS $$
declare
  v_poll polls;
  v_email text := lower(trim(coalesce(p_email, '')));
begin
  perform lock_poll(p_poll_id);

  select * into v_poll from polls where id = p_poll_id and created_by = auth.uid();

  if not found then
    raise exception 'Poll not found';
  end if;

  -- One statement, so the triggers that reconcile the poll afterwards -- the
  -- winner, the results notice -- see the list as it ends up rather than
  -- part-way. guard_invitee_changes refuses the lot if they have voted in
  -- any question: a ballot that is counted cannot be honestly un-counted,
  -- and somebody left on the questions they answered and off the rest is the
  -- lopsided list this function exists to prevent.
  delete from invited_voters
  where poll_id in (select q.id from poll_group_members(v_poll) q)
    and email = v_email;

  -- Their weight goes with them, so inviting them again asks for one afresh.
  -- They had not voted (the guard above), so the row was unclaimed.
  delete from carried_weights
  where poll_id in (select q.id from poll_group_members(v_poll) q)
    and lower(voter) = v_email
    and weight is not null;
end;
$$;


COMMENT ON FUNCTION "public"."poll_ballot_weights"("p_poll_id" "uuid") IS 'What each ballot of a question counts at: on a sequential question 5 / (5 + N), scaled so the strongest counts as one; on a question with weighted voters the weight its voter was given, as given; one on any other. Every weighted count reads it. Internal.';
