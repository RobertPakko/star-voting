# AGENTS.md

Working notes for this repo: how to set it up, how the pieces fit, and the
reasoning behind behaviour that would otherwise look arbitrary. The
[README](README.md) is deliberately kept to "what is this and why would I use
it" — everything technical belongs here.

**This file describes the app as it is, not how it got here.** Write down the
current rule and, where the obvious alternative is wrong, one or two sentences
on why — enough that nobody reintroduces it. Leave out "it used to be…",
removed features, and the story of a change; that is what commit messages and
`git log` are for. When something changes, rewrite the paragraph rather than
appending to it. Reasoning that belongs to one component goes in a comment in
that component, not here.

## Stack and layout

React 19 + Vite, [Mantine](https://mantine.dev) for UI,
[Phosphor](https://phosphoricons.com) for icons,
[Supabase](https://supabase.com) for Postgres and auth, `react-router-dom` with
hash-based routing, deployed to GitHub Pages by
[`.github/workflows/deploy.yml`](.github/workflows/deploy.yml).

```
src/pages/       route components (Home, SignIn, PollList, CreatePoll, PollPage — which picks PollDetail or PublicPoll — Learn, Settings, InstallGuide, Intro, Donate, Contact)
src/components/  poll UI pieces: the ballots (BallotFrame, BallotCard, TimeBallotCard), the calendar
                 the painting screens share (PaintCalendar, ScheduleFields, PaintTimes, HoursFields),
                 results and ballots (Results, Ballots, YourBallot, ScheduleBallots, MoreResults — FullRanking, MultipleWinners, FractionalWinners, Consensus, ConsensusWinners, OptionAssignment, GroupFormation, BudgetVariant, WeighingVariants — ChosenResult, ChoiceCount, AllScores, CoinFlip),
                 the collecting stage (CollectOptions, TimeList), the voters a sequential or
                 weighted question lists on the create form (CarriedVoters), the poll heading and its tags,
                 notifications (NotificationSwitches, PushSwitch, Banners), motion helpers (Reveal,
                 SmoothHeight, PollCards), the ways back (BackToHome, BackToList), the home page's
                 ballot loop and poll count (StarLoop, PollCount), ErrorBoundary, Announcer, and the intro film under intro/
src/lib/         the supabase client and auth context, the one read that opens a poll (pollPage.ts),
                 poll id spelling (pollId.ts), live updates (useLiveStream.ts, readLedger.ts),
                 time-poll arithmetic (schedule.ts, timezones.ts), drafts, limits, push, motion,
                 the sample poll, and shared types — each file says what it is for at its top
public/          served as-is: icons, the web app manifest and its screenshots, the intro's
                 footage (intro/), the service worker
supabase/migrations/  the schema, as ordered SQL files
supabase/after-squash.sql  the statements a schema dump cannot carry
supabase/functions/   Edge Functions: send-push, the half of a push notification Postgres cannot do
scripts/         squash.sh (squashes the migrations); sample-poll.sh (records the sample poll);
                 icons.mjs (draws the favicon, logo.png and the app icons);
                 og-image.mjs (draws the link-preview image from og-image.html);
                 intro/ (records the intro's app footage on the live site; record.mjs says how)
test/            tally tests run against a throwaway Postgres; build-db.sh builds it
e2e/             the browser suite; screenshots.capture.ts (the manifest's screenshots)
```

Scripts: `npm run dev`, `npm run build` (`tsc -b && vite build`),
`npm run lint` (oxlint), `npm run fmt` (oxfmt; `npm run fmt:check` reports
without writing), `npm run preview`, `npm test`, `npm run test:unit` and
`npm run test:e2e` (see [Tests](#tests)), `npm run screenshots` (see
[What the manifest says](#what-the-manifest-says)).

The formatter is configured in `.oxfmtrc.json` — no semicolons, single quotes,
a hundred columns — and skips Markdown, since this file and the README are
wrapped by hand.

**Line endings.** Everything is stored and checked out with LF, which
[`.gitattributes`](.gitattributes) states as `* text=auto eol=lf`. oxfmt
writes and *checks* for LF, so without that line a Windows clone under the
default `core.autocrlf=true` fails `npm run fmt:check` on every file, and
`npm run fmt` rewrites all of them into a diff `git diff` shows as empty.
`fmt:check` is a step in the `app` job of
[`test.yml`](.github/workflows/test.yml).

**One poll, two pages, one set of components.** A poll is read as an account
on `PollDetail` and through its link on `PublicPoll`, and an open poll is read
both ways by its own creator — so nearly everything a poll says about itself
has two callers reading two different pieces of state (`poll_status` and
`open_poll_view`). Anything both draw lives in `src/components/` and takes what
differs as a prop:

- `BallotCard` is the ballot. The two pages keep a small component each
  (`VoteForm`, `OpenBallot`) holding only where the scores go, because those
  are genuinely two paths with different grants (`submit_ballot` and
  `open_poll_submit`, over one `check_scores()`).
- `PollNotices` holds the sentences about where a poll has got to; it takes
  which kind of poll it is as a prop, so the wording is written once.
- `NameRoster` is how the app answers *who*: who has voted, who has confirmed
  the options, and the invite list `Respondents` manages.

The rule: a poll must not describe itself differently depending on which door
the reader came in by. Copies drift, and the drift lands where nobody looks.

**Icons** come from `@phosphor-icons/react`, imported by name from the package
root (it is tree-shaken). Use the `Icon`-suffixed exports (`StarIcon`); the
bare names are deprecated.

**A button carries an icon** wherever it says something the word does not —
`leftSection`, 16px (14px on `xs` and compact buttons), always `aria-hidden`.
The same act gets the same glyph everywhere: a pencil for *Edit*, a plus for
adding, the counter-clockwise arrow for anything that puts something back
(*Restore*, *Keep*, *Add back to your list*), a lock for closing and an open
lock for reopening, a tick for anything that keeps what was just done
(*Done*, *Confirm options*, *Save changes*, *Save times*). **Cancel** carries
none: it is a way out rather than an act.

The one `<svg>` in `src/` is the QR code in `ShareQr.tsx`, generated from the
share link. `public/favicon.svg` is fetched by the browser.

**`auth.ts` and `AuthProvider.tsx` are split to keep hot reload working**: a
module exporting both a component and a hook cannot be hot-reloaded without
discarding its state, which for the auth context means being signed out on
every edit. `auth.ts` holds the context and `useAuth`; `AuthProvider.tsx` holds
the provider.

**The app is ChoiceLab**, served from the root of `choicelab.app`
(`base: '/'`), with hash routing so GitHub Pages needs no SPA fallback. A
poll's link is `https://choicelab.app/#/<id>`. The repository, the package and
the `star-voting:` prefix on every `localStorage` key keep the app's old name
(STAR Voting): renaming the keys would throw away every browser's voter keys,
drafts and settings. Two other things deliberately still carry it:

- `retireOldWorker` (`lib/serviceWorker.ts`) unregisters the service worker
  registered at the old `/star-voting/` path, which would otherwise keep
  serving a cached copy of the old app. `#/polls/new` still redirects to
  `#/new`, for installed copies holding the old shortcut.
- The manifest's `id` is `/star-voting/`; see [What the manifest
  says](#what-the-manifest-says).

**A one-segment address is a poll only if it is shaped like one.** The route
is `:pollId`, which outranks the catch-all, so `PollRoute` renders a poll only
when the segment is 22 characters of base64url, a uuid, or a `sample-` word
(`isPollParam` in `lib/pollId.ts`), and "page not found" otherwise. No page
name is any of those shapes. Signed out, `polls`, `new`, `settings` and
`sign-in` are named routes to the sign-in screen for the same reason.

[`site-root/`](site-root) is copied over the build in `dist/` by the deploy
workflow: `CNAME`, read by GitHub Pages to map the domain. It must never hold
an `index.html`. DNS for `choicelab.app` needs an `ANAME`/`ALIAS` record (or
GitHub Pages' four `A` records plus `AAAA`) — see [GitHub's custom domain
docs](https://docs.github.com/en/pages/configuring-a-custom-domain-for-your-github-pages-site)
— and **Settings → Pages** should show the domain with **Enforce HTTPS** on.

## One-time setup

### 1. Supabase

1. Create a project at [supabase.com](https://supabase.com) with **Enable Data
   API** on, **Automatically expose new tables** off (the migrations grant
   exactly what they need), and **Enable automatic RLS** on.
2. Connect it to this repo under **Project Settings → Integrations → GitHub**,
   with `main` as the production branch. Migrations are then applied for you —
   see [Database migrations](#database-migrations). The `anon` role's access
   is granted entirely by the migrations, and is limited to the `open_poll_*`
   functions, `poll_page`, `poll_count` and `send_contact_message` — it has no
   table grants.
3. Under **Project Settings → API**, copy the Project URL and `anon` key.
4. The **Email** provider is on by default. Two settings under it are not:
   - **Authentication → Email Templates → Magic Link**: replace the stock
     template with the one in [Signing in](#signing-in), which can send a
     link or a code.
   - **Authentication → Sign In / Providers → Email OTP Length** must equal
     `CODE_LENGTH` in `src/lib/signInMethod.ts` — the number of boxes the code
     screen draws. This project uses 8.
5. Under **Authentication → URL Configuration**, set the Site URL to
   `https://choicelab.app/` and add `http://localhost:5173/**` to the allowed
   redirect URLs. **The dev entry matters, and so does the `/**`**: the code
   sign-in carries its choice in a query parameter on the redirect address,
   and Supabase accepts an address only if its scheme and host match the Site
   URL or it matches a listed pattern. A refused address fails silently — see
   [Why the marker goes
   missing](#why-the-marker-goes-missing-and-why-it-goes-missing-quietly).
6. Under **Database → Extensions**, check that `pg_cron` is enabled. Without
   it the two nightly purges (old polls, and anonymous accounts nobody is
   using) are defined and never run — see [Polls are deleted after six
   months](#polls-are-deleted-after-six-months).
7. Under **Authentication → Sign In / Providers**, turn on **Allow anonymous
   sign-ins** (what **Continue without an account** calls). Check the rate
   limit on anonymous sign-ins under **Authentication → Rate Limits**. Leave
   **CAPTCHA protection** off: once on, Supabase demands a token on every
   sign-in and the sign-in screen has no widget for one. See [Polls made
   without an account](#polls-made-without-an-account).

### 2. Local development

```bash
cp .env.example .env
# fill in VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY
npm install
npm run dev
```

### 3. GitHub Pages deployment

1. Repo **Settings → Pages** → source **GitHub Actions**.
2. Repo **Settings → Secrets and variables → Actions** → add
   `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`.
3. Point the domain's DNS at GitHub Pages, then push to `main`.

### 4. Emails

Every email goes through [Resend](https://resend.com), called from inside
Postgres with `pg_net`:

- **an invitation**, when an address is added to an invite list
  (`send_invite_email` trigger) — one asking for options if the poll is still
  collecting them, one asking for a vote otherwise;
- **voting is open**, when a collecting poll opens (`notify_poll_opened`);
- **the results**, when a poll finishes (`notify_results_ready`);
- **a reminder to vote**, when the creator presses *Send reminder*
  (`send_poll_reminder`);
- **a contact message**, to the owner (see [The contact
  page](#the-contact-page)).

Who hears which is [What a poll writes to
people](#what-a-poll-writes-to-people).

The API key is read from Supabase Vault at send time and never committed. In
the dashboard's **SQL Editor** (not a migration):

```sql
select vault.create_secret('re_your_resend_api_key', 'resend_api_key');
```

Use a key scoped to sending only. To rotate it,
`select vault.update_secret(id, 'new_key_value') from vault.secrets where name = 'resend_api_key';`.
No redeploy is needed.

`send_poll_email` is the one place the app talks to a mailer. It checks for
`pg_net` and Vault first and quietly does nothing without them, which is what
the throwaway test database has. Emails are best-effort: never retried, and
never block or fail what triggered them. Invitations are sent per insert;
the other poll emails are sent once, when the poll crosses the line, so a
poll that opened or finished before the key existed is never announced.

An account can turn emails off from the gear menu (`send_poll_email` asks
`wants_email` first). The sign-in email is not affected. Every poll email's
footer links to `#/settings`, the one page holding the same switches as the
gear menu — a link cannot open a menu.

### 5. Push notifications

Optional. A build with no VAPID key has push switched off, and the database
sends nothing while the two Vault secrets below are missing.

1. **Make a VAPID key pair**: `npx web-push generate-vapid-keys`. Keep the
   private key out of the repo.
2. **Make a shared secret**, e.g. `openssl rand -hex 32`.
3. **Edge Function secrets** (dashboard → **Edge Functions → Secrets**):
   `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` (e.g.
   `mailto:you@example.com`), and `PUSH_FUNCTION_SECRET` (step 2).
   `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are provided already.
4. **Vault**, in the SQL Editor:
   ```sql
   select vault.create_secret('https://<project-ref>.supabase.co/functions/v1/send-push', 'push_function_url');
   select vault.create_secret('<the secret from step 2>', 'push_function_secret');
   ```
5. **Deploy the function by hand.** Edge Functions are not deployed by the
   GitHub integration, and there is deliberately no workflow: it would need a
   Supabase personal access token in the repo's secrets, which reaches every
   project on the account. After any change under `supabase/functions/`:
   ```bash
   npx supabase login
   npx supabase functions deploy send-push --project-ref <project-ref> --no-verify-jwt
   ```
   **JWT verification must be off** for this function: the caller is the
   database, which holds no user token, and the function checks the shared
   secret instead. A merged change that is not deployed leaves the old
   function running, silently.
6. **The app's half**: Actions secret `VITE_VAPID_PUBLIC_KEY`, and the same
   line in `.env` for a local build.

To check it end to end: in two browsers on the built site, create an open
poll in one, turn push on from the gear menu in the other (signed out) and
vote, then close the poll from the first.
`select status_code, content from net._http_response order by created desc limit 5;`
shows what the function answered, and its logs are under **Edge Functions →
send-push → Logs**.

**Rotating the VAPID keys** strands every subscription made under the old
key. An account's device re-subscribes the next time the app opens
(`refreshAccountPush`); a watch on an open poll does not, and is dropped the
first time its push service refuses it.

## Database migrations

Schema changes live as SQL files in
[`supabase/migrations/`](supabase/migrations), named so they sort in run order.
Supabase's GitHub integration applies any new file that lands on `main`; check
the dashboard afterwards to confirm the run succeeded. Run `npm test` before
merging — it builds a database from these files, so it catches a migration
that does not apply as well as one that changes a result.

An applied migration is never re-run, so a mistake is fixed by a new
migration, not by editing the old file.

**A dropped function takes its grants with it, and a newly created one is
executable by `PUBLIC`.** Changing a function's argument list or `RETURNS
TABLE` means drop and recreate (`CREATE OR REPLACE` would add an overload or
refuse), so restate its grants and its `REVOKE ALL … FROM PUBLIC`. A missing
revoke is invisible in the schema; where it matters, a case asserts it.

### Trying one out, and taking it back

1. **`npm test`** rebuilds the throwaway database from scratch on every run,
   so editing a migration and re-running *is* the reversible loop.
2. **Transactional DDL**, against a database you want to keep (a scratch copy,
   a Supabase branch):
   ```sql
   begin;
   \i supabase/migrations/<file>.sql
   -- prove whatever you came to prove
   rollback;
   ```
   Everything these migrations do is transactional in Postgres
   (`CREATE INDEX CONCURRENTLY` and `ALTER TYPE … ADD VALUE` are not; neither
   is used).
3. **Another migration**, once one has shipped. There are no down files: they
   would be a second copy of every definition, exercised by nothing until the
   moment they were needed.

A migration that *repairs* drift between the live project and the repo copies
its definitions verbatim from the baseline, grants included, and must be a
no-op on a database that is already right. Check both by fingerprinting the
schema:

```sql
select md5(string_agg(x, '|' order by x)) from (
  select p.proname || ':' || pg_get_functiondef(p.oid) || ':' || coalesce(p.proacl::text, '')
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
  union all select 'col:' || table_name || '.' || column_name
    from information_schema.columns where table_schema = 'public'
  union all select 'con:' || conname from pg_constraint c
    join pg_class t on t.oid = c.conrelid
    join pg_namespace n on n.oid = t.relnamespace where n.nspname = 'public') s(x);
```

Run it against a build of the repo's migrations and against the live schema;
after the repair the two should match, and applying the repair to the first
should not move its number.

### Squashing

Occasionally collapse the history into one baseline:

```bash
scripts/squash.sh
```

Use the script, not `npx supabase migration squash --linked` directly. A
squash replays the migrations and pg_dumps the result, so **a statement that
does something rather than declaring something does not survive it** — a
backfill, a `cron.schedule()`, a policy outside the `public` schema. Those
live in [`supabase/after-squash.sql`](supabase/after-squash.sql), which the
script replays into a fresh migration on top of the new baseline; anything
there must be idempotent. `12_poll_retention` asserts the purge job exists, so
a squash that drops it fails the suite.

The script renames the baseline to `<version>_baseline.sql` (keeping the
version prefix, which is what Supabase's history is keyed on), runs
`npm test`, and prints `supabase migration list`. Commit the result on its
own, with no other changes.

**After a squash, make the remote's history match the directory before
anything else merges.** The integration refuses every run if the live project
has recorded a version with no file here (`Remote migration versions not found
in local migrations directory`), and a squash deletes exactly those files —
so unrepaired, nothing applies again, and later migrations can be folded into
the next baseline without ever having been applied. Read the printed
`supabase migration list` and run:

```bash
npx supabase migration repair --status reverted <each version with no file>
npx supabase migration repair --status applied <the baseline's version>
```

Both edit only `supabase_migrations.schema_migrations`. Mark the baseline
applied only if everything folded into it had been applied first.

A migration named in this file that is older than the baseline no longer
exists; refer to the behaviour, not the file.

### A version number is used once, ever

The integration records the number in front of a migration's name, and a
recorded number is never applied again, whatever file wears it later. **A
number is spent the moment it reaches `main`**: from then on, renumber rather
than replace, even if you believe the run failed. Before that — on a feature
branch — a migration can be rewritten, renamed or dropped freely. When unsure,
`git log origin/main -- supabase/migrations/<file>` says whether it merged and
`supabase migration list` whether the remote recorded it.

`npm test` cannot catch a skipped version: it builds from every file in the
directory, so it always tests the schema the repo *claims*. If the remote
falls behind, the fix is a new migration at a fresh number that re-asserts
the definitions from the baseline, checked as above.

## Tests

```bash
npm test              # every SQL case
test/run.sh runoff    # only cases whose filename matches "runoff"
```

The election logic can be wrong without looking wrong — a bad tie-break
produces a plausible winner — and it lives almost entirely in Postgres, so
that is where the tests are. `test/run.sh` builds a throwaway database from
`supabase/migrations/` (via `test/build-db.sh`, which `scripts/sample-poll.sh`
also uses), runs everything in `test/sql/cases/`, and reports each assertion.

It needs a Postgres server and a superuser role that can create databases.
`PGHOST`, `PGUSER` and friends are honoured; with none set it uses a local
cluster, starting it if it is installed and stopped, and otherwise prints the
install command for the platform. **Superuser** because every object is owned
by `postgres`: `test/sql/shim.sql` creates `postgres`, `anon`,
`authenticated` and `service_role`, and the SECURITY DEFINER functions run as
`postgres`. CI runs the same script against a `postgres` service container
([`test.yml`](.github/workflows/test.yml)).

That workflow has two more jobs. `app` runs `npm run lint`,
`npm run fmt:check`, `npm run test:unit` and `npm run build` (typecheck plus
bundle), with no Supabase secrets. `browser` runs the browser suite.
[`deploy.yml`](.github/workflows/deploy.yml) runs when this workflow passes
on a push to `main`, and builds the commit it passed on, so a commit that
fails a suite is not deployed. (Supabase's integration applies a migration
on the push regardless.)

```bash
npm run test:unit     # vitest
```

**`test:unit` is for logic in the browser that can be wrong silently**, which
neither other suite reaches: the time-poll derivation (`schedule.ts`), the
timezone captions, `limits.test.ts` (which reads `supabase/migrations/` and
asserts every number in `limits.ts` is what the database enforces — the type
checker cannot see SQL and the SQL suite cannot see TypeScript), the push
encryption in `send-push/webpush.test.ts` (decrypted by an independent
RFC 8291 implementation, since a payload a browser cannot decrypt is dropped
while the push service answers 201), `readLedger.ts`, the CSV export, the coin
flip and similar pure modules. It is not a foothold for component tests.

### The browser suite

```bash
npm run test:e2e      # Playwright, desktop and phone, axe on every page it opens
```

`e2e/` runs the **built** app under `vite preview` in Chromium, because the
build is what ships (lazy chunks and the stale-build listener exist only
there). Every test runs at a desktop size and a phone size.

**It needs no database.** The Supabase address it is built with is a closed
port, and `e2e/fixtures.ts` fails any test whose page asks it anything, logs
an error, or throws — except the home page's `poll_count`, which it answers,
and Realtime, which it stands in for (every channel joined, and `realtime`
to broadcast on a topic). What it can reach: the home page, the sign-in screen, the
four explainer pages, the install guide, the intro, and the sample poll — which is
answered from a file and covers `PublicPoll`, both ballots, the question
strip, auto-advance, changing a vote and the results. **Not covered:**
anything behind an account or a write — the poll list, the create form,
`PollDetail`, the creator's controls. Reaching those needs `supabase start`
and Docker.

**Accessibility is checked on every page it opens**, in both colour schemes,
with axe at WCAG 2.1 A and AA plus best-practice rules; any finding fails the
test (`expectAccessible`). Interactive states that draw something new get
their own check. Announcements are asserted directly by reading the live
region.

Locally it needs the Chromium matching the pinned `@playwright/test`:
`npx playwright install chromium`, or set `PLAYWRIGHT_BROWSERS_PATH`.
`playwright-core` is pinned alongside because `@axe-core/playwright` takes it
as a peer, and an unpinned one does not typecheck. A failure leaves a trace
under `test-results/` (`npx playwright show-trace`); CI uploads them.

The e2e files are typechecked by `tsc -b` (`tsconfig.e2e.json`), which
catches a misspelt option in `test.use` that would otherwise be silently
ignored.

### How a case is written

Cases seed through `create_poll()` and `submit_ballot()` rather than inserting
rows, so they cannot construct a state the app could not produce, and each
rolls back at the end. A ballot set is a grid — one row per voter, one column
per option:

```sql
v_poll := tests.seed_poll(
  array['Apple', 'Banana'],
  array[[5, 4],      -- this voter scored Apple 5 and Banana 4
        [0, 1]]);
```

Assertions read the tally **by option name**, never by id or the runoff's
`a`/`b` labels: options that tie on points are ordered by id, so those labels
are not stable. `tests.prefers(t, 'Apple')` and friends in
`test/sql/helpers.sql` exist for this.

Expected values are worked out from the STAR rules by hand and written down
first — never copied from a passing run.

### What it does and does not cover

The SQL suite covers the tally end to end (score round, finalists, every
tie-break, the runoff, the genuine tie, multiple winners) and the rules around
it: the write paths, the option-list windows, confirming, reopening, revising,
the reveal gates on results and ballot sheets, the two readings of an open
poll, the poll list's paging, removed polls, who each email and push would go
to, live-update signal counts, the lock every writer takes, anonymous
accounts and their carry-over, and the retention purge. Each case's file name
says what it holds.

**Not covered:**

- RLS policies and `auth.jwt()`-gated access. The shim stands in for
  Supabase's `auth` schema with a one-row session table; a passing suite says
  which branch a function takes for a given `auth.uid()`, not who Supabase
  would let read a poll.
- Sending any email or push: there is no `pg_net` or Vault, so the suite says
  who *would* be told and never that anybody was.
- Delivering live updates: the shim keeps `realtime.send()`'s write to
  `realtime.messages` and drops the fan-out. `useLiveStream` has no harness.
- `run.sh` drops three extensions a stock Postgres lacks and the `MAINTAIN`
  privilege, none of which the tally touches. `pg_cron` guards itself, so
  retention is tested with no scheduler. Everything else is applied verbatim.

## Live updates

Poll pages hold a websocket and re-read themselves when the database says
something moved. [`src/lib/useLiveStream.ts`](src/lib/useLiveStream.ts) is the
listening half and documents its own rules. `broadcast_poll_change()` and the
triggers around it are the telling half. Realtime must be enabled on the
project and nothing else; broadcasting from the database writes to
`realtime.messages` and needs no publication or table grants. **Realtime →
Settings → Allow public access** can be off: nothing uses a public channel.

**A signal, not the data.** Every message is `{}`. It says a poll changed;
whoever hears it re-reads through the same RPC they would have called anyway.
That is why this needs no change to the access rules — `anon` still has no
table grants. Subscribing to row changes would have meant re-deriving every
access rule as an RLS policy.

**Anybody may listen; only the database may speak.** The one policy on
`realtime.messages` lets `anon` and `authenticated` receive on any `poll:`
topic, and on `user:<id>` only as that user. The database sends on
**private** channels (`announce()` passes `true` to `realtime.send`), clients
subscribe with `private: true`, and there is no INSERT policy, so no client
can send — otherwise anybody holding a link could broadcast `poll_deleted` to
everyone watching it. `broadcast_poll_change(uuid)` is revoked from `PUBLIC`
for the same reason. The policy lives outside `public`, which a squash does not
dump, so it is restated in [`after-squash.sql`](supabase/after-squash.sql);
`46_live_updates_are_received_not_sent` checks the flag and the policies.

There are three topics: `poll:<id>`, for every page watching one poll;
`poll-count`, for the home page's total (see [The home page](#the-home-page));
and `user:<id>`, for one person's poll list — every change to every poll on it
(made, invited to, or answered through a link). The list subscribes to its
reader rather than its rows because `user:<id>` is known from the session
before anything is read, so the list costs one request rather than read,
subscribe, read again. The cost is some wasted reads (a vote on page four
re-reads page one) and one `realtime.messages` row per reader per change.

Four rules govern the telling half:

- **Deletes are announced as loudly as inserts.** A page told only about
  arrivals would sit showing a tally that has been thrown away.
- **One change, one message — and a change is a transaction.** Triggers are
  statement-level, and `announce()` also remembers which topics (and events)
  it has sent to in the current transaction and drops repeats. That covers
  bulk writes such as `insert_options`, which loops a row at a time. It is
  safe because nothing reaches a listener before commit, and every message
  means only *re-read*.
- **A deleted poll says so.** Its own topic hears `poll_deleted`, the one
  event that is not a prompt to re-read: a re-read of a deleted poll fails,
  so `useLiveStream` hands it to the page's `onGone` instead and the page
  says the poll has been deleted. Pages with no `onGone` (the poll list) just
  re-read. The lists it was on are told on `user:<id>` by
  `broadcast_poll_gone`, a **BEFORE** DELETE row trigger, because its audience
  (`invited_voters`) cascades in the same statement. The cascading rows are
  silent (`broadcast_poll_change` returns early when the poll is gone). **The
  nightly purge is silent too**: `purge_old_polls` sets `app.purging_polls`
  and the trigger stands down.
- **A changed vote says nothing**, unless the voter's name changed or the
  poll shows its results live. Nothing a watcher can see before the results
  unlock is derived from a score, and past the unlock no vote can change; a
  live poll's tally is the exception, so `scores_broadcast_live_update` (a
  statement trigger on `UPDATE` of `scores`) announces a revision there and
  nowhere else. There is none on `UPDATE` of `ballots`; `open_poll_revise`
  otherwise announces only a changed name.

**One funnel, and a page's own reads go through it.** `useLiveStream` returns
a `reread`, and every page-initiated read (a vote, a confirmation, a page
turn) goes through it, so the throttle applies to all of them and a burst
collapses into one trailing read. A page's own write echoes back as a
broadcast, and the messages are empty, so the echo cannot be told from
somebody else's change — but it can be accounted for. A broadcast is sent on
commit, so **a read that starts after a signal arrives already covers it**; a
signal that arrives while a read is in flight is not covered and is read for
when that read lands. [`readLedger.ts`](src/lib/readLedger.ts) is that rule,
in a module of its own so it can be tested (`readLedger.test.ts`): too
generous and a page shows overtaken votes, too mean and every press costs a
round trip. A subscription arriving reads unconditionally, because Realtime
replays nothing sent while the socket was down.

**There is no live indicator and no connection notice**, and no polling
fallback. (The poll list's spinner is not one: it covers only the first read
under a list drawn from memory; see [Waiting](#waiting).) A slow-to-join socket would trip a notice on ordinary page loads,
and the cost of a stalled socket is only a page catching up late; refreshing
is the fallback.

**The next question is read before it is opened.** On a multi-question poll,
`PollPage` holds the question on screen and the ones either side of it, each
subscribed and read by the same rule as any page. A neighbour's read is a
`poll_page`, kept in `ahead` and handed to the page as `prefetched` when that
question is opened, and drawn in a layout effect, so stepping to a neighbour
shows no skeleton. Each question's topic is held by one `QuestionWatch`
(`pages/PollPage.tsx`), keyed by the question, so walking from question 2 to 3
keeps 3's channel and opens 4's. (The Supabase client shares one channel per
topic, so two owners could not hold it anyway.) A question opened with nothing
held, or left after its signals went to the page rather than to `ahead`, gets
a read of its own. A question let go drops its held read.

**An open poll's live tick asks one function.** The creator's page reads an
open poll both ways, and `open_poll_view` contains everything `poll_status`
would say, so the page asks for the view and translates it
(`statusFromOpenView` in `src/lib/pollPage.ts`). Four status fields are
constants on an open poll: `invited_count` 0, `is_complete` false, `invited`
false, and `voted`/`confirmed` false — those ask about the account as an
invitee, and link ballots carry `account_id`, not `voter_id`. `expires_at` is
carried over from the read that opened the page, since it never changes.
`36_two_readings_of_one_open_poll` holds the two functions together field by
field.

In `npm run dev` every request appears twice (`StrictMode`), and against a
real project each is preceded by a CORS preflight. Count requests against
`npm run preview`.

## A poll that finds a time

A poll has a `kind`, which is what it asks for (see [A question asks for
the result it opens on](#a-question-asks-for-the-result-it-opens-on)), and
separately a ballot: a list somebody wrote, scored 0–5, or a calendar. **A
question is a calendar exactly when it has a `schedule`**, which the create
form's *Time poll* variant gives it (see [Poll variants](#poll-variants));
every kind but a budget may have one (a meeting time is not bought). *A time poll* below means any
question with a schedule. A calendar is not a kind of its own because each
kind would need a time twin (a best time, a consensus time, consensus
times…), and every new kind another. A time poll is a poll
looking for a meeting slot: the creator says how long the meeting is
and which UTC offset the poll is held at, then **paints a calendar** to say
which hours of which days are in bounds. Every window of that length that fits
inside the painting becomes an **option**, and voters rate the options by
painting the same calendar.

The enumeration happens in the browser at creation, and a voter's painting is
turned back into a score per option before it is sent. **The database stores
a time poll exactly as it stores any other** — rows in `candidates` and
`scores` — so the tally, RLS, the voter-key path, revision and live updates
are all untouched.

Example: a three-hour meeting, Monday to Friday, 08:00–22:00 painted on each.
Twenty-three window starts a day at half-hour steps, five days, 115 options.

**One gesture, three screens.** The creator paints which times the poll asks
about, a voter paints how good each is, and on a poll that collects its times
everybody paints which windows to offer. All three are
[`PaintCalendar`](src/components/PaintCalendar.tsx): one set of drag handlers,
one header, one set of rules.

### What is stored

`polls.schedule`, null on a written list. `polls_schedule_ck` refuses one
only on a budget (`validate_calendar_kind` says so in words first), and the
database asks `schedule is not null` wherever it needs to know; the browser
asks `poll.schedule`, or `results.calendar`, which `poll_tally` carries.

```json
{
  "timezone": "-07:00",
  "window": { "start": "09:00", "end": "22:00" },
  "desired_slots": 6,
  "granularity": 30,
  "step": 180,
  "places": 2
}
```

`step` and `places` are optional; see [How far apart the windows
start](#how-far-apart-the-windows-start).

**Which days and hours a poll asks about are not stored.** They are exactly
the cells the options cover, so the browser reads them back off the option
list (`boundsOf`); stored bounds could disagree with the options. Unknown keys
in a schedule are stored and ignored by `validate_schedule`.

`window` is the one exception, because a grid needs a vertical axis: it is the
union of every day's hours at creation. Each calendar is drawn on `axisFor` —
that window **widened** by `spanOf` whatever is painted or offered outside it,
so a window collected later outside the original hours is still a row on
every grid. (A window off the axis would be an option nobody can see, rub out,
or score.)

A meeting's length is `desired_slots * granularity`. **Granularity is
derived**: half an hour under a day, a whole day at or above one
(`granularityFor`), or the meeting itself when its times run back to back in
whole hours (see [How far apart the windows
start](#how-far-apart-the-windows-start)). A window may be longer than a day;
`stepGranule` carries a cell into the next date.

**A fixed UTC offset, never a named zone.** A named zone across a DST change
gives a day 23 or 25 hours and an ambiguous 1am. One poll, one offset;
`validate_schedule` refuses anything else. A poll running across a clock
change is an hour off the wall for its later days, and that is the trade.

**The picker offers offsets, captioned with a place**: `UTC-07:00 (Pacific
Time)`, or plain `UTC-07:15` where nobody keeps that clock. The caption is
worked out for the poll's own first day
([`timezones.ts`](src/lib/timezones.ts)) — `-07:00` is Pacific Time in July
and Mountain Time in January. Zones are listed in precedence order; within a
continent this picks the right name. The list is every whole hour from -12:00
to +14:00 plus every part-hour actually in use that day; an offset a poll is
already stored at is always kept. The ballot states the offset the same way —
`All times are UTC-07:00 (Pacific Time)` — derived on the spot rather than
stored, so it cannot drift. It is in brackets because the ballot line is
already a run of dotted clauses.

The **opening guess** is this browser's offset on the poll's first day, and
it follows the dates until the creator picks one (`offsetPicked` in
`CreatePoll`).

**An option's name is its window start in full ISO 8601**
(`2026-09-01T14:00:00-07:00`): unambiguous, unique within the poll (which
`insert_option`'s duplicate check needs), and sortable. It is formatted for
reading wherever shown.

**Only the two reads a ballot is drawn from carry `kind` and `schedule`**:
`poll_page`'s account branch and `open_poll_view`. `list_polls`,
`poll_status` and the rest do not need them — `formatWindow` works from the
name alone — and adding a column to a `RETURNS TABLE` means a drop and
recreate.

### The derivation

All of it is [`src/lib/schedule.ts`](src/lib/schedule.ts), pure and tested by
`npm run test:unit` — the only election logic not in Postgres.

**Creation.** Enumerate every start such that **every cell the window covers
was painted** and it is at least the step after the window before it. A gap
in the painting is a gap in the options. A day painted too short for one
window contributes nothing, and the create form says so.

#### How far apart the windows start

`schedule.step`, in minutes: a whole number of granules no longer than the
meeting (`validate_schedule`). Missing means every granule. **Windows are
taken greedily from the earliest cell** (`enumerateWindows`), so each painted
stretch is cut from where it starts.

**The creator says only whether times may overlap** (*Time options can overlap* in
`ScheduleFields`; `overlap` on the draft), and `gridFor` turns the length and
that answer into a grid:

- **Overlapping**: half-hour cells (a day for a meeting of days), a window
  starting on every one.
- **Back to back, at a whole number of hours under a day**: **one cell is the
  meeting** (`fitsOneCell`; `granularity` the length, `desired_slots` 1, no
  step). Every cell painted is one option, and a voter's rating of a cell is
  that option's score exactly, so nothing blurs on the way back
  (`paintingFromScores`).
- **Back to back otherwise** (ninety minutes, days): the usual cells, with a
  step of the meeting.

A grid of hour-plus rows lines up with the hour labels only if it starts on a
whole hour and runs a whole number of rows, so `HoursFields` offers only those
times and `snapHours` moves the hours onto them; `PaintCalendar` stretches
each label to its row. **Lengths are half an hour, an hour, ninety minutes,
then whole hours** (`MEETING_LENGTHS`): other half-hour lengths would be back
to back on half-hour cells, and ninety minutes is kept as the one common
enough to be worth that.

**The overlap follows the kind until it is set** (`overlapOf`, as the offset
follows the dates): back to back where the kind picks several times
(`picksSeveral`: multiple winners, proportional winners, consensus winners,
fractional winners, an assignment), since the counts know nothing of overlap and two answers could
be nearly the same time; overlapping where it picks one, since a start half
an hour later can be the one everybody makes. The switch carries no
explanation of its own.

**A change of grid carries the painting with it** (`reconcileGrid`, run on
every edit of a question): a length, a kind, the switch or, with cells of a
meeting, the earliest start can each move the cells, and the painting is
re-cut onto the new ones (`regrid`), keeping only whole blocks. Crossing
between hours and days keeps the days that had anything on them.

**A poll collecting its times keeps its windows where they are**: `PaintTimes`
passes the list to `enumerateWindows` as `keep`, so a window on the list
stands while it is still painted whole and a new one goes only where it
crowds none of them, and its hour selects stay on the poll's own lattice
(`HoursFields`' `anchor`, from `window.start`). A poll created with nothing
painted stores the creator's hours as its `window` (`settle`), which is where
that lattice starts.

**An assignment of times gives every window the same capacity**, *Capacity
per time* on the form, sent as each window's `kind_value` and kept as
`schedule.places` so a window painted later (`TimeList`) is given the same.

**Reading the bounds back.** `boundsOf` is the cells the options cover. It is
lossy at the edges, correctly: a cell no window covers is one a voter could
paint to no effect.

**Voting.** The voter paints a rating per granule; **a window's score is the
mean of its granules, rounded, held off both ends**: 5 only if every granule
is 5, 0 only if every granule is 0, otherwise 1–4. An untouched granule is 0.
A mean (rather than a minimum) ranks near misses, so a voter whose free
blocks are all shorter than the meeting still contributes; holding back the 5
stops a window with an impossible hour in it tying one that works.

**Reading a ballot back** (`paintingFromScores`). **A 0 vetoes** every granule
under it; **otherwise a granule takes the highest window covering it**. This
is exact for blocks at least a meeting long; anything shorter blurs, because
the scores do not carry it, so re-saving an unedited ballot can move a rating
a step. That is the cost of storing windows rather than granules.

### Making one

[`ScheduleFields`](src/components/ScheduleFields.tsx) asks for the meeting
length, the offset, whether times overlap and the hours a whole-day fill lays
down, over one `PaintCalendar` drawn on `gridOf` the draft, with a line under
it counting the times the painting makes.

- **A day is in the poll exactly while something is painted on it.** There is
  no separate date picker; `daysOf(marked)` gives the days, and
  `ScheduleFields` reports the painting and the days through one callback.
- **The two time selects are a default, not the answer.** Clicking a day's
  heading lays them down; they are not stored, and moving them never changes
  what is already painted.
- **The grid is drawn between them** (`axisFor`), widened to hold anything
  painted outside them, so nothing painted is ever off the grid. To reach an
  hour outside them, move the select.
- **A poll cannot ask about a day that has gone.** The floor is today *on the
  poll's clock* (`todayIn`), not the reader's. Earlier days are greyed and
  take no gesture, and the arrows stop at the month holding today. The rest of
  today is not cut off. `CreatePoll` re-reads the floor when it counts and
  builds the windows (`fromDay`), so a form left open across midnight sends
  only valid days. `carryForward` uses the same clock.
- **Meeting lengths** run to eight hours (see above), then whole days
  (`MEETING_LENGTHS`); lengths in between are not real questions. A
  duplicate keeps a length no longer on the list.

### The ballot

[`TimeBallotCard`](src/components/TimeBallotCard.tsx) sits beside
`BallotCard` rather than being a variant of it; what they share is
[`BallotFrame`](src/components/BallotFrame.tsx) — the card, the name box, the
question strip, the error line, Cancel and Submit, and the sending. Both
produce the same `BallotScore[]`, so both ballot paths work unchanged. The
ballot adds a six-value brush and the offset sentence to `PaintCalendar`.

The calendar is [`@mantine/schedule`](https://mantine.dev), an event calendar
rather than an availability grid; each gesture is a prop:

- `withDragSlotSelect` + `onSlotDragEnd` for a drag, and `onTimeSlotClick` for
  a single tap (the drag hook ignores a zero-length drag).
- Painted regions are rendered as **background** events coloured by rating.
- Out-of-bounds cells are disabled cell by cell through `getTimeSlotProps`.
- **A day's column heading fills that day**, through `onDateChange`.
- In the **month view**, `onDayClick` fills a day and a drag fills several.
- **The range in the header fills everything on screen** (`fillVisible`).

**The header is ours.** `DayView`, `WeekView` and `MonthView` are rendered
directly with `withHeader={false}` (the `Schedule` wrapper passes props each
view does not declare down to a `div`), under a row built from the library's
`ScheduleHeader` pieces: previous, the range, next, and a view switcher. With
the library's header off, the day heading is the only caller of `onDateChange`
in the week grid, so `onDateChange={fillDay}` has one meaning.
A heading is named by its visible date (*Fri 4*), and on the painting screens
every heading is described by one hidden *Fills the whole day*
(`aria-describedby`, through the `attributes` prop): the name must contain
what the button shows. The library takes no per-heading props, so a heading
outside the poll is greyed by a stylesheet that finds it by its place in the
week (`:nth-child(n of …)` on `weekViewDayLabel`). Today and the current-time line are off (the grid is on the poll's
clock, not the reader's). The library's `todayControl` and `viewSelect` classes
are not used: they hide below 600px.

**The header's range is a control** and fills exactly what it names — the
month, the week or the day. It is exact because the month draws only its own
days (`withOutsideDays={false}`) and every grid starts its week on
`WEEK_STARTS_ON`, the same constant `visibleRange` counts from; keep those in
step.

**Every gesture toggles**: a stretch already exactly what the brush would make
it is cleared (`fillCells`, used by strokes, headings and the range alike).
The `Can't` brush never toggles.

**Changing the view holds the calendar still.** `showView` measures the
header's top before the switch and a `useLayoutEffect` scrolls by however far
it moved, so a shorter view does not leave the reader halfway down the page.
If the document is too short, the calendar is brought to the top instead.

**The time column is sticky** (`STICKY_TIMES`), for a week wider than its
box (seven columns of 5rem above 560px); the library's `weekViewInner`
is `overflow: hidden`, which has to be opened up or a sticky element has
nothing to stick to. **It is aligned to the rows** (`hoursColumn`): the library
draws one box per whole hour from the top of the grid, so on an axis starting
at, say, 14:30, the column is padded by the partial first hour and cut to the
grid's height. The day view also restores the first label's top border.

**A phone shows the whole week**, as a phone's own calendar does: under
560px the hours are `9am` (`compactHour`), each heading is the weekday over
the date, and no column has a minimum width, in the month too. Nothing
scrolls sideways, which is what frees a sideways swipe.

**Touch: a swipe moves, a tap paints a cell, a long press and a drag
paints a stretch** (`useTouchGestures`). Every slot and month day is
`pan-y pinch-zoom` (`PAN_DOWNWARDS`; the library gives them `touch-action:
none`), so up and down scroll the page wherever the finger lands, and a
sideways swipe steps the range as the arrows do (dead where they are). **A
step turns the calendar** as a page turn turns the poll list (`go`, with
`lib/carousel.ts`'s push); a jump (*Back to*, `reveal`) or a change of view
just redraws. The leaving copy carries the stylesheet greying its headings,
so `go` renames the calendar id in it, or it would grey the arriving range's
headings by the old range's places. The
library's drag still starts on every `pointerdown`, but its `onSlotDragEnd` is
kept only once the finger has rested `LONG_PRESS_MS` (`committing`); until
then its selection is hidden (`data-touch-resting`, in `index.css`), so a
scroll or swipe that wanders into the next cell paints nothing, and the
selection appearing is the sign the press took. After that every `touchmove`
is cancelled, from a native non-passive listener (React's are passive), so
the browser never takes the stroke for a scroll; this also gives the month
its drag on touch. There is deliberately no hint line about the long press.
When the browser does take a gesture it fires `pointercancel`, which the
library's drag hook does not listen for, leaving a drag open that the next
`pointerup` anywhere would commit; `cancelled` sends a synthetic `pointerup`
on the next frame with a flag that stops it painting.

**Greyed stretches draw no row lines** (`NO_ROW_LINE`), so a greyed morning
is one block. The month is left alone: its days draw the outer frame.

**The ballot's arrows walk the poll** (`confine`): they step to the next range
with a day in bounds and are dead at the ends. The two painting screens are
unconfined.

**Every weekday is drawn on every view**; out-of-bounds days are greyed
(`outOfBounds`) rather than left out, which read as a broken calendar.

**The month view shows one chip per marked block** (e.g. `09:00–11:00`), at
the library's own cell height. **A tap on a chip clears what it covers**
(`onEventClick` → `erase`, via `granulesBetween`, tested against `runBounds`);
the chip sits over the day, so it is the only thing a second tap can reach.
Chip text colour comes from `inkFor`, because Mantine's resolver picks
unreadable ink at the dark end of the ramp.

**The ratings are a ramp of hue** — red through green, darkening along the
way — so neighbouring ratings are distinguishable and the ramp survives
colour blindness.

**Times are on one clock, which the reader picks.** *24-hour time* in the gear
menu applies to every time on screen. `toTimeOfDay` is the key string and
never changes; `formatTimeOfDay` is the one place the clocks differ. It is per
browser ([`lib/clock.ts`](src/lib/clock.ts), `star-voting:24-hour-time`) and
follows the browser's language until flipped (`PREFERS_24_HOUR`).

**Dates follow the browser's language, with no setting.**
[`lib/locale.ts`](src/lib/locale.ts) gives `WEEK_STARTS_ON` (from
`Intl.Locale` week info, or a CLDR region list where the browser lacks it) and
`DAY_BEFORE_MONTH` (`Fri Sep 18` vs `Fri 18 Sep`). Display only.

**Not shuffled.** `useBallotOrder` does not apply: a calendar's order is
chronological and load-bearing.

**Loaded lazily** through [`components/deferred.ts`](src/components/deferred.ts),
with its stylesheet imported inside it so Vite splits the CSS too.
`@mantine/schedule` and `rrule` are about 139 kB of JS and 79 kB of CSS,
fetched only by a time ballot, a calendar being painted or the create form.
**Nothing both poll pages always draw may import `PaintCalendar` outright**:
`CollectOptions` is in the bundle every reader starts with, so its `TimeList`
takes `PaintTimes` through `deferred.ts` and asks for the chunk when it
mounts. Because the ballot's calendar arrives after the
page's own fade, it is **the one ballot with an entrance of its own**
(`BallotFrame`'s `arriving`), and the entrance wraps the body only — the name
box and question strip in `QuestionSkeleton` are real and must not fade.

### Reading the results

The tally is unchanged, and there is no heat map: a ranked list of times is a
legible answer. Option names are rewritten once on the payload by
`relabelResults` / `relabelRanking` / `relabelSheet`, so nothing downstream
needs a formatter. `formatWindow` recognises only the exact shape
`enumerateWindows` produces and returns anything else untouched, so it is
applied to every poll unconditionally.

**A window reads `2:00pm, Tue Sep 1`** — time first, since that is what tells
neighbouring windows apart; the date in the reader's own order. The end is not
shown: every window in a poll is the same length.

### The ballots, on the calendar

On a time poll `Ballots` and `YourBallot` draw
[`ScheduleBallots`](src/components/ScheduleBallots.tsx) instead of a grid or a
list:

- **Your ballot** is your painting rebuilt by `paintingFromScores`, on a
  read-only `PaintCalendar` (`mode="static"`, and a header whose range is a
  label).
- **The published sheet** is one calendar of everybody's ratings averaged cell
  by cell (`averagePainting`), with a `MultiSelect` choosing whose ballots go
  in, plus *Everyone* and *Clear* buttons. The average is over paintings, so a
  set of one voter is exactly that voter's calendar.
- **An average is shown by colour alone**, blended between the two ratings
  either side (`blendFor` in [`ratings.ts`](src/lib/ratings.ts)); the exact
  figure is a hover title. `eventBody` paints the blend, since the calendar
  tints off-theme colours.
- **A block of the average opens a popover**: each chosen voter's rating of
  it, best first, for finding the next best time when the winner falls
  through. Beside the block rather than under the calendar, which is taller
  than a screen; on a phone, where neither side has room, it slides over the
  calendar to stay on screen (`BlockPopover`). A read-only calendar takes no clicks (`mode="static"`), so the
  block is the button (`select` in `eventBody`). A block is a stretch the
  *average* holds level, so a voter who rated parts of it differently is
  given as a range.
- It is worked out in the browser from the sheet already read, so choosing
  voters or opening a block costs no request and discloses nothing new. The
  CSV download is unchanged.
- The calendar is its own `lazy()` in `deferred.ts`, so an option poll's sheet
  fetches none of `@mantine/schedule`.

### Duplicating one

A duplicate of a time poll is a time poll. **Before the form appears,
[`DuplicateDates`](src/components/DuplicateDates.tsx) asks for the copy's
first day**, opening on `carryForward`'s answer — the source moved by the
fewest whole weeks that puts its first day on or after today (none if it is
still ahead) — and refusing past days. Every cell then moves by the same
number of days (`startingOn`), so spacing and hours come across whole. Several
time questions in one poll move together, from the earliest first day among
them. The offset copies across and sets `offsetPicked`.

The form **validates `schedule`** with `pollScheduleSchema` instead of casting
it, since it does arithmetic with it; one that does not parse leaves a time
poll with no grid and a line saying so.

A duplicated group copies each question as what it is, in one query:
`select('*, candidates(*)').eq('group_id', …)` (RLS lets anybody who can see
one question see its siblings).

### Ties, and the poll that elects nobody

Adjacent windows overlap, so the top two by score are usually neighbours;
that is accepted. **Painting whole days gives contiguous windows identical
score vectors**, which the score round settles randomly (by id) but the
runoff cannot: it has no random fallback, so two identical finalists are
`resolved_by: 'unresolved'` and the poll elects nobody.
`32_a_calendar_of_windows_tallies` asserts both cases. A last-resort ordering
in the runoff would fix it, but it is a change to every poll's tally and has
not been made.

### The option ceiling, and what the tally costs

The ceiling is 500 options per poll (`MAX_OPTIONS` in
[`limits.ts`](src/lib/limits.ts), `insert_option` and `insert_poll_options`). The
`UNIQUE (ballot_id, candidate_id)` constraint on `scores` already provides the
index the tie-break lookups use; do not add a duplicate. The tally is linear
in options and ballots: a tie of three or more is settled on five-star votes,
and head-to-head only ever compares one pair (see [Tie-breaks](#tie-breaks)).

**The weighted round is linear too, by an index on its own temporary table**
(`_wscores` in `scaled_star_round`): its runoff looks one ballot's score for
one option up at a time, and without the index each lookup reads the whole
table, which makes proportional winners, the budget counts and a sequential
tally quadratic in the ballots.

**A question holds at most 250,000 scores.** An invite poll by its ceilings
(500 invitees, 500 options); an open one because `open_poll_submit` refuses a
new ballot at 2000 ballots or at 250,000 ÷ options, whichever is lower — so a
calendar of 500 windows takes 500 votes and a list of up to 125 options takes
2000. `62_an_open_poll_takes_so_many_ballots` holds it. At that size the
tally and the ranking answer well inside a request; proportional winners runs
ten weighted rounds and on the very largest polls still may not.

### Collecting times, and a calendar among several questions

**A time poll may collect its times.** A voter adding an afternoon adds
several windows at once, so `insert_options` inserts a list atomically, and
each way into `candidates` has a plural door onto it: `suggest_options`,
`open_poll_suggest_options`, `creator_add_options`. **A name already on the
list is skipped rather than refused** by the plural functions (two voters
painting overlapping afternoons are not making a mistake); each returns how
many it added. The singular paths still refuse a duplicate.

The gesture is [`PaintTimes`](src/components/PaintTimes.tsx): the same
calendar, marking hours you would offer. Days are unconfined. It draws
`HoursFields`, the same two selects as the create form; they are this reader's
view and change nothing stored. Taking a window off the list is the creator's
job; other readers can only undo their own unsaved marks, by painting over
them (every gesture toggles).

**The calendar appears on *Add times*** (*Edit times* for the creator). Until
then the card shows a summary (`TimesSummary`, e.g. *5 options for 2 hours
from Fri Sep 4 to Sat Sep 5*). Pressing it starts an edit, which withdraws a
confirmation as opening a text field does. A save, or a *Confirm times* with
nothing painted, closes the calendar. On a time poll the card says *times*
where a text list says *options*.

**The edit is kept as a difference**: `PaintTimes` holds the cells this reader
marked and rubbed out, and draws the current list with those laid over it, so
somebody else's later suggestion is never mistaken for a removal. A window
being taken off is simply not drawn.

**A question of a group may be a calendar**: `create_poll_group` reads `kind`
and `schedule` per question, with the same checks `create_poll` applies.

**The creator may correct a time poll's options** through
`creator_add_options` (which takes painted windows), but not
`creator_add_option`, the typed-name path — a hand-typed name is one the
calendar cannot draw.

### Deliberately not built

- **A calendar heat map of the tally.** A ranked list is the answer.
- **Named timezones and DST-spanning polls.** Fixed offsets only.
- **Cross-timezone rendering.** Everyone sees one grid; the reader's own zone
  buys them one sentence (`offsetFromViewer`, "6 hours behind your clock").
- **Typing a time into a time poll.** Every window comes from a calendar.
- **Windows shorter than half an hour.**

## The winner is kept with the poll

A poll whose results are out has taken its last vote for as long as they stay
out, so its winner is fixed. `polls.winner_name` and `winner_settled_at` hold
it. `settle_winner()` fills them in when the poll crosses into having a result
and clears them when it goes back (**Reopen poll**), and `list_polls`,
`poll_status` and `open_poll_view` carry them. One election per result rather
than one per reader, and the badge is final on first paint; nothing about a
finished poll is cached in the browser.

**Two columns, because there are three answers**: settled with a name,
settled with none (a genuine tie, or closed with no votes), and not settled.
See `PollStatus` in [`types.ts`](src/lib/types.ts) and `PollStateBadge` in
[`PollTags.tsx`](src/components/PollTags.tsx).

**What settles it**: a poll closing, a ballot leaving, an invitee being
removed (three triggers), and the last ballot arriving — which is **a call at
the end of `submit_ballot` and `open_poll_submit`, not a trigger**. Both insert
the ballot row before its scores, so an `AFTER` trigger on `ballots` would
elect a winner from a tally whose deciding ballot had no scores.
`25_the_winner_kept_with_the_poll` guards this. A deferred constraint trigger
would fix the ordering but leave the invariant broken within the transaction,
which the test suite (one transaction per case) would see.

**Settling announces itself**: `settle_winner` writes every question in the
group, and that broadcast is how a reader on question 2 learns the poll
finished when the last vote landed on question 3. **A question whose kind
names no one winner is not written** (see `poll_names_one_winner`), so
`settle_winner` calls `broadcast_poll_change` for it instead; without that
its readers go on seeing *your vote is in* over a finished poll.
`16_live_update_signals` holds it. `results_announced_at` and
`reminder_sent_at` changing announce nothing; no page draws them.

## One read opens a poll

`poll_page(p_poll_id, p_voter_key)`, wrapped by
[`src/lib/pollPage.ts`](src/lib/pollPage.ts), answers *what may this reader
see here* and returns the page with it, tagged `account` / `open` /
`unreadable` (see `PollRead` in [`types.ts`](src/lib/types.ts) and `PollPage`
in [`PollPage.tsx`](src/pages/PollPage.tsx)). One request opens any poll,
including a signed-in reader holding the link to somebody else's open poll.

**Nothing here is a new privilege.** Each branch calls the functions that
already decide access — `poll_status`, `poll_group`, `open_poll_view`,
`open_poll_group`, `get_poll_results`, `open_poll_results`, `poll_ballots`,
`open_poll_ballots`, `poll_invitees`, `poll_ballot_scores`, `poll_is_removed` —
and visibility is `is_poll_creator` / `is_invited_to_poll`, the same functions
`polls_select` uses. One copy of every rule.

**It does not replace the narrow reads.** The live tick is still `poll_status`
alone on an invite poll (plus `open_poll_view` on an open one), because title,
terms and questions are frozen from the first answer (see [A poll is frozen
once anybody answers](#a-poll-is-frozen-once-anybody-answers)).
A reader holding the page across an edit sees the old poll until they
reload.

**What the page draws rides along**: `results`, `ballots`, `invitees`,
`your_scores` (on an invite poll with private ballots) and `removed`, each
gated on exactly the condition its card is rendered behind, so a poll still
taking votes does not run STAR. **Null means "ask for yourself", not "there is
none"** — `results_available` alone says whether a result exists — which is
what keeps the cards right where no `poll_page` read is in hand (a poll that
finishes while watched, a crossing, the sample).
`44_your_ballot_on_the_page` holds the conditions.

**One gate over results and ballot sheets.** `poll_results_revealed` is
group-wide: a finished question inside an unfinished poll reveals nothing,
because early answers would steer late ones. Both ballot-sheet functions
refuse under it too, since a sheet of every ballot is the result in another
form.

**The cost is `FIRST_READ_MS`.** The route subscribes and reads on
`SUBSCRIBED`; on a network that blocks websockets that never comes, so the
poll waits for that floor before reading.

## Waiting

The first read of a page has nothing to show, so
`src/components/Skeletons.tsx` draws the shape of the page instead, and states
its own rules. Two lessons behind them:

- **A condition in the source is not the same as a case that happens.** The
  runoff card is conditional in code but always present on a tally (every
  question has at least two options), so `ResultsSkeleton` includes it.
- **A shape that guesses at nothing should not exist.** A skeleton survives
  only if something is still reachable holding nothing.

The app's boot, before the session is known, is the one full-page spinner.

**The poll list is drawn from memory, and says so while it checks.** Any
arrival at the list draws it at once from the last read in this tab
([`lib/listCache.ts`](src/lib/listCache.ts)): as it was left on a return, page
one from the top otherwise. Until the first read lands, a spinner sits left of
the row's buttons (`useBusySpinner` in `PollList.tsx`), and the cards are
`aria-busy`. It appears only if the read takes over 300ms, stays at least
600ms. **Its place in the row is always kept**, so its coming and going moves
nothing and the row gives up words for it (see [The home
page](#the-home-page)) whether or not it is showing; on most phones that
means *New poll* is down to its plus.
Polls the read finds that the memory lacked slide in (`PollCards`), as a poll
arriving by a live update does.

**One wait, one shape.** **A read is not drawn until the code for the cards
it will draw is in** (`preloadCards` in
[`deferred.ts`](src/components/deferred.ts), awaited by every `poll_page`
read), and **a card handed its data starts from it** (`useState(initial)`,
never an effect). The first needs the cards to be `deferred()` rather than
`lazy()`: `lazy()` suspends on first render however long ago the chunk
arrived, while `deferred()` hands a fetched chunk to `use` already settled.
`a finished poll goes from one skeleton straight to its results` in the
browser suite counts the shapes.

### When a wait ends badly

An uncaught render error unmounts the tree, leaving an empty `#root` that
looks like a slow page.
[`ErrorBoundary.tsx`](src/components/ErrorBoundary.tsx) says what happened and
offers a refresh, and that a refresh which does not help means the fault is
ours. It sits **above the router**, directly under `MantineProvider`, so it is
themed and `Layout` and the router are inside it; it does not reset on
navigation. Its most common catch is [a stale build](#a-deploy-takes-the-old-build-with-it)
whose reload has already been spent.

## Accessibility

Held to WCAG 2.1 AA and checked by axe on every page the browser suite opens.
The rules below are decided in one place each, not at call sites.

**Contrast is the theme's job** (`main.tsx`):

- **Filled colours are shade 8** in both schemes (`primaryShade`), with white
  text. Orange, green and yellow are too light for white at any useful shade,
  so where one is filled (the open question in `QuestionStrip`, the orange
  confirm buttons) it is shade 4 with `autoContrast` (dark text). Colours come
  from Mantine's palette only. The score round's also-ran bars use
  `--muted-bar`.
- **Dimmed text** is a grey of its own per scheme (`cssVariablesResolver`),
  the lightest that clears 4.5:1 on every surface it appears on.
- **Light badges and subtle buttons** take their colour's shade 9 darkened
  just enough to clear 4.5:1 on the hover shade.

**A link inside a sentence is underlined**
(`.mantine-Anchor-root[data-inherit]` in index.css): colour alone may not mark
it.

**One `h1` per page, no skipped levels.** The page's title is the `h1` (drawn
at `h2` size); headings over cards are `h2`s at `h4` size. The header wordmark
is not a heading. The sign-in card and the intro, outside the app shell, are
each their own `<main>`.

**Every page names its tab** (`usePageTitle`): the poll's title, or a word or
two, with no site suffix. A poll's title is set by `PollHeading` alone.

**What changes without a page load is announced** (`announce`, and the two
live regions `Announcer` mounts):

- a change of page announces the new title;
- moving between questions announces *Question 2 of 3: …*;
- on a poll's own page, its state and count when they change (not on arrival,
  and not on the poll list);
- a copied link, a poll removed or restored.

Toasts are already `role="alert"`, as is every red error line. A create form
refused on submit moves focus to the first invalid field.

**The question strip says in words what its colours say**: each question has a
hidden *(answered)* or *(not answered)*, and the open one is `aria-current`.

## Motion

**An animation has to answer a question the reader would otherwise have to
work out.** A bar growing makes the comparison happen on screen; a page
fading in says the last one was left. Anything merely pleasant is out, with the narrow
exception under [Smaller movements](#smaller-movements).

The scale is five durations and one curve on `:root` in `src/index.css`:
`--motion-fast` (120ms) for feedback on a press, `--motion-base` (200ms) for
something arriving or leaving, `--motion-resize` (320ms) for a card changing
height, `--motion-slow` (500ms) for things meant to be watched (results bars,
the runoff chart), and `--motion-travel` (450ms) for something crossing the
screen (the heading flight, a question's slide). Durations are always picked
from these. JavaScript reads them off the document (`lib/motion.ts`); the
exceptions are Mantine's transition durations in `main.tsx` and the runoff
chart in `Results.tsx`, which take numbers and say so.

**Reduced motion turns all of it off**, in three places for three kinds of
motion: one rule over the stylesheet in `index.css`, `respectReducedMotion`
in the theme for Mantine, and `prefersReducedMotion` / `useReducedMotion`
wherever motion is started from JavaScript.

`src/components/Reveal.tsx` is the one entrance everything arrives by.

Rules learned the hard way:

- **A control must never make the reader wait to see what they just did.**
  Whatever a press changes is drawn on the frame of the press; any movement
  comes after it, never before.
- **`Reveal` is a box, and a box inside a `Stack` is spaced as one item.**
  Wrap one element, never several.
- **Mounting again is not being different.** A crossing between questions
  re-mounts the card under the strip, but the strip has not changed, so a
  crossing does not replay an entrance; only the question's half slides (see
  below).
- **A transition needs the start value to have been painted.** The results
  bars wait two animation frames between empty and full (`Results.tsx`).
- **The route's entrance is keyed by `pageKey()`, not `pathname`**, so walking
  between questions does not re-mount the poll.

### A poll's heading flies between the list and its page

Opening a poll from the list flies its heading from the card to the top of
the poll's page ([`lib/headingFlight.ts`](src/lib/headingFlight.ts)); the
page's **Your polls** control, and the browser's back and forward buttons, fly
it back. Each part — title, state badge, description, creator, tags — flies to
its own counterpart. It answers *is this the poll I tapped?*, and it is also
how the page waits:

1. The press measures the card's heading, part by part, and navigates.
2. The poll's page starts blank with only the heading in the air; it is laid
   out invisibly so the heading has somewhere to aim, and the poll is read
   underneath as usual.
3. When the heading lands, whatever has arrived fades in: the poll if the
   read is back (no skeleton is ever drawn), its skeleton if not.
4. A skeleton that has gone up stays for at least `SKELETON_MIN_MS`
   (`pages/PollPage.tsx`), so it never flickers.

How it works:

- **Copies, not a View Transition**, because a view transition freezes the
  page while the next one is prepared, so nothing could load during it. Each
  part flies as a fixed-position copy of its destination, animated backwards
  from where it took off (FLIP) with `Element.animate`.
- **The page has a heading to land on before it has read the poll**: the card
  passes everything the heading is drawn from in navigation state
  (`heading`), and `PollPageSkeleton` draws a real `PollHeading` from it. On
  landing each copy moves onto its real counterpart if they disagree and fades
  out once the page has faded in.
- **Parts are found by `PollHeading`'s marks** (`data-heading`,
  `data-heading-row`, `data-heading-part`), so both ends need only be a
  `PollHeading`, compact on the card.
- **The title's words fly, not its box** (`PollTitleText`), so a short title
  is not scaled by the space around it.
- **The page's own entrance stands down** (`stillEntrances`, finding
  `Reveal`'s `data-reveal`; `Reveal`'s `rise`), so the landing is not aimed at
  a page still rising.
- **`scrollbar-gutter: stable`** on `html` stops the content shifting when a
  long page lands under a short one.

**`BackToList` is on every poll page of a reader who has a list.** It lands
on the card of the group's first question and goes *to* the list rather than
back through history. It only flies when there is a cached list to land on.

**Browser back and forward fly too.** The address moves first, so the page
being left measures its heading in a layout effect's cleanup (`departing`),
and both ends look for their flight in a layout effect on mount. A departure
does not fly when a flight is already under way, when the browser drew its
own transition (`hasUAVisualTransition` on `popstate`, heard ahead of the
router), or when the heading is scrolled out of sight. The list takes a
returning flight only from its own way back or the back button
(`returnFlight`), not from the wordmark.

**The list comes back as it was left** ([`lib/listCache.ts`](src/lib/listCache.ts)):
same page, same rows, same scroll, so the heading has a card to land on. Other
arrivals draw page one from it (see [Waiting](#waiting)); either way the list
still subscribes and reads as usual. **A poll
page reads the first page of the list in the background** when nothing is kept
or the kept first page lacks this poll (`keepListFor`) — a poll just made, a
poll reached by its link, a tab reloaded — so the way back from those flies
too. If the card is gone, nothing flies.

Skipped under reduced motion and where there is no `Element.animate`.

### A question slides along a row

Moving between questions pushes the old question out one side and the new one
in from the other — next from the right, previous from the left
([`lib/questionSlide.ts`](src/lib/questionSlide.ts)). `QuestionStrip` drives
it. **What slides is everything after the strip and its rule**: the strip and
the rule under it (which `QuestionStrip` draws and marks
`data-question-rule`) stay still. Where the strip stands over a finished
question's tally, the two are wrapped in their own stack.

- **A push the whole width of the box**, both questions edge to edge, clipped
  to the box the question is drawn in (the card, or in a column a `clip-path`
  on each arriving piece). The leaving copy fades late, in case the new
  question is shorter.
- **The leaving question is a copy**, taken in a layout effect's cleanup as
  the strip unmounts. A strip that stays mounted across a crossing does not
  copy.
- **One slide in, however many times the question is redrawn.** The strip
  joins whatever follows it on every render, and a `MutationObserver` joins
  anything added during the crossing. Every piece is started from the same
  moment on the animation timeline (`timelineNow`), so they move as one.
- `AppShell.Main` is `overflow-x: clip` (not `hidden`, which would break
  sticky children) so a block sliding in does not widen the page.
- **On `PollDetail`, nothing under the question is drawn during a crossing**
  (they wait for `showing`), since the question's height is unknown until the
  read lands.
- **The stand-in guesses from what is known.** Neighbours are read ahead, so
  only a jump further along waits. On an invite poll the strip knows each
  question's option count, and `tallied` says whether every question has a
  tally. Otherwise the question being left is the guess.
- **A crossing is one read**: `PublicPoll` reads the question it is crossing
  to through `poll_page`, which carries the tally, rather than
  `open_poll_view`, which does not.

### Smaller movements

One movement is pure decoration, allowed because it makes the app read as one
thing and costs nothing: **the open question's highlight crossfades**
(`fadeMarks`) in step with the slide. The rest answer a question:

- **Confirming the options turns the button green**
  (`CollectOptions.module.css`): one button changing in place, with a tick
  pop counted only from changes seen while on screen; it fades back when an
  edit withdraws the confirmation.
- **A count rolls over** (`roll` in `PollTags.module.css`) when the count
  badge's words change.
- **A name lands in a roster** (`badgeArrival.module.css`): a voter or
  confirmation joining `NameRoster`, or an invitee's chip in `Respondents`
  filling in as they vote or confirm, pops in with its colours inverted and
  fading back, so the reader can find who just answered. Only changes seen on
  screen count (`useArrivals`), never the first read. A name joining
  `NameRoster` goes on the end (`useArrivalOrder`) rather than into its
  alphabetical place, which would shift everyone after it; a fresh read is
  alphabetical again.
- **Progress bars grow** at `--motion-slow` (`.mantine-Progress-section` in
  `index.css`).
- **A card that replaces a card changes height smoothly**
  ([`SmoothHeight`](src/components/SmoothHeight.tsx)), around the question's
  half of `PollDetail` and the vote card of `OpenPollPanel`. Content changes at
  once and the card's frame moves, its contents clipped to it; elsewhere the
  block's height moves, clipped. Swaps are detected with a `MutationObserver`
  (delivered before paint), since most are decided inside a card.
  `data-own-height` lets an inner one, or the calendar, opt out.
- **The poll list closes up and turns** ([`PollCards`](src/components/PollCards.tsx)):
  FLIP within a page, so a removed card fades while the rest slide up; a page
  turn uses the question slide's push ([`carousel.ts`](src/lib/carousel.ts)).
  Cards are keyed by the page their rows are of, set in the same render as
  the rows.
- **The answer card pulses once as it arrives** (`landed` in
  `Results.module.css`): a fade and one ring.
- **A new poll's title flies from the form** (`launchTitleFlight`) — from the
  title field, or from the Create button if the field is scrolled away.

## A deploy takes the old build with it

Each deploy replaces the whole Pages artifact, so every hashed filename of the
previous build stops resolving. A tab loaded before the deploy keeps asking
for those names until it reloads — which on a phone or the installed app can
be days. The first lazy chunk it reaches for (usually `Results`, the first
time a poll finishes) 404s, GitHub Pages answers with HTML, and React
unmounts the tree.

**[`lib/staleBuild.ts`](src/lib/staleBuild.ts) reloads the page** on
`vite:preloadError`, which Vite dispatches for any failed dynamic import or
split stylesheet, so new `lazy()` calls are covered automatically. The page is
fetched network-first, so the reload gets the current build; hash routing
keeps the address. Not live under `vite dev`.

**The loop guard:** a reload that does not fix the import would reload
forever. A second failure within `LOOP_WINDOW_MS` of a recorded reload is left
alone (and caught by `ErrorBoundary`); one later is the next deploy. The
marker is in `sessionStorage`, per tab, and **if it cannot be written, there
is no reload at all**.

## The content security policy

The built page carries a `Content-Security-Policy` `<meta>`, written by the
`contentSecurityPolicy` plugin in [`vite.config.ts`](vite.config.ts). A meta
tag because GitHub Pages serves no headers of ours; a plugin because the
Supabase origin is only known at build time. **`vite dev` has no policy**
(hot reload needs an inline script and a websocket of its own), so check
anything it could affect under `npm run build && npm run preview`, where a
refusal is an error in the console. The browser suite runs the build and
fails on any console error.

What it allows, and what each allowance is for:

- **Scripts** from this origin, plus the inline scripts in `index.html` by
  hash, computed at build, so editing one needs nothing else changed. No
  `eval`: zod would probe for it, so `rpcSchemas.ts` sets `jitless`.
- **Styles** from this origin and inline, since Mantine styles through
  `style` attributes and a `<style>` of its own.
- **Connections** to this origin, the Supabase project (`https` and `wss`)
  and `partners.every.org` (the donate page's count). **A new API the browser
  calls must be added here**, or it fails only in the build.
- **Images and fonts** from this origin, `data:` and (images) `blob:`: the
  QR code, and small files the build inlines.
- **Video, workers and the manifest** from this origin only; no plugins, no
  `<base>` elsewhere, no form posting off the site.

`frame-ancestors` is not there because a meta tag cannot carry it.

## Installing it to a home screen

The app is installable on Android, desktop Chrome and iOS (Share → Add to
Home Screen), opening standalone. Three files:

- **[`public/manifest.webmanifest`](public/manifest.webmanifest)**: name,
  icons, `display: standalone`, and `start_url` / `scope` of `./` (relative to
  the manifest). With hash routing every address is in scope, so a share link
  opens in the installed window.
- **[`public/sw.js`](public/sw.js)**: required for the install prompt and for
  push. It caches the shell (HTML, hashed bundle and stylesheet, icons) and
  **never anything off-origin** — a cached poll read is a wrong poll read.
  Offline shows the app saying it cannot reach the server. **It leaves video
  alone**: videos are fetched in byte ranges, and Safari will not play a whole
  cached file handed to a range request.
- **[`index.html`](index.html)**: `<link rel="manifest">` and the `apple-`
  tags, which iOS still needs (it takes the home-screen name from
  `apple-mobile-web-app-title`).

**Installed, the app cannot be pinch-zoomed or pulled to refresh; in a
browser tab it can be both.** In an app window a pinch is nearly always a slip
while scrolling or painting, and live updates keep every page current, so a
pull only reloads what is already there. An inline script in `index.html`
marks the root `data-installed` from `display-mode: standalone` (or iOS's
`navigator.standalone`), asked at the time rather than once, since
Chromium's *Open in app* moves a live tab into an app window. `index.css`
does the work from that mark — `touch-action: pan-x pan-y` and
`overscroll-behavior-y: none` — because an engine may ignore the viewport
tag's `user-scalable=no` (iOS always does, and Android's *Force enable zoom*
overrides it) but honours both properties. The tag and WebKit's
`gesturestart` / `touchmove` `scale` stay as fallbacks for older engines.
axe flags `user-scalable=no`, and the browser suite, which never runs
standalone, never sees it.

`src/lib/serviceWorker.ts` registers the worker in the built app only — a
worker caching dev-server modules serves the previous edit. Use
`npm run build && npm run preview`, and DevTools → Application to see why
Chrome thinks the app is or is not installable.

**Bump `VERSION` in `sw.js` whenever that file changes.** The cache is named
after it and the new worker deletes every other cache on activate. Nothing
else needs bumping: hashed assets have new names, and the page itself is
fetched network-first.

**A new build lets go of the last one's files** (`keepShell`). The worker
keeps every file it serves, and a deploy renames the whole bundle, so left
alone the cache grows by a build on every deploy. When the page fetched
differs from the page kept, everything under `assets/` that the new page does
not name is dropped. Files that keep their names (icons, the manifest) are
not under `assets/` and stay.

### What the manifest says

- **`id` is `/star-voting/`. Leave it alone.** It is an identifier, not an
  address; changing it makes every installed copy a stranger to the app.
  Whether a copy installed at the old path follows the app to the root is up
  to the browser (Chromium does; iOS keeps the address it was added from).
- **`shortcuts`** — *New poll* and *Your polls* (`#/polls`) — each with an icon in
  `public/shortcuts/` (the app's gradient behind Phosphor's bold `Plus` and
  `ListBullets`, as rounded `any` and full-bleed `maskable` PNGs). Without an
  icon Android draws a grey square. Redraw them if the logo's colours change.
- **`launch_handler: focus-existing`**: opening the app while it is open
  brings that window forward. The launch is handed to the page, which routes
  itself (`useLaunchRoutes` in [`lib/launch.ts`](src/lib/launch.ts)) — except
  a launch with no route (the icon), which leaves the open page alone.
  Chromium only. Notification taps are routed by the service worker.
- **`screenshots`**, for Chromium's richer install sheet, taken from the
  sample poll by `npm run screenshots`
  ([`e2e/screenshots.capture.ts`](e2e/screenshots.capture.ts)). The browser
  suite checks the declared sizes against the files, since a wrong size is
  silently ignored.

### The icons

The logo is a white star, its points rounded, fading to a pale lavender
(`#e6dcff`) at its foot and lifted by a soft shadow, on a tile with a diagonal
gradient from `#7d14ff` to `#47bfff`. **[`scripts/icons.mjs`](scripts/icons.mjs)
draws every copy from one definition**: `public/favicon.svg` and the PNGs
below. Change the logo there and run `node scripts/icons.mjs`, then redraw the
link-preview image, which shows `favicon.svg` (see [Link
previews](#link-previews)). Nothing else holds its own drawing of the star.

- `favicon.svg` is the whole tile, not the star alone: the star's colours only
  read against the gradient.
- `logo.png` (512px, drawn by the header, the sign-in card, the intro's
  flights and every email) has white outside its corners, which the header's
  larger CSS radius clips away.
- the two `any` icons, `icon-192.png` and `icon-512.png`, have rounded
  corners and are transparent outside them;
- the **maskable** one is square and full-bleed with the star inside the
  middle 80%, since Android crops it to the launcher's shape;
- the **apple-touch-icon** (180px) is square and opaque: iOS applies its own
  mask and composites transparency onto black.

**The intro's footage has the header's logo in it**, so a changed logo means
recording the intro again, or swapping the logo in both videos and their
posters. The film's own flying logo is `logo.png` and needs nothing. (The
shortcut icons carry no star and are unaffected.)

### The colour of the status bar

Installed, the strip behind the status bar is `<meta name="theme-color">`. It
cannot use the media-query form, because the app's theme menu can disagree
with the OS. The inline script in `index.html` sets it from the stored choice
before first paint, and `ThemeColorMeta.tsx` keeps it in step, both writing
the `--mantine-color-body` value for the scheme spelled out.

### The install button

`InstallButton.tsx` in the header. Chromium's `beforeinstallprompt` arrives on
its own schedule, often before React mounts, so `src/lib/installPrompt.ts`
catches and holds it at module scope. The button draws nothing where there is
no prompt (iOS, an installed window, an undecided browser), and sits beside
the theme menu so its absence leaves no gap. The sign-in screen has no header
and so no button.

## The intro

`#/intro` is a film of the app at work, about seventy-five seconds: the logo
arrives and flies into the header of a recording of the real app, which makes
a poll, gathers films from friends, rates them, paints a calendar, watches the
votes arrive, closes the poll for both results and goes back to the poll list;
then the logo flies back out and the page ends on **Back to homepage** (`/`),
**Make your own poll** (`/new`), **Share this intro**, and a carousel of what
the film had no time for. It is public and outside the app shell (the footage
has the header in it). [`pages/Intro.tsx`](src/pages/Intro.tsx) is the page;
the film is under [`components/intro/`](src/components/intro).

- **The footage is a recording, not a drawing**, made on the live site by
  [`scripts/intro/record.mjs`](scripts/intro/record.mjs) and committed to
  `public/intro/` (an mp4 and a poster per shape). Re-record when the create
  form, the collecting card, either ballot, the results or the list change
  visibly; nothing reminds you. See [Recording the
  intro](#recording-the-intro).
- **One section at a time.** `sections.json` names each section, gives its
  caption and its length in the film; the film draws the caption and a bar per
  section above the footage. Nothing pans or zooms.
- **Every frame is a function of `T`**, the seconds since the start, with
  nothing animated through CSS. A `requestAnimationFrame` loop advances `T`
  (capped at a tenth of a second per step), **except while the footage plays,
  when `T` follows the video's playhead** (`followVideo` in `Intro.tsx`): a
  video that stops to buffer holds the film with it. A clock that has moved
  where the video is not — **Skip** (`T = TOTAL`), **Watch again**, a rotation
  handing over to the other shape's video — seeks the video to it. Reduced
  motion starts on the last frame and fetches no footage; a video that will
  not play leaves the film running past a still.
- **Two cuts, by window shape, on one timeline**: landscape at 1920×1080 (a
  browser window) and portrait at 1080×1920 (a phone). The recorder fits each
  section of both to the length `sections.json` gives it, so rotating swaps
  videos at the same moment without restarting.
- **The logo's flights land on the footage's own header logo**, whose
  position the recorder writes to `footage.json`, so the film reads as the
  app opening and closing. **There is only ever one logo**: the screen fades
  in around the landed logo (`LANDED` to `FOOTAGE`) and out from around it
  before it flies, and never moves while the two overlap.
- **It stays light in dark mode**, as a video would; the page takes the film's
  background. The buttons are styled to look the same in both schemes.
- **Fully transparent parts are hidden outright** (`seen` in `Film.tsx`), so
  axe does not measure the contrast of a caption nobody can see.
- **The buttons and the carousel are drawn at page size, over the film**, in
  the space under the closing wordmark (`FILMS[…].actions`; higher on the
  tall shape, where three stacked buttons and the carousel must fit), hidden
  (not just transparent) until they rise in.
- **The carousel** ([`Features.tsx`](src/components/intro/Features.tsx))
  turns every four seconds from the moment it rises in, and stops for the
  pointer, for focus, for **Pause** and for either arrow; under reduced
  motion it does not turn and has no pause. Paused, the card is a live region.
  Its features are the ones `/features` draws as tiles, from one list
  ([`siteFeatures.tsx`](src/components/siteFeatures.tsx)), so each must read
  in the carousel's small card: a title and a sentence or two a newcomer
  might be weighing the site on. Keep them true.
- **Make your own poll asks nothing**: a reader with no session gets one
  without an account (`continueWithoutAccount`) and is taken to the create
  form.
- **Share this intro** opens the share sheet where there is one and copies
  the link otherwise.

### Recording the intro

The footage is the real app on `choicelab.app`, driven by Playwright in Edge
signed in as a test account, with a poll filled by scripted strangers calling
the open-poll functions with the public anon key. Edge rather than
Playwright's own Chromium, which some Windows machines block. Nothing here
needs Docker.

```bash
node scripts/intro/browser.mjs                       # leave running; sign in once
node scripts/intro/seed.mjs                          # once per account: the list's example polls
node scripts/intro/record.mjs test-results/intro-landscape --publish
node scripts/intro/record.mjs test-results/intro-portrait --portrait --publish
```

- **The capture browser keeps its own profile** in `.capture-profile/`
  (gitignored, and ignored by Vite's watcher, which crashes on its locked
  files). It holds the test account's session; sign in with a code.
- **The window must stay visible while recording**: Edge stops drawing
  frames for a covered window.
- **A take makes one poll, "Movie night", and deletes it** at the end, and
  deletes any left by a take that crashed. The example polls stay.
- **Frames come from the screencast** (Playwright's own video blurs text), as
  JPEG — PNG is slow enough to encode that the browser sends about a dozen
  frames a second — and are put together at 60fps by `ffmpeg`, on the PATH.
  A cut in the recording (the selects set off camera, the reload that shows
  the results fresh) is a cut, not a wait. Each section is then sped up
  evenly or held on its last frame to its length in `sections.json`.
- **A section plays at close to life.** Sped up much past it, the clicks blur
  together and the film looks cheap, so a take prints each section's recorded
  length and warns when one plays more than 1.15× fast; lengthen that section
  in `sections.json` and record both shapes again. The pointer and the typing
  move at a hand's pace for the same reason.
- **The page is dressed for the camera**: an arrow, or on the phone a
  fingertip shown only while pressing; toasts hidden; the account's address
  hidden in the header and shown as *you@example.com* elsewhere.
- **Every scroll is a glide on camera.** A click near the edge scrolls the
  element into view first, easing, sideways too where a box scrolls (the week
  calendar on a phone); Playwright's own jump before a click is never used.
- **The second question's windows are scored differently by each stranger**,
  since identical score vectors tie the runoff (see [Ties, and the poll that
  elects nobody](#ties-and-the-poll-that-elects-nobody)).
- Node on Windows sometimes dies at exit with a libuv assertion; run the take
  again.

### Exporting the film

```bash
node scripts/intro/export.mjs test-results/intro-landscape.mp4              # 1920×1080
node scripts/intro/export.mjs test-results/intro-portrait.mp4 --portrait    # 1080×1920
```

[`export.mjs`](scripts/intro/export.mjs) renders the whole film — footage,
captions, bars and the logo's flights, without the closing buttons — to one
MP4, for posting where a link would not play. It draws the deployed site by
default (`--site` for a local preview), so export after the footage ships.
**It renders rather than records**: animation frames are fired by hand and
the footage is stepped by seeking, and since the page's clock follows the
video's playhead, stepping the video steps the film; a slow frame cannot be
dropped. Headless Edge (Playwright's Chromium has no H.264) and `ffmpeg`; no
account. About fifteen minutes a shape at 60fps (`--fps 30` halves it).

## The home page

`/` is the front door for everybody, signed in or not: **Better group
decisions** over how many polls it has been used for, a ballot being scored,
and fourteen tiles in pairs — the intro and a new poll, signing in (or out) and the
reader's polls, the sample poll and its result, all choices and the poll variants,
what STAR is and why use it, installing the app (the code, once it is installed) and the features, contact
and donate. [`pages/Home.tsx`](src/pages/Home.tsx)
is the page.

- **"Used for N polls and counting"** ([`PollCount`](src/components/PollCount.tsx))
  is the heading's subtitle. N is `poll_count()`, a running total in `poll_stats` that a trigger on
  `polls` raises once per poll made (a group once) and nothing lowers, since
  polls are purged and deleted and "and counting" promises it never goes
  down. It started from the polls alive when it was added; its row is
  restated in `after-squash.sql`, since a squash keeps the table and not the
  row. Each poll made tells the `poll-count` topic, and the number is the
  count badge's `RollingBadge`, so it rolls over as one is made. The line is
  drawn from the last count this browser saw (`star-voting:poll-count`), held
  invisible on a first visit until the read lands, and falls back to *using
  STAR and other tools* if the read fails. `73_poll_count` covers the counting.
- **It is the one page that links to the others.** The header's wordmark goes
  here; the header's right-hand group holds only settings (install, the gear's
  switches, the theme), and the gear menu holds no pages. Signing in and out is
  a tile, not a header control: nobody does it mid-poll.
- **Every other page leads back to it.** `Layout` draws **Back to homepage**
  (`BackToHome`, drawn exactly as `BackToList`) above every page in the
  shell but the home page, the polls, and the poll list — which draws it in
  one row with *Archived* and *New poll* together on the right (each down
  to its icon, Archived first, only when the row is measured too narrow for
  the words), its heading kept for screen readers; the archived view goes
  back to the list. *What is STAR?* and *Why use STAR?* carry **New poll**
  at the right of the same row (`NewPollButton`, which gives a reader with
  no session one on the press, as the home page's tile does). *All choices*
  and *Poll variants* do not: every section there has its own *Try it out*.
  A poll draws its
  own: **Your polls** for a reader with a list (the list is one step nearer
  home and leads back here), **Back to homepage** for anybody else and on the
  sample. The sign-in screen and the intro, outside the shell, carry their
  own.
- **Two tiles to a row on every screen**, so each is an icon and a word or
  two, and lifts by a pixel under the pointer as a poll list card does. A
  whole tile is the link; *New poll* without a session and *Sign
  out* are buttons (`useMakePoll`; a confirming modal).
- **The poll list is `/polls`.** Signed out, `/polls`, `/new`,
  `/settings` and `/sign-in` are the sign-in screen; it stashes where to go
  next (the poll a refused reader came from, or `/polls` from its own
  address), since a magic link lands on `/`.
- **The ballot is [`StarLoop`](src/components/StarLoop.tsx)**: four options,
  three voters, eighteen seconds round. Like the intro, every frame is a
  function of `T` advanced by `requestAnimationFrame`, drawn on a fixed
  1280×600 stage scaled to its box; it stops while out of sight, and under
  reduced motion it is one still frame of a filled-in ballot. Decorative
  (`aria-hidden`): the sentence under it says what it shows.
- **The explainers are five pages** — `/star` (*What is STAR?*, ending on the
  tie-break rules), `/choices` (*All choices*), `/variants` (*Poll
  variants*), `/why-star`, `/features` — in
  [`pages/Learn.tsx`](src/pages/Learn.tsx), one lazy chunk. `/star` and
  `/why-star` are drawn as the results page is, a heading over each card, and
  work an example election through emoji tables computed from its ratings.
  `?section=` opens a page at one card.
- **`/choices` is a list of folded sections**, one per question the ballots
  can answer, because no section builds on another and the page is long.
  Each heading carries an icon and the algorithms the choice runs on as tags
  (`badgeColor.algorithm`), visible while folded. Every section starts
  folded except the one `?section=` names, which the result's modals use;
  that one opens already expanded. Every section is a choice the app
  counts. Each ends on **See an example** (right-aligned), which
  opens the finished sample poll as though the question had asked for that
  choice (`exampleFor`): the calendar question for the consensus, since it
  did ask for the consensus time; the film question for the best option;
  the snack question for the assignment; and for the rest a question recast
  as that kind under an id of its own (`sampleResultAs`, e.g.
  `sample-result-movie-as-multiple-winners`): the snack question for
  fractional winners, which reads best as a split of one shared order, and
  the film question for the others, consensus winners and group formation
  included.
  `samplePoll.ts` answers each from the same recording with `kind` and
  `kind_result` swapped for the result its *More results* modal records.
  Beside it, **Try it out** (`TryItButton`) opens the create form with its
  first question on that choice (`tryPath`: `#/new?choice=…`, or
  `?variant=…` on `/variants`). The form reads both as defaults for a blank
  first question (`startingQuestion`), ignores a value it does not offer, and
  moves the choice rather than dropping a variant the choice cannot take.
  The page restates `/star`'s ballots above the sections, since its readers
  mostly arrive from a result's modal.
- **`/choices` opens on *Which choice do I need?*** ([`ChoiceGuide`](src/components/ChoiceGuide.tsx)),
  above the sections: the questions of `CHOICE_GUIDE`
  ([`lib/choiceGuide.ts`](src/lib/choiceGuide.ts)) one at a time, ending on
  the choice with *Read about it* (opens and scrolls to its section), *See an
  example* and *Try it out*. An answered question stays on screen as its
  question and answer, and pressing it asks it again; that is the trail, with
  no breadcrumb. *See the whole decision tree* unfolds the same questions as
  an indented outline, each answer under its question and ending on the next
  question or a choice (which opens its section). It is not a drawn
  flowchart because the answers are sentences and the tree does not fit a
  phone; an outline indented about 22px a level does. `choiceGuide.test.ts` checks every choice is reachable
  exactly once, so a new choice must be given a place in the tree.
- **`/variants` is folded the same way** (`useOpenSections` and `Sections`
  are shared), one section per variant, tagged with the choices it works
  with rather than algorithms. Its examples are the calendar question and
  the two variant examples recorded on the finished sample poll (see [The
  sample poll](#the-sample-poll)).
- **Old addresses redirect**: `/ties` and `/extensions` to
  `/star?section=ties` and `/choices`; `/choices?section=` of the sections
  that became variants to `/variants`, and `option-ranking` to
  `multiple-winners` (`MOVED_SECTIONS`). *App features* links the install
  guide.

## The donate page

`#/donate` asks readers to give to Khan Academy rather than to the site. It is
public and reached from the home page.

**The button goes to an Every.org fundraiser** (`EVERY_ORG` in
[`lib/donate.ts`](src/lib/donate.ts)), because a fundraiser can report what it
has raised and from how many people. The page reads that once, from
`GET partners.every.org/v0.2/nonprofit/<slug>/fundraiser/<slug>/raised` with
the *publishable* key. `raised` and `goalAmount` come back as strings, in
cents. The goal is a bar; where `goalType` is `AUTOMATIC` it is a moving
"smart milestone", so the page calls it the next milestone. With no
fundraiser or key, the button gives to the charity directly and no count is
drawn; a count that fails is left out. Everything in `EVERY_ORG` is public, so
it is in source rather than `.env`. The browser suite answers the API itself
(`e2e/fixtures.ts`).

The logo is `public/khan-academy.png` (192px, from Every.org's `logoUrl`), kept
locally and drawn as a rounded tile because it is opaque white. Changing the
charity means changing that file, the page's name and description, and
`EVERY_ORG`.

**The tax note was checked; check it again before changing it.** From 2026 a
US taxpayer who does not itemize can deduct up to $1,000 of *cash* gifts to
charity ($2,000 jointly), excluding gifts to donor-advised funds. Every.org is
a 501(c)(3) public charity, and an ordinary donation through it is a
contribution to Every.org (only its optional DAF accounts are a DAF). So a
card, bank, PayPal or Venmo gift counts; stock, crypto or a DAF gift does not.
The note says the first half and leaves the rest to the word "cash". If
Every.org's terms or the rule change, this note becomes untrue.

## The contact page

`#/contact` is a reply address and a message, under a note linking GitHub's
new-issue form and the owner's address. Public, reached from the home page.

**A message is a row and an email, and nothing in the app reads it back.**
`send_contact_message` emails it to the owner (`send_contact_email`, with the
sender's address as Reply-To) and stores it in `contact_messages`, which has
RLS on, no policies and no grants. Read it from the dashboard:

```sql
select created_at, email, message from contact_messages order by created_at desc;
```

**`anon` may call it** — the one non-`open_poll_*` poll-app function `anon` holds —
because the reader most likely to hit a bug is a voter holding a link. The
bounds are in the function: the lengths in `limits.ts`, the address shape
`invited_voters_email_ck` uses, five messages a day per session, and ten an
hour from everybody together. The last is the only bound on a caller with no
session, and is low so a script cannot use up the Resend key every poll email
shares. The address is filled in from the account where there is one. The
email is best-effort; the table is the record. `45_contact_messages` covers it.

## Triptych's tables

`triptych_scores`, `triptych_submit_score` and `triptych_score_summary` are
**not part of this app**. They belong to
[Triptych](https://github.com/RobertPakko/triptych), a daily art-guessing game
that borrows this Supabase project instead of having its own. Nothing here
reads them and they reference no poll table, so they can be ignored when
working on polls — and must not be dropped by a cleanup that finds them
unused. The table has RLS on, no policies and no grants; `anon` calls both
functions. `69_triptych_scores` covers them.

**A game is recorded two ways.** `score` counts exactly right answers (0 to
10), and `close` flags the rounds whose movement guess was a near miss, worth
half a point each. The summary carries both: `scores` by whole answers and
`half_points` by total half points (0 to 20). Cached copies of an older
Triptych client read only `scores` and submit without `p_close`, so keep the
one, and the other's default. Triptych deploys on its own, so a change its
client needs must be live here first.

## Link previews

Chat apps draw a card from the Open Graph tags in [`index.html`](index.html):
the title, the byline *Better group decisions*, and `public/og-image.png` as
a `summary_large_image` card. The crawler runs no JavaScript.

**The image is 1200×630, not the square logo.** Reddit, Discord, Facebook and
X draw a wide banner whatever the card type says, and crop a square to a
zoomed band through its middle. It is opaque (some clients composite
transparency onto black) and keeps everything inside the middle 1000×500,
which no client trims. It is the logo itself (`favicon.svg`) beside the
name and byline, on the sign-in email's lavender and in its text colours, so
a shared link and an email look like one app. It is drawn from
[`scripts/og-image.html`](scripts/og-image.html) by
`node scripts/og-image.mjs`; redraw it if the logo or the byline changes.
**Draw it on Windows**: the text is Segoe UI, and elsewhere it falls back to
another face.

**Every poll link gets the same card**: the part after `#` never leaves the
browser, so GitHub Pages serves one `index.html` for every poll. A card per
poll would need the id in the path and a server answering it.

**There is no `og:url`**: it would be the app root with the fragment gone, so
Facebook would group and link every poll share to the poll list.

Crawlers cache; Facebook's for weeks. Use [Facebook's Sharing
Debugger](https://developers.facebook.com/tools/debug/) to refresh it. A post
already made keeps the card it was given. A changed image gets past every
cache at once under a new address: bump the `?v=` on `og:image` in
`index.html`.

## Push notifications

Push sends the same moments as email — being invited, voting opening, the
results, a reminder — on a second channel, and it is the only channel that
reaches an open poll's voters who gave no address. The database half is in
the baseline,
[`supabase/functions/send-push`](supabase/functions/send-push) is the sending
half, [`src/lib/push.ts`](src/lib/push.ts) the browser's, and `push` /
`notificationclick` at the foot of [`public/sw.js`](public/sw.js) the part
that runs while the app is closed. Setup is [step 5](#5-push-notifications).

**No new rules about who is told.** Every push goes to exactly the people the
matching email goes to, from the same `poll_email_audience` /
`poll_results_audience`, called from the same triggers, so *nobody is told
what they just did* and the once-only claims hold on both channels.
`poll_push_targets` is what the suite asks.

**A browser reaches the database one of two ways:**

- **Bound to an account** (`push_subscriptions`, via
  `save_push_subscription`), by turning on the push switch in the gear menu.
  It hears every poll the account is in while the account wants push. An
  endpoint belongs to one account at a time, and **signing out forgets it**
  (`forgetAccountPush`, before the session goes), so a shared browser does not
  buzz with the last person's polls.
- **Watching one open poll** (`poll_push_watches`, via `open_poll_watch`), for
  a reader who is **not signed in** and has turned on the gear menu's link
  switch (`LinkPushSwitch`, a flag in `localStorage`). The page files a watch
  on every open poll they vote in or confirm — at the time, or the next time
  an earlier-answered poll is opened. Turning the switch off takes back every
  watch this browser filed (`disableLinkPush`), which is why the local mirror
  keeps each poll id. The creator's own poll files none, and a signed-in
  reader files none (their account is in the audience through their ballot;
  see [below](#open-polls-you-answered-while-signed-in)). One watch per group
  covers opening and results.

**A watch records nothing about who asked** — no voter key, account, name or
timestamp, since a watch made in the same second as a ballot would join the
two. It is filed against the group's first question and **deleted when the
results are announced** (or the poll closes with nothing to announce), so no
endpoint keeps a record of the polls a browser was in. The local mirror is
dropped then too. Because a watch has no address, `poll_push_targets` leaves
out the actor by dropping their own *browser* where it is bound to their
account.

**Settings are an account's.** `notification_settings` holds `email` and
`push` flags; no row means both on. An address with no account is always
emailed (the invitation is its only way to hear of the poll). Watches ignore
account settings — a watch is its own explicit ask.

**Push is one switch, about the device in the reader's hand** (`PushSwitch`).
It is on when the account's push is on *and* this device is bound. Turning it
on asks permission, binds this device and turns the account's push on (which
is also how a second device is added); turning it off turns the account's push
off everywhere. Devices stay bound, so turning it back on anywhere restores
them all. Where this device cannot take push, it is disabled with one line
saying why.

**The database decides, the function encrypts.** A push must be encrypted to
each browser's key (RFC 8291) and signed with the VAPID key (RFC 8292), which
pgcrypto cannot do. `send_push` hands the message and every target to the
Edge Function in one `pg_net` request; the function checks the shared secret,
encrypts, sends, and reports endpoints that answered 404/410 to
`forget_push_endpoints` (callable only by `service_role`). It reads no tables
and makes no decisions. It is written against WebCrypto, which also lets it be
tested under vitest.

**An endpoint is checked twice against the four push services** (Google,
Mozilla, Apple, Microsoft) — `push_subscription_valid` on the way in,
`isPushEndpoint` before the `fetch` — since it arrives from any browser and
would otherwise make the function POST anywhere.

**What a notification says** (`push_message`): the poll's title as the title,
one sentence for the moment. Its `tag` is the poll, so a second notification
replaces the first. Tapping it opens the poll, in an existing app window
without a reload where there is one (`useNotificationRoutes`).

**The tap also leaves a note**, because an iPhone launching the installed app
from a notification opens the start page regardless, and a backgrounded
window can resume without the posted message. `notificationclick` writes the
poll's hash into its own cache (`star-voting-open`, spared by the version
sweep); the app reads and deletes it on start and on returning to the
foreground. It expires after two minutes and is acted on once.

**Asking is always a press.** Nothing asks for permission on its own; the
gear menu is the one place that can. Elsewhere the app only says it can
notify (the gear menu's own lines).

**iPhone and iPad need the app installed first**: Safari gives push only to a
Home Screen app opened from there. In a Safari tab `pushState` is
`needs-install`, the switch is disabled with a line saying so, and *See
how* links to [`InstallGuide`](src/pages/InstallGuide.tsx) at `#/app` — public,
opened on the reader's own device type, linked from *App features*. The installed app
has its own storage, so a reader signs in again inside it, with a code (a link
opens Safari); the guide says so.

**The icon's badge counts polls with unread news**, derived rather than
stored: notifications are tagged by poll, so the count of notifications still
showing is the count of such polls. The service worker sets it whenever that
changes (`updateBadge`); opening a poll closes its notifications
([`lib/badge.ts`](src/lib/badge.ts)), on any question and again on returning
to the foreground. Shown by desktop Chromium and installed iPhone apps;
Android ignores the number.

Not done:

- **Delivery while a desktop browser is closed.** Phones have no such limit.
- **Following a rotated endpoint on a watch.** An account's device is
  re-saved on every app open (`refreshAccountPush`); a watch is dropped the
  first time its old endpoint is refused. There is no
  `pushsubscriptionchange` handler, since the worker holds no account.
- **Retries.** Best-effort, sent once.

### Open polls you answered while signed in

**An account that answers an open poll is in its audience.** A share-link
ballot or confirmation cast signed in carries the account (see [An open
ballot cast signed in follows the
account](#an-open-ballot-cast-signed-in-follows-the-account)), and
`poll_email_audience` reads those accounts through `poll_answering_accounts`,
over every question in the group. They are emailed and pushed about the poll
opening and its results exactly as an invitee is, under their own settings,
minus whoever acted — and told again if the poll is reopened and finishes a
second time. Nothing is filed by the browser.

**The switches are a menu.** `NotificationSwitches` — *Email notifications*
and *Push notifications* — is a popover off the gear in the header (`Layout`),
reading the account's settings only when opened. `/settings` holds the same
component for the email footer's link; nothing in the app links to it.
A push switch that cannot be turned on is disabled with one line and *See
how*, linking to the install guide. `Layout` closes the menu on any route
change.

**One banner, under a poll** (`Banners.tsx`): *Interested in this app?*,
pointing at the home page, under the card after confirming the options and
under *your vote is in* — the moments a reader is waiting on others. It is
drawn only in a browser that has never opened the home page
([`lib/homeVisit.ts`](src/lib/homeVisit.ts), written by `Home`): somebody
who came in by a link they were sent. Installing and push are not advertised
in passing; the home page and the gear menu say both. **The × closes it for
now; *Don't show again* (or a visit home) for good**, in this browser. Never
on the sample, which is reached from the home page.

**Under a poll the reader removed from their list**, a notice comes first:
the poll will not notify them, with a way to put it back. It has no *Don't
show again* — it is a fact about this poll. See [Removing a poll from your
list](#removing-a-poll-from-your-list).

## Signing in

Email, with no passwords and no providers — or no account at all; see [Polls
made without an account](#polls-made-without-an-account). The reader chooses
what arrives before it is sent:

- **A link** (the default): one tap and they are signed in.
- **A code**, typed back into the window that asked.

The code exists because a link depends on the tap landing back in *this*
window, and two ordinary situations break that: an email client opening links
in its own webview, and an installed copy of the app, which has separate
storage. Neither is detectable, so the choice is offered. `verifyOtp` returns
the session on the same request, in the same window.

**The choice is remembered per browser** (`star-voting:sign-in-method` in
`src/lib/signInMethod.ts`): whether a tap comes back is a fact about this
device and email client, and it is needed before there is a session.

### How the choice reaches the mailer

Supabase renders **one** template for both, the *Magic Link* template, and
`signInWithOtp` has no argument to choose between them; a link and a code are
both minted every time. The template decides which to show, and the one part
of the request that reaches it is the redirect address (`{{ .RedirectTo }}`).
So `redirectFor` in `src/lib/AuthProvider.tsx` appends `?method=code` on the
code path, and the template branches on exactly that. The marker is
`CODE_METHOD_MARKER`; it must match the string in the dashboard template.

Go templates have `eq` and no substring test, so **every origin the app is
served from is a term of its own** in the template's `or`.

### Why the marker goes missing, and why it goes missing quietly

On the code path nothing is tapped, but the redirect address must still be
**accepted**, by
[`IsRedirectURLValid`](https://github.com/supabase/auth/blob/master/internal/utilities/request.go):
its scheme and host match the Site URL's, or it matches a pattern on the
allowed redirect list. Production matches the Site URL; **`localhost` gets in
only through the `http://localhost:5173/**` entry**.

A refused address is silent. `GetReferrer` falls back to the request's
`Referer` (the app root, without the marker) and then the Site URL, so
`{{ .RedirectTo }}` becomes the page the reader was on, the template's `eq`
fails, and everybody gets a link.

**To diagnose**, put this at the top of the Magic Link template and send
yourself a code:

```html
<p>RedirectTo: [{{ .RedirectTo }}] &mdash; Token: [{{ .Token }}]</p>
```

The Site URL or app root means the address was refused (missing list entry);
the right address with the branch not taken means the `eq` term does not
match it exactly; the literal text `{{ .RedirectTo }}` means the variable is
not being rendered.

### The Magic Link template

Paste this into **Authentication → Email Templates → Magic Link**. Add a term
to the `or` for every origin the app is served from.

```html
<!doctype html>
<html>
  <body style="margin:0; padding:0; background-color:#f2eefc; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background-color:#f2eefc; padding:32px 16px;">
      <tr>
        <td align="center">
          <table role="presentation" width="480" cellpadding="0" cellspacing="0" style="max-width:480px; width:100%; background-color:#ffffff; border-radius:16px; overflow:hidden; box-shadow:0 4px 24px rgba(126,20,255,0.12);">

            <!-- Header -->
            <tr>
              <td align="center" style="background-color:#ffffff; padding:40px 24px 24px; border-bottom:1px solid #f0edf7;">
                <img src="https://choicelab.app/logo.png" width="72" height="72" alt="ChoiceLab"
                     style="display:block; width:72px; height:72px; border-radius:16px;">
                <div style="margin-top:16px; font-size:20px; font-weight:700; color:#1a1523; letter-spacing:0.2px;">
                  ChoiceLab
                </div>
              </td>
            </tr>

            <!-- Body -->
            <tr>
              <td style="padding:36px 32px 28px;">
{{ if or (eq .RedirectTo "https://choicelab.app/?method=code") (eq .RedirectTo "http://localhost:5173/?method=code") }}
                <h1 style="margin:0 0 12px; font-size:22px; line-height:1.3; color:#1a1523; font-weight:700;">
                  Your sign-in code
                </h1>
                <p style="margin:0 0 28px; font-size:15px; line-height:1.6; color:#5b5468;">
                  Type this code into the window you asked for it in
                </p>

                <div style="margin:0 auto; padding:18px 24px; background-color:#f7f4fe; border:1px solid #ece5fd; border-radius:12px; text-align:center; font-size:34px; font-weight:700; letter-spacing:9px; color:#1a1523; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;">
                  {{ .Token }}
                </div>

                <p style="margin:28px 0 0; font-size:13px; line-height:1.6; color:#9691a3;">
                  The code expires in an hour, and works once. If you did not
                  ask to sign in, you can ignore this email.
                </p>
{{ else }}
                <h1 style="margin:0 0 12px; font-size:22px; line-height:1.3; color:#1a1523; font-weight:700;">
                  Your sign-in link
                </h1>
                <p style="margin:0 0 28px; font-size:15px; line-height:1.6; color:#5b5468;">
                  Tap the button below to sign in
                </p>

                <table role="presentation" cellpadding="0" cellspacing="0" style="margin:0 auto;">
                  <tr>
                    <td align="center" style="border-radius:10px; background:linear-gradient(135deg,#7e14ff,#47bfff); background-color:#7e14ff;">
                      <a href="{{ .ConfirmationURL }}"
                         style="display:inline-block; padding:14px 36px; font-size:16px; font-weight:600; color:#ffffff; text-decoration:none; border-radius:10px;">
                        Sign in &rarr;
                      </a>
                    </td>
                  </tr>
                </table>

                <p style="margin:28px 0 0; font-size:13px; line-height:1.6; color:#9691a3;">
                  Button not working? Paste this link into your browser:<br>
                  <a href="{{ .ConfirmationURL }}" style="color:#7e14ff; word-break:break-all;">{{ .ConfirmationURL }}</a>
                </p>
{{ end }}
              </td>
            </tr>

            <!-- Footer -->
            <tr>
              <td style="padding:20px 32px 28px; border-top:1px solid #f0edf7;">
                <p style="margin:0; font-size:12px; line-height:1.6; color:#b3aec0; text-align:center;">
                  Sent by ChoiceLab.app
                </p>
              </td>
            </tr>

          </table>
        </td>
      </tr>
    </table>
  </body>
</html>
```

**Check both halves after pasting it** by signing in each way once. A template
whose branch never matches is not an error anywhere: it sends a link to a
reader looking at a code screen.

### Polls made without an account

**Continue without an account** is Supabase's anonymous sign-in: a real
session and `auth.users` row with no email. The reader gets their own poll
list and can make and run open polls — close, reopen, edit options, delete —
because every creator rule is `created_by = auth.uid()`. The app marks the
differences: the home page's tile says **Sign in** (`/sign-in`, where the
sign-in screen is reachable with a session), the poll list says
the polls live in this browser, and the create form shows invite polls
disabled with the reason. `anonymous` in `useAuth` is how a component asks.

**Signing in brings the polls along.** Before the sign-in email goes out, the
browser takes out a ticket while it can still prove it is the anonymous
account (`begin_account_carry_over`); the first tab to see the account's
session redeems it (`finish_account_carry_over`), moving the polls it made,
its link ballots and confirmations (except in a poll the account had already
answered, where the account's ballot stands), and its removed polls. The
ticket is random, held only in this browser's `localStorage`, single-use and
good for a day, so a link opened in another browser cannot redeem it. See
[`lib/carryOver.ts`](src/lib/carryOver.ts).

**Losing the session is losing the polls** — there is no address to send a
way back to. The polls keep running and are purged at six months. The line on
the poll list says this up front.

**An anonymous account nobody is using is deleted**, nightly, by
`purge_stale_anonymous_accounts` (pg_cron, `purge-stale-anonymous-accounts`):
older than the retention window, and with no poll, link ballot or
confirmation to its name, so deleting it loses nothing. A browser still
holding that session finds itself signed out.

#### What an anonymous session can reach

An anonymous session holds the `authenticated` role with an **empty email
claim** (`"email": ""`). At each door:

- **Tables.** `polls`, `candidates` and `ballots` are read by `created_by`,
  the invite list, or `voter_id`, so an anonymous account reaches only its own
  polls. `invited_voters` is read where `email` matches the claim, which an
  empty claim would match against a blank address, so the table carries
  `invited_voters_email_ck` and no blank address can exist however a row
  arrives. Every other table has RLS on with no policies and no grants,
  including `account_carry_overs`.
- **Functions.** Every poll function decides creator by `uid` and invitee by
  email claim, so an anonymous account is creator of its own polls and invitee
  of none. `poll_page` returns `unreadable` for an invite poll, which the
  route turns into the sign-in screen with the poll remembered.
- **Email is the one real hole.** An anonymous account costs nobody an inbox,
  so letting it make an invite poll would let anyone send mail from this
  domain. `guard_anonymous_polls`, a trigger on `polls`, refuses one by every
  path, and caps an anonymous account at twenty polls a day (a group counts
  once). That bounds one session; Supabase's rate limit bounds a script
  minting sessions (setup step 7). `guard_invitee_changes` already refuses an
  invite list on an open poll.
- **`polls.created_by_email` is null** for an anonymous creator, so the email
  audience never tries to write to an empty address.
- **Push.** Devices are chosen by address, so an anonymous account uses the
  link switch and files watches. Watches ignore account settings, so removing
  a poll from an anonymous list does not silence a watch already filed — the
  one place the removed-poll notice promises slightly more than it delivers.
- **Default privileges.** `anon` and `authenticated` hold `TRUNCATE`,
  `TRIGGER`, `REFERENCES` and `MAINTAIN` from Supabase's defaults; none is
  reachable through the Data API.

`mark_votes_after_reveal` ignores the carry-over's ballot updates, which move
a ballot without being a vote. `41_polls_without_an_account` covers what the
suite can see.

## Behaviour worth preserving

These are decisions, not accidents. Changing one changes a promise the app
makes to the people voting.

### A poll is frozen once anybody answers

Each poll has five settings — who can vote, whether its results are shown
while it takes votes, whether respondents are shown, whether ballots are
published, and where the options come from — besides its title, description
and questions. All of it is a promise to the people answering, so **it can
change until the first ballot or confirmation, in any question of the poll,
and is frozen from then on**. A closed poll is frozen too. After that only the
option list moves (see [The creator can correct the options until the poll
closes](#the-creator-can-correct-the-options-until-the-poll-closes)), and
what a question asks for (see [Changing the choice after the first
answer](#changing-the-choice-after-the-first-answer)).
`authenticated` has no `UPDATE` grant on `polls`; everything that moves moves
through a `SECURITY DEFINER` function with its own rules (`update_poll`,
`close_poll`, `reopen_poll`, `finalize_options`, `creator_edit_options`, …).

**Edit poll** in `CreatorControls` opens the create form on the poll
(`#/new?edit=<id>`), filled in as a duplicate is, and saving rewrites the poll
in place (`update_poll`). It takes the place of **Duplicate** while the poll
can change, since a copy of a poll nobody has answered buys nothing; from the
first answer Duplicate is back. (Both show in a poll's last month, when
`RetentionNote` asks for a duplicate.) Everything the form sets can change:
the title and description, the invite list, the settings, and the questions
with their choices, variants and options. `poll_page` tells the creator
whether the poll can still be edited (`editable`, from `poll_editable`), and
the form asks the same before filling itself in.
`71_edit_until_answered` covers the function.

- **Questions are slots by position.** The first question's row is never
  removed or moved: its id is the poll's link, the row the list shows, and
  where the lock, the announcements, the reminder and archiving are filed.
  An edit rewrites each kept row's content in place (its options are
  replaced), adds rows at the end, and deletes rows past the last, whose
  readers are told the question has gone. So removing question 2 of 3 moves
  question 3 into question 2's row; a link to the old question 3 is dead.
  One question left is a poll again, not a group of one.
- **Creation's rules, again.** `update_poll` applies every check
  `create_poll` and `create_poll_group` apply, through the same helpers
  (`validate_poll_row`, `insert_poll_options`, `insert_carried_weights`,
  `apply_invitee_names`), and is refused whole if any fails.
- **Only people newly on the invite list are emailed**, by the first
  question's insert, as at creation; a question added gets the list without
  a second email. **Becoming open removes the list**: the people on it still
  hold the link. **Names are given again whole** each edit, since the form
  asks *Assign names to voters?* each time, as on *Create poll*.
- **A question added takes the poll's dates and stage**: its `created_at`
  is the first question's, so the poll has one retention date, and on a
  poll already open for voting it is open too, held to two options.
- **Stopping collecting opens the poll for voting** on the options listed
  and tells voters as *Open poll* does (`notify_poll_opened`).
- **A time poll's dates stay where they are**: an edit does not carry them
  forward or ask for a first day, as a duplicate does.
- **No guard against the race.** A ballot cast at the moment of an edit is
  cast under whichever version the lock gives it, without the voter being
  shown the change. The window is the creator editing as the very first
  answer arrives, and it was judged not worth a check on every submit.

**A blank create form starts from the last poll's settings** — who can vote,
the *Configuration* switches — kept per browser in
[`lib/pollDefaults.ts`](src/lib/pollDefaults.ts) and saved only when a poll is
made, so an abandoned form changes nothing. A duplicate is filled from its
source instead.

**`PollTags`** (`src/components/PollTags.tsx`) shows three of the four —
always both states, always in the same order and words — on the list, the
poll page and the public page. An absent tag carries no meaning anybody reads.
**Where the options came from is not shown**: it matters only while the poll
is collecting, and then the state badge (*Collecting options*) and the card
itself say so.

**Every state has its own colour**, from `src/lib/badgeColors.ts`, which holds
every badge colour in the app (badges from different files land side by side,
so choosing at the call site is how two meanings end up one colour). Add a key
there before adding a badge.

**A badge holding somebody's own words keeps their case.** Mantine letters a
badge in bold capitals, which suits the app's fixed labels (*Open link*, *In
progress*) and nothing a person typed: a question, a voter's name or address,
or the winning option in capitals is hard to read and is not what was written.
Those badges spread `typedBadge` (`src/lib/badgeText.ts`), which also draws
them at 14px rather than a badge's 11px, too small for lower case; the app's
own labels are left as Mantine draws them.

The wording is deliberately not symmetrical: respondents are **shown** or
**hidden** (hidden lists nobody), ballots are **published** or **private**.
An anonymous ballot is the combination respondents hidden + ballots
published. Change these strings in `PollTags` alone, including the count
badge's turnout wording.

### The poll's high-level details

**One poll looks like one thing wherever it is read.** The list card, the
poll page and the public page all render `PollHeading`
(`src/components/PollHeading.tsx`), in this order:

1. the **title**, with the state badge beside it;
2. the **description**, if any;
3. **who created it** — *Created by you* or their email;
4. the badges: **the count**, then invite only/open link, respondents
   shown/hidden, ballots published/private.

The description is the creator's words and belongs with the title. The three
settings run in the order `CreatePoll` asks them. The count is first because
it is the one that moves and the one a reader scans for. `compact` is the list
card's size.

**The public page omits who created the poll.** Every email address the app
displays is shown only to people already in that poll; a share link goes
anywhere, so `open_poll_view()` does not return the creator's address at all.
(An open poll's roster shows names voters typed, not addresses.) It does show
the winner in the badge.

**The state badge says** *Collecting options*, *In progress*, *Closed*, or
**the option that won** — with no *Winner:* prefix. The three finished
outcomes are distinct:

| Badge | Means |
| --- | --- |
| the option's name | STAR elected it |
| *Tie* | the election ran and settled nothing — see [Tie-breaks](#tie-breaks) |
| *Results ready* | finished, and this screen has no winner to name |

*Results ready* is a real state, never a loading state: it is what a poll of
several questions reads, and what a failed read leaves. It must never read as
*Tied*, which is why the answer travels as `winner_name` *and*
`winner_settled`. Every state the badge can draw is decided by the read that
drew the page (`list_polls`, `poll_status`, `open_poll_view` all carry the
winner columns), so nothing waits.

**A poll of several questions reads *Results ready* on every screen.** It has
one winner per question and none for the poll; each question's winner is in
the green banner over its tally. `PollStateBadge` decides this from `inGroup`
rather than trusting callers, because `list_polls` hands a group's card its
first question's `winner_name` like any other row.

**The badge and the title share a row, sixty/forty**, in a `Flex` that never
wraps: the title's basis is 60%, and only the badge carrying the poll's own
text (a winner's name) has `maw="40%"`. The app's own fixed labels keep their
width. Past that ceiling it is the title that wraps.

Row decisions:

- **No badge in the row carries approval.** Both states of each setting are
  the creator's choice, so each pair is one hue family. Approval colours
  (`done`, `outstanding`) are for progress.
- **The count stays after the poll closes.** While collecting options it
  counts confirmations instead (turnout is zero until there is a ballot).
- **Nothing in the row is about the reader** (no "vote pending").

The count is on every screen, before the reader votes too; see [Whether
respondents are shown](#whether-respondents-are-shown).

**The winner is a column, and `list_polls()` reads it**; nothing on the list
runs an election. See [The winner is kept with the
poll](#the-winner-is-kept-with-the-poll).

`winner_settled` and every other field a migration adds are required in
`rpcSchemas.ts` once landed; see the header of that file for the pattern.

**Ten polls to a page, taken in the database.** `list_polls(p_limit,
p_offset, p_removed)` returns the page and the total in one round trip. The
page is taken *before* the per-poll aggregates run (the invited, voted and
option counts, and the group-wide `bool_and`s), so only ten polls pay for
them; the total is a count over everything visible. **`polls.created_by` is
indexed** — Postgres does not index foreign keys, and without it the "mine"
half of the visibility test scanned every user's polls.

**Asking past the end lands on the last page**, clamped in the database, and
the browser derives its page count from the same total. **Ordering is
`created_at desc, id desc`**: offset paging needs a total order, and in the
suite every poll a case creates shares a `created_at`
(`20_paging_the_poll_list`). **Both arguments are required**; a default page
size would be a second copy of `PAGE_SIZE`.

### Option descriptions

An option can carry an optional description: a caveat, some detail, a link.

**Every screen has the same `+` and `−`** (`DescriptionToggle`, beside each
option's `×`), on the create form and in `CollectOptions` alike. Where a row
starts:

- **A create-form row starts closed**, since the form lays out many rows.
- **A new option in `CollectOptions` starts open** (one option at a time).
- **An option opened by its pencil starts as it is**: with its description if
  it has one.

A field the `+` just showed takes focus; one that arrives with its row does
not. The field is indented under its option with an elbow drawn to it
(`DescriptionField.module.css`), opens two rows tall and grows, and its
placeholder names its option (*Option 2 description*).

Rules:

- **Descriptions pair with options by position** (a second array to
  `create_poll`), so dropping a blank option must drop its description slot
  too. `CreatePoll` filters the pairs and `create_poll` aggregates both
  columns in one pass; neither filters one array alone.
- **Hidden means gone**: collapsing the field discards its text, and "no
  description" is `null`, so a poll never carries a description its creator
  cannot see.
- **They belong to the ballot.** Both ballots show them under the option's
  name. Every result that names an option (the score round, and each other
  choice's card and modal) shows one dimmed mark beside options that have
  one, opening a popover (a tooltip cannot be opened on a phone): `OptionNote`.
  `poll_tally` carries the text for the score round; elsewhere it comes from
  the option list the page already holds, which `Results` hands down through
  `OptionDescriptions`, so no count carries it. The ballot grid does not.
- **URLs become links**: `OptionDescription` turns `http(s)://` and `www.`
  runs into anchors as React elements, never parsed HTML, so a description
  cannot produce a `javascript:` link.

**An option name may be 150 characters and its description 900.** The bound
exists because the suggestion path lets a whole group write to `candidates`.
`insert_option` is the one place both are applied; `src/lib/limits.ts`
carries the same numbers for the form.

Duplicating a poll copies the descriptions.

### Who can vote

|  | **Invited people** | **Anyone with the link** |
| --- | --- | --- |
| Access | Email addresses on the invite list | An unguessable link — the poll's id |
| Voter signs in | Yes | No — but may, and then their ballot follows them between devices |
| Results unlock | When everyone invited has voted, or the creator closes the poll | Only when the creator closes the poll |
| One vote each | Enforced — one ballot per account | **Not** enforced |

**A creator not on their own invite list is not a voter.** While the poll
takes votes their page draws `NotVoting` (`PollDetail`) where the ballot would
be: a line saying so, how to add themselves, and the options read-only.

An open poll cannot tell its voters apart: one person can vote again from
another browser or after clearing site data. The random key in
`localStorage` (`src/lib/voterKey.ts`) stops accidental double-submits and is
not a guard. Open polls are for picking a movie; invite polls for anything
where the outcome matters. Results stay hidden until they unlock in both
modes. What an open question does bound is how many ballots it takes; see
[The option ceiling, and what the tally
costs](#the-option-ceiling-and-what-the-tally-costs).

### An open ballot cast signed in follows the account

A share-link ballot or confirmation cast while signed in records the account
(`ballots.account_id`, `option_confirmations.account_id`), and every
`open_poll_*` function finds a reader's ballot by it. So another device is
told the vote is in, can change it, sees the strip's ticks, and has the poll
on its list (see [Open polls you have
answered](#open-polls-you-have-answered)).

**Who "you" are on an open poll**, defined once in `open_ballot_of` and
`open_confirmation_of`:

- **Signed in:** the ballot carrying your account; failing that, the ballot
  this browser's key cast while nobody was signed in. A key another *account*
  voted with reaches nothing, so the next person on a shared browser casts
  their own ballot (without the key, since a key cannot be on two ballots in
  one question).
- **Signed out:** the ballot this browser's key cast, including one cast
  signed in.

**Nothing is claimed after the fact**: a ballot cast signed out stays
unlinked even when changed after signing in. A ballot carries an account if
and only if it was cast by one.

**A separate column rather than `voter_id`**, because `voter_id` means *an
invitee's ballot* everywhere — rosters and sheets join it to `auth.users` for
an address, `ballots_select_own` grants on it, and `statusFromOpenView`
relies on open ballots not carrying it. `account_id` is read only by the
open-poll functions and `poll_group`, never returned, and a check constraint
says a row carries one or the other.

**The strip's ticks come from the server for a signed-in reader**
(`open_poll_group` carries `voted` and `confirmed` per question; `poll_group`
counts the account's link ballots for the creator's page). Signed out, the
browser's own record stands in. `useQuestionMarks`
([`questionMarks.ts`](src/lib/questionMarks.ts)) shows a mark where either
says so, and each single-question read corrects both.

**Edit vote re-reads the ballot when signed in**, since another device may
have changed it and a changed vote announces nothing.

**Cost**: a ballot cast signed in is stored with an account on it, so it is
no longer as anonymous as one cast signed out (see [Whether ballots are
published](#whether-ballots-are-published)).

`39_an_open_ballot_follows_the_account` covers this. Cases (and
`scripts/sample-poll.sql`) that stand in several strangers call
`tests.sign_out()` first, since one signed-in account has one ballot per
question.

### A poll's link is its id

**One address, `#/<id>`, for every poll and every reader.** There is no
separate share token: the id is from the same random generator, so a token
bought no entropy, and the creator could always see the id anyway. The set of
people who can reach an open poll is whoever holds the link.

**What this gives up**, plainly:

- **A leaked link cannot be replaced.** The id is a primary key referenced
  everywhere; the only answer is to duplicate the poll and lose its votes.
- **A primary key travels where a secret should not.** Poll emails already
  link to `#/<id>` (invite polls only). Anything that logs, exports or
  reports a poll id is handling an open poll's capability — think twice
  before adding one.

**The route decides what the reader may see** (`PollPage`):

1. **A sample id** renders `PublicPoll` for anybody; it is answered from a
   file and is not a uuid, so it must never reach the database. See [The
   sample poll](#the-sample-poll).
2. **Everything else asks `poll_page`**: `account` renders `PollDetail`,
   `open` renders `PublicPoll`, `unreadable` means the poll does not exist
   *or* is an invite poll this reader is not on — deliberately the same
   answer, so ids cannot be probed. See [One read opens a
   poll](#one-read-opens-a-poll).
3. **Refused and signed out**: the sign-in screen, with the destination
   stashed by `rememberDestination`, since the reader may be on the invite
   list. Signed in and refused, `PublicPoll` says the link is dead.

**The id is spelled short in URLs**: the uuid's sixteen bytes in base64url
are 22 characters instead of 36, with the same entropy. `polls.id` stays a
`uuid`, and every id the app holds, compares or keys storage by is canonical;
`src/lib/pollId.ts` is the only place the two meet (`pollPath` on the way out,
`pollIdFromParam` on the way in). Keying storage by the short form would
orphan every browser's voter keys. **`pollIdFromParam` accepts a full uuid
too, permanently**, since poll ids are in email bodies that do not expire.
Postgres has the same encoding in `short_poll_id`, so email links match. The
sample's ids are words, passed through untouched.

### Whether respondents are shown

- **Shown** — everyone in the poll sees who has responded, from the moment
  the poll exists: on an invite poll by address or by name (see [Showing an
  invite poll's voters by name](#showing-an-invite-polls-voters-by-name)),
  on an open poll by the names voters type.
- **Hidden** — only the number of votes, to everyone including the creator.

This controls *who responded*, never *how they voted*. **One setting decides,
with no second rule about when.** Watching a roster fill reveals arrival
order; the setting opts into that, and the place arrival order is kept away
from ballots is the published sheet's hash ordering (see [Whether ballots are
published](#whether-ballots-are-published)).

**A bare count leaks nothing**, so it is on every screen, before and after
voting. What a poll keeps from its voters is how it is *going*, and the
standings stay sealed until the results unlock.

**An invite poll's roster is a chip per person, drawn as `NameRoster` draws
an open poll's names**, and the chip's look is the person's standing, with no
word for it on screen: answered is light green, still owed an outline.
**Filled against outline carries it, not the hue**, since green and orange are
the pair red-green colour blindness confuses; the standing is also hidden
text on each chip. The chip's own × removes an invitee, for the creator, and
is not drawn once they cannot be removed.

**What the roster answers changes with the stage; who may read it does not.**
While collecting options, a chip means *Confirmed* or *Pending*; while
voting, *Voted* or *Pending*; after the poll has closed, **Did not vote**, an
outline in the closed colour (`badgeColor` in `badgeColors.ts`) — *Pending*
would be a reminder for a ballot nobody can now cast. The heading says
*Voters* throughout. `Respondents` reads `status.soliciting` for the stage.

**Turnout is stated in exactly one place on any screen**: the count badge in
the header. It counts confirmations while collecting and votes after, over
the same people. So the results do not restate turnout, no roster has a count
of its own, and **Confirm options** says what pressing it does rather than how
many have pressed it.

So the roster answers only *who*, and a poll that hides respondents renders
no roster card for anyone but its creator — for whom it is the invite list
they manage, shown without per-person status on a hidden poll (the card says
so).

### Showing an invite poll's voters by name

A roster of addresses hands every voter's address to every other voter, and
leaves anybody who does not know them all guessing which is whose. So an
invite poll that shows its voters asks, on **Create poll**, *Assign names to
voters?* ([`VoterNamesModal`](src/components/VoterNamesModal.tsx)): **Use
emails** makes the poll as it always was; **Use names**, enabled once every
invitee has one, gives each a name (`p_invitee_names` on `create_poll` and
`create_poll_group`). The switch on the form is *Show voters* because which
of the two it shows is not decided until then.

- **There is no setting**: a poll's voters are named exactly when its
  invitees carry names (`poll_names_voters`), which is all of them or none
  (`apply_invitee_names` refuses a partial list, and `invite_voter` refuses a
  later invitee without a name on a named poll and with one on any other).
  The browser asks the same question of the roster it holds.
- **The name is the poll's, not the question's**: `invited_voters.name` (the
  creator's) and `voter_name` (the invitee's own, which wins) are written on
  every question's row together, so one person has one name across the poll.
  That is also why a pending invitee has a name at all.
- **The invitee may rename themselves** until the poll finishes, from the
  name box on the ballot and on the confirmation, which starts from the
  poll's name for them (`seed` in `lib/voterName.ts`) and is sent through
  `set_voter_name` before the ballot or confirmation when it has changed.
  Names are unique within a poll, ignoring case
  (`validate_invitee_name`), since a roster of two Sams cannot say which has
  voted.
- **Only the creator is sent the addresses** of a named poll: `poll_invitees`
  nulls `email` for everybody else and marks the reader's own row
  (`is_you`). `Respondents` shows the creator both. A poll that shows
  addresses shows them to the group, as the creator chose.
- **Everything else that names an invite ballot goes through
  `ballot_voter_label`**: the published sheet and its CSV, the option
  assignment, and the order the sequential count takes ballots in. *Create
  sequel* maps the sheet's names back to addresses from the creator's
  roster, since an invite poll's earlier voters are matched by address.
- **Renaming announces itself** on every question's topic; an unchanged name
  sends nothing.

### Suggesting invitees

The create form's invite list suggests addresses its creator has invited
before, each with the name it last went by, and on a phone that has one
offers **From contacts** (the Contact Picker API). Both are in
[`lib/inviteeSuggestions.ts`](src/lib/inviteeSuggestions.ts).

- **Only the creator's own polls are read** (`recent_invitees`). Whom
  somebody else invited is theirs, even where the reader was on the same
  list. The reader's own address is left out; *Include me* covers it.
  `67_suggested_invitees` holds both.
- **The name is the latest poll's that gave one**, the invitee's own over
  the creator's. A suggestion is found by name or address (the label holds
  both, which is what the filter searches) and adds the address alone.
- **Nothing is stored for it**: the suggestions are derived from
  `invited_voters`, so they fade as their polls are purged at six months.
- **Known names fill `VoterNamesModal`'s empty boxes**, a picked contact's
  over a past poll's. What is already typed stands.

### Whether ballots are published

- **Not published** (the default) — results are an aggregate tally only.
  Nobody, the creator included, can read an individual ballot.
- **Published** — once the results unlock, every ballot is readable as a grid
  (one row per voter, one column per option), so anyone in the poll can check
  the arithmetic. **The grid has no totals row**: where a choice counts
  totals its result shows them already, and where it does not they distract.

|  | **Ballots not published** | **Ballots published** |
| --- | --- | --- |
| **Respondents hidden** | Fully private | Anonymous ballots — a verifiable tally that names nobody |
| **Respondents shown** | A roster of who voted, totals only | Fully auditable — every ballot, with a name on it |

Rules:

- **Ballots unlock on exactly the same terms as the results** — completion or
  close, or on a live poll the first ballot (see [Showing results while a
  poll takes votes](#showing-results-while-a-poll-takes-votes)).
- **The creator gets no exception.** Hiding ballots is a promise to voters,
  not an access level.
- **Your own ballot is not one of them.** On an invite poll with private
  ballots, the results show the reader's own ballot (`YourBallot`), read by
  `poll_ballot_scores` — the caller's own scores only, the same function
  *Edit vote* uses. It arrives on `poll_page` as `your_scores`. It replaces
  the grid, which would already include it on a published poll. Share-link
  ballots are not shown this way.
- **The door does not change the terms.** `poll_ballots` (account) and
  `open_poll_ballots` (link) apply the same three rules: may see the poll,
  publishes ballots, results out. On an open poll both return the same sheet;
  the creator's page draws it once. The "not unlocked yet" line reads *until
  everyone has voted* or *until the poll is closed* by whether there is an
  invite list.
- **The grid downloads as CSV** (`lib/ballotCsv.ts`): the same rows, gated
  the same way, in the order the database returned them, and **no totals
  line** — the totals are the claim the file lets somebody test. It has a
  **UTF-8 BOM** (or Excel misreads non-ASCII names) and **a leading
  apostrophe on any field starting `=`, `+`, `-` or `@`**, because names and
  options are typed by anyone holding the link and would otherwise run as
  formulas. Both are tested in `ballotCsv.test.ts`.
- **Voters are told before they vote**: `PollTags` sits above both ballots,
  so whether scores are published and whether a name is attached is readable
  before anything is sent.
- **Anonymous ballots are ordered by a hash of their row id**, never by
  submission time. Since the roster shows arrival order on a poll with
  respondents shown, submission order would reattach names to ballots.

**"Anonymous" describes what the app publishes, not what the database
forgets.** An open poll that hides respondents never stores a name —
`open_poll_submit` discards one. An invite ballot always stores the voter's
account (that is how one-ballot-each is enforced), and so does a link ballot
cast signed in. No function returns either, but they are there. The strongest
guarantee is an open poll voted in signed out.

### Where the options come from

- **From the creator** (the default) — written in the create form.
- **From respondents** — the poll opens as a list. Everyone in it can add
  options, nobody can vote, until the list is opened for voting; from then the
  poll is like any other.

`solicit_options` is the setting; `options_finalized_at` is the state, set
once. A poll is **collecting** when it solicits options, is not finalized
and is not closed — derived, never stored.

The promise is that **everyone who votes scores the same list**:

- **Nobody votes while the list is growing** — both submit paths refuse.
- **Nobody suggests once it is finalized.**
- **Only the creator finalizes, into a real ballot of at least two options**
  (a soliciting poll may start with none). The button is **Open poll** in
  `CreatorControls`. A group opens all its questions at once, so the floor is
  checked on every question first and the refusal names the short one; the
  button is disabled with the same reason from `poll_group`'s option counts.
- **Everyone suggests through a function, the creator included**
  (`suggest_options`, `open_poll_suggest_options`): invitees have no `INSERT`
  grant on `candidates` and `anon` has none anywhere, and one path keeps the
  rules in one place.
- **On a budget question a suggestion carries a cost**, typed beside its
  name, since every option a budget counts needs one. On an assignment it may
  carry places, and one without has one place.
- **Suggestions carry no name.** Who suggested what would be a third
  disclosure question the tags do not answer.

The stage is drawn by `CollectOptions` (`src/components/CollectOptions.tsx`)
in place of the ballot, **built the way the ballot is built**: name field,
question strip, list, then the button that ends your part. The creator also
gets a pencil and an `×` on each row; opening the poll is in
`CreatorControls`.

**Opening a poll for voting is one-way.** Reopening a closed poll reopens
voting, not collecting — unless it was closed while still collecting.

### Saying you are done adding options

**Confirm options** is one press per person saying they have nothing more to
add. It means "I have had my say", not "I approve this list": a later
suggestion does not un-confirm anybody, so one late idea cannot keep a poll
collecting for ever.

- **A confirmation is per question**, like a ballot. The strip marks a
  question confirmed, and confirming moves the reader to the next list they
  owe, as a first ballot does. `poll_group` returns `confirmed` per question
  on the invite side; the open side answers it from the browser.
- **Only invitees confirm**, refused in the same words as `submit_ballot`, so
  "3 of 6" means what it says. A creator who did not invite themselves
  confirms by pressing **Open poll**; one who did confirms like anyone else
  (`poll_status.invited` says which).
- **Confirming keeps the list on screen**: the button becomes **Options
  confirmed** (green, disabled) and the list stays live with *Add option*.
- **Starting an edit takes the confirmation back.** Pressing *Add option* or
  *Add times*, or (as creator) opening or striking a row, withdraws it on the
  server (`unconfirm_options`, `open_poll_unconfirm_options`) at the press,
  and the button reverts to **Confirm options**. It shows loading until the
  re-read confirms the withdrawal; a confirm pressed meanwhile waits for it.
  The name field stays visible, disabled while confirmed, so the card does not
  jump.
- **An invite poll opens itself when the last invitee confirms**
  (`open_options_when_all_confirmed`). That function **returns rather than
  raises** on every reason not to open — it runs inside somebody else's
  confirmation — and the creator still has **Open poll**, which explains.
  **Removing an invitee runs the same check**; their confirmation leaves with
  them.
- **An open poll never opens itself**: no participant list, so no number of
  confirmations means the stage is over.
- **A share link asks for a name to confirm**, as for a ballot
  (`open_poll_confirm_options` refuses without one) — except on a poll that
  hides respondents, which stores no name and shows a count. The name is
  offered back from `lib/voterName.ts`.
- **Who has confirmed is read under the roster setting**, through the same
  column of `poll_invitees`, from the start.
- **The count is in the count badge** — `2/5 confirmed`, or `3 confirmed` on
  an open poll. The button carries no count; its line *the poll opens for
  voting as soon as everyone has confirmed* is dropped once everyone has.
- **A confirmation announces itself like a vote**; the one that opens the
  poll announces twice (roster, then list becoming a ballot).
  `16_live_update_signals` asserts both.
- **The opening is also an email**; see [What a poll writes to
  people](#what-a-poll-writes-to-people).
- **Nothing un-confirms anybody else.**

**Confirming is the save.** Everything in the card is a draft until the press
that ends it, and that press saves the draft first. Each list hands what it is
holding to the card (`DraftHold` in `CollectOptions`), and the press applies it
and then confirms; if the save is refused, nothing is confirmed and the error
appears on the field or under the list. Drafted rows look like saved rows, and
there is no count of pending changes: the list is the count.

Which press ends the card:

- ***Confirm options*** wherever this reader has a say in the stage;
- ***Done*** on the creator's correction to a list that is already a ballot
  (it saves and closes the editor, or leaves it open with the reason);
- **a *Save options* / *Save times* of the list's own** only where the card
  ends in neither — a soliciting poll's creator who did not invite themselves.

**There is no *Add* button between the field and the list**, and a typed
option stays an editable field (with a × and a rule under it) until the card
is saved — a row that looks saved must be saved. The card starts with **no**
field; **Add option**, beside the ending button, opens one and focuses it.
Empty list, no field: *Nothing suggested yet*. A blank field is never sent;
filled ones are all checked on the ending press, each problem on its own field
(two drafts with one name mark the later).

**One press, up to two requests, split by who writes** (`sendDraft` in
`CollectOptions`). Correcting a list that is already a ballot is one
`creator_edit_options`. A collecting list sends the creator's corrections and
removals through `creator_edit_options` (one transaction), then the
suggestions through the plural suggestion door everybody shares — corrections
first, so the option ceiling cannot be hit part-way through a swap.
`35_the_whole_list_in_one_press` covers both, including that the plural doors
carry descriptions.

A name already on the list is skipped by the plural doors; the card checks
duplicates as you type, so only a concurrent suggestion reaches that.
Suggestions land when their author ends the card, not as they are typed.

### The creator can correct the options until the poll closes

A poll's creator can add, remove and correct options for as long as the
poll's results are not out — not closed, and not an invite poll everybody has
answered (which reveals without closing) — regardless of where the options
came from. **The promise that everyone scores the same list is then kept by
being stated**: see [The two caveats on a result](#the-two-caveats-on-a-result).

**A late edit lands on the ballots already in.** An added option is scored 0
on every existing ballot, written down by `fill_scores_for_new_option`: *one
score per option per ballot* is an invariant the schema reads rather than
checks (`replace_scores` would refuse to revise a short ballot, the sheet and
CSV assume a full grid). A removed option's scores cascade away.

**`guard_options_frozen`** refuses any change to `candidates` on a poll with
ballots, from any path, *except* the creator's own correction, which declares
itself with the transaction-local `app.editing_options` naming the poll. So a
bare delete through the `candidates_delete` policy, or a late suggestion, is
still refused.

- **`creator_add_option()`** is the creator's typed-name door (no `INSERT`
  grant exists). Refused on a time poll.
- **`insert_option()`** is the one place an option's field rules are applied
  (name, description, duplicates, the ceiling), granted to nobody.
- **The two-option floor applies to the list an edit leaves behind.**
  `creator_edit_options()` takes removals, corrections and additions and
  applies them in one transaction — removals, then corrections (one `UPDATE`,
  duplicate rule checked afterwards, so two options can swap names), then
  additions — with the floor checked at the end. A refused edit leaves the
  poll as it was. A bare `delete` is still judged a row at a time, since that
  grant is direct. A collecting list may be pruned to nothing; the floor is
  applied when it opens.
- **A correction is an update in place** (`p_correct`): the option keeps its
  id, position and every score already given. Treating it as remove + add
  would zero that option on every ballot. Time polls take no corrections.

**The card never enforces the floor itself**, and the × is never disabled;
*Done* sends the draft, and a list below two comes back with *A poll needs at
least two options* and the draft intact.

**Every row is a draft until *Done*.** Struck rows are struck through whole
(name and description) with **Keep** beside them; removal waits like
everything else. Keep restores whatever the reader last meant, including a
correction made before striking; corrections are dropped only by the save. A
pencil turns a row into its two fields in place, with no per-row Save or
Cancel; several can be open at once; a row opened and left unchanged is not
sent. The duplicate check counts struck rows: a name the list visibly holds is
taken.

**Edit options** in `CreatorControls` swaps the ballot for the editor. With
votes already in, a modal first says how many votes are on the list, that the
results will carry a note, and what a late edit does to those ballots (added
option scored 0, removed option's scores gone), with **Duplicate** offered
beside it. The same sentence sits under the editor beside **Done**. Closing the
poll takes the button away.

**A voter with the old list on screen** is refused on submit, not filed: both
submit paths demand a score for every option and reject an id not on the
poll.

### Showing results while a poll takes votes

*Show in-progress results*, the first *Configuration* switch, makes a poll
**live** (`polls.live_results`, one of the [poll
settings](#a-poll-is-frozen-once-anybody-answers)): each question's tally,
and its sheet where ballots are published, can be read from its first ballot
on, through either door, and both pages draw it under the question
([`LiveResults`](src/components/LiveResults.tsx)), re-read on every live
signal.

- **The bar names the kind with *Current* before it** (*Current best
  option: Soup*), in the *In progress* badge's colour
  (`badgeColor.outstanding`) rather than the settled green, and replays its arrival pulse when the name changes
  under a vote. It offers *More results* but not *Add to calendar* or the
  coin, which belong to a settled answer.

- **Not while the reader's ballot is open.** A reader still to vote, or
  changing their vote (*Edit vote*), sees no tally or sheet until the ballot
  goes in or is cancelled: a tally moving under a ballot pulls the voter off
  their own scores. This is the page's choice, not a gate; the database would
  answer either read. A creator not on their own invite list has no ballot
  and sees the tally throughout.
- **Readable is not final.** `poll_results_readable` is the reads' gate
  (`assert_results_readable`, `assert_open_results_readable`, both sheet
  functions, and what `poll_page` carries); everything that waits for the
  result to be settled — `results_available`, the kept winner, the results
  email, the window for changing a vote, the invite list, the late-vote flag
  — still asks `poll_results_revealed`. So a vote can still be changed, and
  the poll finishes exactly as any other.
- **Both or neither.** Watching the tally move as a name lands on the roster
  says how that voter scored, so a live poll shows its voters and its ballots
  or neither (`polls_live_results_ck`), and the form joins the two switches
  as it does for a sequential poll. Neither still leaks an anonymous ballot to
  somebody comparing tallies either side of a vote; live polls are not for
  anything where that matters.
- **Nothing on the poll's tags says it is live**, and the badge reads *In
  progress* until it finishes.
- **A changed vote is announced** on a live poll (see [Live
  updates](#live-updates)).
- **Every signal re-reads the tally**, chosen result included, for every
  watcher. Cheap enough at this app's size; it is the first thing to look at
  if it is not. `70_live_results` covers the rules.

### Changing your vote until the results are out

**Change my vote** is on the card you come back to after voting, on both
kinds of poll. **The window is "the results are not out", not "the poll is
open"**: an invite poll reveals itself when its last invitee votes, without
closing, and re-scoring against a visible result is the one thing a revision
must never allow.

That rule is `poll_results_revealed(polls)`, written once and used by
`revise_ballot`, `open_poll_revise`, `poll_status`, `open_poll_view` and
`assert_results_readable` — so the results opening and revisions closing are
one event. `guard_invitee_changes` draws its line in the same place.
(`open_results_poll_id` is deliberately separate: its two conditions carry
their own messages, and the compound half is unreachable on an open poll.)

**On an invite poll the window shuts for everyone the instant the last
invitee votes**, so the last voter never gets one. The wait card says "until
everyone invited has voted" for that reason.

**A vote is replaced, never withdrawn.** Every revision updates the existing
scores; the ballot row never moves, so turnout, completion and the roster are
untouched and a reveal cannot be undone. There is no "take my vote back".

**A revision announces nothing** unless an open poll's voter name changed:
nothing a watcher can see before the reveal depends on scores. Two
conditions are enforced:

- **A revision changes scores and, on an open poll, the voter's name — and
  nothing else.** The name box is disabled once the vote is in and re-enabled
  by *Edit vote*, starting from `your_name`; `open_poll_revise` calls
  `broadcast_poll_change` only when the name moved. On a sequential poll a
  changed name also moves the ballot's weight with it (see [Sequential
  polls](#sequential-polls)).
- **It updates in place, never delete-and-insert**, which would fire two
  spurious signals and change the ballot id.

`replace_scores()` is the scoring half shared by both paths. **What makes a
ballot's scores valid is one function, `check_scores()`**, on all four ballot
paths: every option of the poll named **once** (otherwise a ballot could keep
an old score on another option and look complete), each scored 0 to 5.

**Reading your own ballot back**: an open poll's arrives inside
`open_poll_view` as `your_scores` (by `voter_key`, or the account), so signed
out *Edit vote* costs no request; signed in it re-reads. An invite poll's
comes from `poll_ballot_scores()` on the press (`authenticated` cannot read
`scores` directly).

**The open-poll cost**: `voter_key` now hands a ballot back, so on a shared
browser the next signed-out person sees the previous one's scores. The key is
per poll, in `localStorage`, and never leaves the browser; a signed-in next
person gets nothing from another account's key.

### Reopening a closed poll

`reopen_poll()` clears `closed_at` on **every question in the group**, keeps
every ballot, and is the creator's alone. Everything a reopened poll must
forget is already handled by triggers that reconcile rather than assume:

- `settle_winner` clears the winner of any question that no longer has a
  result, and elects again on the next finish;
- `notify_results_ready` clears `results_announced_at`, so a second finish is
  announced;
- `broadcast_poll_updated` makes every page re-read.

**Full turnout cannot be undone**: `poll_gate_open` reveals an invite poll
everyone has answered, closed or not, so reopening one changes nothing
visible. **Reopen poll** is offered only when `is_closed && !is_complete`.

There is no reset that deletes votes; **Duplicate** is the honest way to start
again.

### The two caveats on a result

A correctable option list and a reopenable poll can both move a tally
somebody has read. Neither is refused; **the poll records it and the results
say so**:

| column | means |
| --- | --- |
| `options_edited_after_votes` | the option list was changed (in fact, not just resent) while the poll held ballots |
| `votes_after_reveal` | a vote was cast or changed after this question had shown its tally |
| `reopened_after_reveal` | internal: this question was reopened having shown its tally, which makes the next vote a late one |

The third exists because `poll_results_revealed` is computed, so after a
reopen it cannot say "was it ever out"; `reopen_poll` records the answer
before lifting the close.

- **Flags, not a log.** Which option changed or whose vote moved is not
  something the app can truthfully say: ballots are secret and revisions
  overwrite in place.
- **`votes_after_reveal` is raised by `ballots_mark_late_votes`**, a row
  trigger on `ballots`, which catches every submit and revise path.
  `options_edited_after_votes` is set by the creator's option functions, only
  when something actually changed.
- **Carried inside `poll_tally`**, so they reach exactly the readers of the
  result. `Results` draws each as a yellow card under the winner (yellow, not
  the tie's orange).
- **Never cleared.**

### A ballot started is kept until it goes in

A ballot's scores are written to `localStorage`
(`star-voting:ballot-drafts`, [`lib/ballotDraft.ts`](src/lib/ballotDraft.ts))
as they are given, and both ballots reopen with them on remount — after a
refresh, a discarded tab, or a step to another question and back.

- **Only before the ballot goes in.** The server always wins: *Edit vote*
  opens with the server's scores (`initial`) and touches no draft. A draft is
  deleted when its ballot is accepted, kept when refused.
- **Ten polls, newest kept**, a group counting once.
- **Filed against whoever wrote it** (the account, or nobody) and read back
  only by the same.
- **Narrowed to the ballot as it now is**: removed options dropped, new ones
  at 0, calendar cells outside the poll dropped. That is why a correction's
  remount (`refreshKey`) keeps the draft.
- **The calendar keeps its painting, not its scores**, which would blur.
- **The sample keeps drafts in memory**, and `PollPage` forgets them on the
  way out.

The voter's name (`star-voting:voter-name`) is saved as it is typed; an
emptied box forgets it. A draft is never trusted by the server.

### The order the options come in

`BallotCard` shuffles its options, the same way for one browser every time
(`src/lib/ballotOrder.ts`). Position on a list is worth points, so a fixed
order hands the first-typed option an advantage; per-browser shuffling stops
it always landing on the same option, and stability keeps the ballot usable
on reload or revision.

One seed in `localStorage` is hashed with each option's id, so a new option
slots in without reordering the rest and each poll gets an unrelated order.
Storage that refuses falls back to a per-tab seed. The hash is FNV-1a **with
murmur3's avalanche finisher**, which is load-bearing: plain FNV over
same-seed inputs gives measurably uneven first places (24% vs 17% on five
options); with it, every option is within 19.8–20.2%.

Display only — ballots are sent and read by option id. Nothing else is
shuffled: results are by score, the published sheet by hash, the creator's
editor in typed order, a calendar chronologically.

### Scoring an option

The stars are Mantine's `Rating` (`BallotCard`), at size `lg` with
`allowClear`. **It needs `@mantine/core` 9.6.3 or later**: before that it set
the score on `touchstart`, so a finger landing on a row to scroll scored it,
and the click the browser synthesises after a tap could apply it a second
time. From 9.6.3 a touch commits on `touchend`, and is dropped if it moves
more than 10px or the browser cancels it. Neither shows up in a desktop
browser's device emulator, so check a change here on a real phone.

0 is a real score; pressing the star already picked returns to it, which the
line above the options says. The root is given `role="radiogroup"` and the
option's name, and each star `getSymbolLabel`'s *N stars*, which is what the
browser suite finds it by. A test scores with the keyboard (`pressStar` in
`e2e/fixtures.ts`: focus the radio, press Space), not a click, because the
radios are hidden at zero size and, on a row at 0, the hidden 0's label lies
over the first star until a pointer hovers the row.

### What a form checks before it sends

Errors sit on the field they belong to, every rule is checked in one pass, and
they appear **on the first submit and clear as each field is fixed**.
`CreatePoll` computes the full error set every render and shows it once
`showErrors` is set.

`src/lib/limits.ts` holds every length, and the option name, description and
count limits are the database's own (`insert_option`). The create form also
refuses two options differing only in case, marking the later one. Title and
poll description lengths are `validate_poll_row`'s, and the invite list's
ceiling `guard_invitee_changes`'s.

None of this is relied on: **the database decides**, and anything it refuses
for another reason appears as the error under the form.

### Creator controls

The creator's **Manage poll** block holds everything done to the *poll*:

- **Open poll** — on a collecting poll only; finalizes the list. One-way.
  Disabled, with the reason in a tooltip, until there are two options.
- **Edit options** — while the results are not out (see [The creator can
  correct the options until the poll
  closes](#the-creator-can-correct-the-options-until-the-poll-closes)). The
  way out is **Done** under the list itself, so this button is hidden while
  the editor is open.
- **Close voting** — reveals results from the votes so far.
- **Reopen poll** — on a closed poll that is not at full turnout; see
  [Reopening a closed poll](#reopening-a-closed-poll). Both act on every
  question, so both are offered by asking every question: `poll_group` gives
  each one's `voted_count`, and *full turnout* means every question's. Decided
  from the question on screen, a poll whose first question everybody had
  answered and whose second nobody had offered **Close voting** on neither.
- **Send reminder** — on an invite poll taking votes; once per poll, then
  disabled as *Reminder sent*. See [Reminding the voters a poll is waiting
  on](#reminding-the-voters-a-poll-is-waiting-on).
- **Edit poll** — the whole poll, in the create form, until anybody
  answers; see [A poll is frozen once anybody
  answers](#a-poll-is-frozen-once-anybody-answers).
- **Edit choice** — from the first answer until the results are out,
  in place of Edit poll; see [Changing the choice after the first
  answer](#changing-the-choice-after-the-first-answer).
- **Duplicate** — once anybody has answered; opens the create form
  prefilled (options, invitees, settings). Nothing is created until submit.
- **Delete poll** — removes the poll and every vote, permanently.

Open, close, reopen, remind and delete confirm in a modal, and **the modal is
where the consequences are spelled out** — the buttons carry no explanatory
text.

**The share link** (`ShareLink.tsx`) sits in the same block with **Share**
and **QR code**, since the link must go out before anyone votes. Open polls
also offer it on the thank-you card.

**Share opens the device's share sheet** ([`lib/share.ts`](src/lib/share.ts))
with one string: a sentence for the poll's stage (*Vote in "Movie night"*,
*Help choose the options for …*, *See the results of …*), a blank line, and
the link. The link goes in the text rather than as `url`, because apps join
the two inconsistently. Without a share sheet the button says **Copy** and
copies the bare link. The intro's share goes through the same helper.

**The label and caption span the whole row**, not just the text box: an
`Input.Wrapper` holds the box and buttons, and the label reaches the box
through `htmlFor` (hence a generated id). The caption is about the link, which
all three controls hand out. **The box has a 14rem floor**, and the buttons
wrap below it rather than squeeze it.

### A poll can ask more than one question

A multi-question poll is **several ordinary polls that know they belong
together**: `group_id` names the set, `question_position` the place in it,
`question_title` what that question asks. Title, description, mode and
settings are the same on every row. The three columns move together or not at
all (`polls_question_ck`), and change only while nobody has answered (see
[A poll is frozen once anybody answers](#a-poll-is-frozen-once-anybody-answers)).

**Nothing about the election changed**: `poll_tally`, `poll_round` and
`poll_ranking` take a poll id, and a question is a poll. That is why this is
a column on `polls` rather than a `questions` table.

Three things belong to the set:

1. **One invitation.** Every question carries the whole invite list (RLS on
   options and ballots reads it), and `trg_send_invite_email` fires for the
   first question only, via a `WHEN` clause calling `poll_is_first_question`.
   One email per person, linking to question 1. **After creation the list is
   changed only through `invite_voter` and `uninvite_voter`**, which walk the
   group; `authenticated` has no `INSERT` or `DELETE` on `invited_voters`,
   because a row written for the question on screen leaves its voter invited
   to that question alone. A removal is refused whole if they have voted in
   any question, and `guard_invitee_changes` asks whether the results are out
   of the poll, not of the question. `61_the_invite_list_is_the_polls`.
2. **One reveal.** `poll_results_revealed()` asks the *gate* of every question
   in the group, so no question's result is readable while another is taking
   votes. **"Has anyone answered" stays per question**: a poll closed before
   anyone reached question 5 shows question 1's result and says question 5
   took no votes.
3. **One lifecycle.** `close_poll`, `reopen_poll`, `finalize_options` and
   Delete act on the whole group.

**Ballots, voter keys and voter names stay per question.** A voter gets one
ballot and one `voter_key` per question (`voterKeyFor()` is per poll), so one
browser's ballots cannot be joined on the server. The name is carried in the
browser (`src/lib/voterName.ts`), never linked on the server.
`open_poll_group` therefore returns no answered flags to a signed-out reader;
`poll_group` does (an invite ballot carries an account), and so does
`open_poll_group` for a signed-in reader. The cost: nobody can tell whether
the people who answered question 2 are the ones who answered question 1.

**For a signed-out reader the ticks come from the browser**
(`src/lib/questionMarks.ts`): written when a ballot or confirmation goes in,
never sent anywhere, and load-bearing for nothing — the server decides every
vote and read from the key. Two marks, stored separately because they are
true at different stages: answered (a ballot) and confirmed (while
collecting). A read that comes back *not voted* or *not confirmed* erases the
mark. Both are keyed by poll id.

**Collecting options is one stage for the whole poll**: each question gathers
its own list, but `finalize_options` opens them all at once (see [Where the
options come from](#where-the-options-come-from)).

**Writing one.** `CreatePoll` holds a list of `QuestionDraft`s whether or not
the poll asks more than one, so every option-list rule is written once. With
*Multiple questions* on, the questions sit behind tabs — the same shape
`QuestionStrip` gives voters.

- **`+` is the last tab.** It is never selected: pressing it makes a question
  and opens that. One `onChange` tells them apart by a sentinel value.
- **Removing a question is a named button at the foot of that question**,
  opposite *Add option* — not an `×` near the title field, where it would read
  as "clear this field" and sit beside the option rows' own `×`. Removing one
  of two questions leaves a single-question poll keeping the other; turning
  *Multiple questions* off keeps question 1.
- **Enter in an option field moves to the next option's name**, creating one
  at the end; Shift+Enter breaks a line in a description.
- **Every question is validated on every submit**; a tab with a problem is
  marked, and a failed submit opens the first.
- **Questions are keyed, not indexed**, so removing one does not shift what a
  tab shows. Keys never leave the form; `create_poll_group` takes questions in
  order.

**On screen.** The poll list shows position 1 only (`list_polls`), and the
count badge reads *N questions* on the list, the poll page and the public
page alike — turnouts differ per question, and one poll should not read two
ways. `PollDetail` counts `poll_group`, `PublicPoll` counts `open_poll_group`,
and a poll with no group counts as one. On the public page the group arrives
after the poll, so until then there is **no badge** rather than a turnout
that changes. The state badge reads *Results ready* (see [The poll's
high-level details](#the-polls-high-level-details)). `QuestionStrip` renders
nothing below two questions.

**Answering a question opens the next one owed**, automatically, on three
conditions:

- **A first ballot only.** `OpenPollPanel` takes `onFirstVote` separately from
  `onChanged`; a revision never advances.
- **To a question still outstanding** (`nextUnansweredKey` in
  `src/lib/nextQuestion.ts`), searching forward and then wrapping round, so a
  voter who started at question 3 is taken back to question 1.
- **Only while something is owed**; otherwise the page re-reads into *your
  vote is in*.

The list it chooses from is the list the strip is drawn from, and the question
just answered is excluded by key (no read has confirmed it yet). Advancing
replaces the re-read. **A read that lands late is dropped** (`onScreen`): the
ballot's own broadcast can start a read of the question just left, which must
not be drawn under the next one's address.

**The results coming out go back to question 1**
([`lib/resultsLanding.ts`](src/lib/resultsLanding.ts)), since the revealing
ballot is usually on the last question. Only the moment of the reveal moves
anybody.

**Every stage a reader can be left in carries the strip**, on both readings,
including *your vote is in* and the end of the poll (the tally, and the notice
a question with no ballots puts up). There the strip sits **above** the block
rather than inside a card, so a tally that fails to load cannot take the
navigation with it. The strip is built once per page and passed to every
branch. **On a poll that has stopped taking votes it marks nothing**: both
pages pass `answered` as `undefined`, which it draws in one neutral colour.

**A crossing between two questions replaces the question, not the poll.**
Moving between questions changes the route's parameter, not the route, so the
page stays mounted. The poll's half — heading, terms, strip, name box — stays
on screen; **the question's half** — what it asks and the ballot — is replaced,
showing `QuestionSkeleton` until the read for *this* question lands. (Keeping
everything would show the previous question's ballot under the new address;
keying the route on the parameter would blink the strip.)

The strip and the name box are drawn *inside* the card the question's half
replaces, so both are handed to the stand-in and drawn there for real:

- **The strip** is the `questionStrip` node the ballot takes (built once
  beside `strip` in `PublicPoll`, as in `PollDetail`). Its links stay live.
  It is placed as the page will place it: inside the card wherever there is
  one card, above the block on a finished question (the stand-in is told
  `finished`). Under it, the stand-in draws as much of the ending as is
  certain (`tallied`): **results out with no `closed_at` means every invitee
  answered every question**, so every question has a tally and the whole
  tally shape is drawn. Otherwise it draws the one card both endings share.
  An open poll passes no `tallied`. Invite polls know each question's
  `option_count` from the strip; the share-link reading uses the default.
- **The name box** is `VoterNameField`, with state held by the *page*
  (`useVoterName`), so it survives the crossing with what was typed. It is on
  every question still taking answers; on an answered one it is disabled and
  shows the ballot's name until *Edit vote*.

Both sit outside the stand-in's `Loading` wrapper, which hides its contents
from screen readers.

Each page draws the line with one value: `PublicPoll` holds `{ pollId, view }`
and falls back to the last read of a *sibling* question (per the strip's own
list); `PollDetail` keeps `loadedFor` and gates on `showing`. With no group
held for the address, both show the whole-page skeleton.

### Telling people the results are ready

`notify_results_ready` and the four triggers calling it (a ballot arriving, a
ballot leaving, an invitee leaving, `closed_at` moving) email and push when a
poll's results unlock. It is idempotent: it re-derives whether the poll has a
result and reconciles the notice with that, so no trigger needs to know what
the others did.

- **Once per poll**, filed against the group's first question.
- **The claim is a column**, `polls.results_announced_at`, set only where
  null; a second concurrent ballot waits on the row lock and finds it set.
  `broadcast_poll_updated` ignores changes to it.
- **Reopening takes the notice back**, so a second finish is announced.
- **`poll_results_ready()` is not `poll_results_revealed()`.** The email is
  about the poll, so the ballot test is asked of the group: at least one ballot
  somewhere, and every question's gate open.
- **Every invitee is told**, voted or not, deduplicated and lowercased.
- **The creator is told only if the poll finished on its own** (`closed_at`
  null). An open poll only ends by being closed, so it tells only the
  accounts that answered it.
- **Nor is whoever's ballot ended it** — read off the token, since the
  notifier runs in that ballot's transaction.
- **One request per address**, so invitees never see each other's addresses.
- **The email does not name the winner**: a group has several, and an email
  cannot be unread by somebody who wanted to see the tally first.

Nothing is needed for an invitee *arriving*: `guard_invitee_changes` refuses
to widen the list once results are out. The claim comes before the send, so a
missing mailer leaves a poll marked announced with nothing sent; releasing the
claim on failure would turn a Resend outage into duplicates.
`21_results_ready_notices` covers everything but the send.

### Writers take turns

Every function that reads a poll's state and then writes on the strength of
it calls `lock_poll` first — on the group's first question, so a group is one
queue — holding it to commit. `43_one_writer_at_a_time` fails if one is added
without it.

Under READ COMMITTED, two concurrent transactions each see only what had
committed when their statement began, so without the lock: the last two
invitees voting together each saw one vote outstanding and neither settled
the winner; the last two confirmations never opened the poll; a vote beside
**Close** went in after the winner was settled; a vote beside an option being
added missed its zero score. All were reproduced with two sessions.

**The lock** is `FOR NO KEY UPDATE`, **taken before the function reads
anything** (a lock after a read locks a stale picture). The second writer
waits and then sees the first's work, carrying on correctly or being refused
in its usual words. `NO KEY` avoids blocking foreign-key checks on inserted
child rows; it does conflict with the `UPDATE`s of `close_poll` and
`reopen_poll`. **Reads take nothing and wait for nothing.**

The invite list and the option list are queued by their guard triggers as
well, whichever function or grant reaches them, and the three reconcilers (`settle_winner`,
`notify_results_ready`, `open_options_when_all_confirmed`) lock as well.

### What a poll writes to people

- **The invitation says which stage the poll is at**: `poll_invite_kind`
  answers `options` while collecting and `vote` once there is a ballot, read
  when the address is added.
- **Nobody is told what they just did.** The creator gets no invitation (even
  if they invited themselves), no "voting is open" for their own Open poll,
  and no results email for their own Close. The invitee whose confirmation
  opened the poll, or whose ballot finished it, is left out too.
- **Nobody is told about a poll they removed from their list** (see [Removing
  a poll from your list](#removing-a-poll-from-your-list)), except by being
  invited again.
- **The rule is one function**: `poll_email_audience(poll, include_creator,
  actor)` — every invitee plus the creator, deduplicated and lowercased, minus
  the creator when the flag says they already know, minus the actor's address
  wherever it appears, minus removers, plus accounts that answered an open
  poll signed in. `poll_results_audience` passes `closed_at is null`;
  `notify_poll_opened` takes the flag from which opener called it.
- **The actor is read off the token** (`lower(auth.jwt() ->> 'email')`), since
  the notifiers run in the transaction that caused them; null drops nobody.
  The flag stays anyway, to distinguish a deliberate act from a threshold
  being crossed. The audience takes the actor as a parameter, so tests can ask
  it directly.
- **Removing an invitee is the creator acting**, and can open or finish a
  poll; the same rule covers it.
- **Opening is announced once** by construction: `options_finalized_at` is
  written once. `open_options_when_all_confirmed` announces only when its
  update actually opened something.
- **Invitations are bounded**, since each is an email from this domain with
  a title its sender wrote: a poll invites at most 500 people
  (`MAX_INVITEES`), and an account sends at most 1000 invitations a day.
  Both are in `guard_invitee_changes`, which every invitation passes. The
  day's count is kept in `invitations_sent` (RLS on, no policies, no
  grants) rather than read off `invited_voters`, because taking an address
  off a list and putting it back invites it twice and leaves one row; a
  group counts once, as it emails once. `60_invitation_limits` covers it.
- **One letterhead, one mailer, one button.** `poll_email_html` is the card,
  `send_poll_email` the only Resend caller, and every email's button says
  **Open poll**. Its footer links to `#/settings`. Sent per address.
- **Subjects are short, plain and fixed**, without the poll's title
  (*You've been added to a new poll*, *Voting is now open for your poll*,
  *Results are available for your poll*); the first line of the body names
  the poll (*Vote now for X*, …). The bodies say what happened and stop.
- **A group is one letter per person at every stage**, addressed about
  question 1.
- **An open poll writes only to the accounts that answered it signed in**,
  with no special case: it has no invite list, never opens itself, and only
  ends by being closed.

`23_who_the_emails_go_to` covers the decisions; no send is testable.

### Reminding the voters a poll is waiting on

**Send reminder** emails and pushes every invitee still owed a vote, on the
standard letterhead and under their own settings. `42_a_reminder_to_vote`
covers all but the send.

- **Once per poll, ever**: `polls.reminder_sent_at`, set only where null, on
  the group's first question, never cleared (not even by reopening). A second
  press is refused. `broadcast_poll_updated` ignores it.
- **Only an invite poll taking votes**, and not one waiting on nobody but its
  creator.
- **Owed a vote on any question** (`poll_outstanding_invitees`).
- **`poll_reminder_audience` is `poll_email_audience` narrowed to the
  outstanding**, so removers and the creator are left out by the usual rules.
- **Whether it can be sent ignores removals**, and it does not say how many it
  reached, so a creator cannot learn who removed the poll.
- **The page learns it from `poll_status.reminded_at`**; the press sets the
  button to *Reminder sent* at once and sends no live signal.

### Removing a poll from your list

**On screen this is archiving**; the database and code say *removed*
(`removed_polls`, `remove_polls`). Removing is the reader's own housekeeping:
the poll leaves their list and stops notifying them, and nothing else changes.
It is still readable, answerable and counted, and nobody else — the creator
included — can find out. On the browser's side it is
[`src/lib/removedPolls.ts`](src/lib/removedPolls.ts).

Each card has an archive box at its bottom right (tooltip: *Archive: move it
off your list and stop notifications about it*). **Archived**, at the top
beside *New poll*, opens the list's address
with `?archived` — the archived polls, each with **Restore** — and is drawn
only while something is archived. It carries no count (`removed_count` decides
only whether it is drawn; it rides on every row like `total_count`, and an
empty main list asks `removed_poll_count()` instead). The archived view has no
*New poll*; its way back is `BackToList`. The list is keyed on the query.

**The pager is a pill floating at the foot of the screen** (`.pager` in
`PollList.module.css`, `position: sticky`), in the opposite colour scheme to
the page. Its colours are stated in that stylesheet, not by setting
`data-mantine-color-scheme` on it, because Mantine's control styles match any
ancestor carrying that attribute. **The page size is fixed at ten**, since
cards are not one height.

**Answering a removed poll does not restore it**, and the card the reader
lands on says so: `removed` from `poll_page` (or `poll_is_removed`) puts a
notice above the banner with **Add back to your list**.

**It is stored in the database** so it pages correctly and follows the
account across devices. `removed_polls` has RLS on, no policies and no grants;
only `list_polls`, the functions that write and count it, `poll_is_removed`
(the caller's own rows) and `poll_email_audience` read it.

**It stops the notifications**: `poll_email_audience` leaves out every
account that has removed the poll, in any role. Restoring puts it back.
Invitations do not ask (a re-invitation is news).

**It is not leaving**: an invitee stays on the list and can vote; a creator
still manages the poll.

**The page closes up**: `list_polls` splits removed from not *before* taking
the total and the page, so a page is always full and the pager counts what it
can show. `p_removed` defaults to false.

**A group is removed whole**: removal is filed against the list's row for the
group (`poll_list_row`) whichever question was passed.

**Both directions announce themselves on the reader's `user:<id>`**; the
poll's own topic hears nothing.

Which list is open is not remembered. **The card is not an anchor** (a
control inside a link is invalid HTML): the heading is the link and its
`::after` covers the card.

### Open polls you have answered

**An open poll your account has voted in or confirmed is on your list**,
among the rest by date, on every device. `list_polls` reads the
`account_id` on ballots and confirmations in any question of the group; the
row is the group's first question. A poll merely opened, or answered signed
out, is not listed — the database records no "opened", and the polls worth
coming back to are the ones you took part in.

**The list tells nobody more than the link does.** A row on the list only
because it was answered carries null `created_by` and `created_by_email`, so
the card has no *Created by* line. `37_answered_open_polls_on_the_list` holds
this, and that a ballot cast signed out lists nothing.

**The cards are live on the reader's own topic.** `broadcast_poll_change`
and `broadcast_poll_gone` tell the `user:<id>` of every account that answered
any question of the poll (`poll_answering_accounts`), beside its creator and
invitees. `broadcast_polls_emptied` tells accounts whose own rows are leaving
(a confirmation taken back, which takes the poll off their list). So every
page watches one topic per question, and `useLiveStream` takes one topic; a
poll page holds up to three `useLiveStream`s through its `QuestionWatch`es.

Cost: one message per answering account's list per change, as with invitees.

### Polls are deleted after six months

Every poll is deleted six months after it was **created**. The schema half is
in the baseline and the scheduling half in
[`after-squash.sql`](supabase/after-squash.sql):

- `poll_retention_window()` is the only place the period is written;
  `poll_expires_at(polls)` is when one poll goes.
- **The clock runs from `created_at`, and nothing moves it.** Measuring from
  last activity would let one stray vote on an open poll keep a forgotten
  poll alive forever. A poll that must outlive six months gets
  **Duplicate**.
- `purge_old_polls()` deletes expired `polls` rows and relies on
  `ON DELETE CASCADE`, the same definition **Delete poll** uses. It sets
  `app.purging_polls`, so it announces nothing.
- **pg_cron runs it nightly** as `purge-old-polls`. Both
  `create extension` and `cron.schedule` sit in `DO` blocks that degrade to a
  notice where pg_cron is missing; `test/sql/shim.sql` stands in a `cron`
  schema so `12_poll_retention` can assert the job.

If the job is missing on the live project, this is the whole fix:

```sql
create extension if not exists pg_cron;
select cron.schedule('purge-old-polls', '17 4 * * *', 'select public.purge_old_polls()');
```

`select * from cron.job_run_details order by start_time desc limit 10;` shows
whether it runs, and `select purge_old_polls();` runs it by hand.

**Deleting an account takes its polls with it** (`polls.created_by` cascades,
as **Delete poll** does) and its confirmations, and **leaves its ballots in
other people's polls counted**, with no owner (`ballots.voter_id` is set
null): a result somebody has read does not change because a voter left.
There is no button for it; it is what **Authentication → Users → Delete**
does in the dashboard, and what the nightly job does to anonymous accounts
nobody is using (see [Polls made without an
account](#polls-made-without-an-account)), scheduled the same way:

```sql
select cron.schedule('purge-stale-anonymous-accounts', '47 4 * * *', 'select public.purge_stale_anonymous_accounts()');
```

`63_deleting_accounts` covers both.

The date reaches the app as `expires_at` on `poll_status()`. **`RetentionNote`**
(`src/components/RetentionNote.tsx`) shows it at the foot of the poll page,
**to the creator only** — the only act available (Duplicate) is theirs. It is
quiet until the last month, then an orange warning naming Duplicate.
`open_poll_view` carries no expiry.

### The QR code

`ShareQr` (`src/components/ShareQr.tsx`) encodes the share link, for a room of
phones. It grants exactly what the link grants — on an open poll, putting it on
a projector puts the poll in front of the room, and the modal says so.
Generated in the browser with `uqr` via `src/lib/qr.ts`, which fixes four
things:

- **Error correction M**, not the default L, so a printed, photographed code
  still scans.
- **A four-module quiet zone** (uqr's default of one is below spec).
- **Black on white in both schemes**, on its own white plate.
- **The PNG is drawn module by module** at a whole number of pixels each, so
  no boundary is anti-aliased to grey.

It is behind a button; a scannable code is too big to sit in the block.

### Results and the other answers

The results show the winner, then the runoff between the two finalists, then
the top ten score-round totals, each round with its tie-break if it needed
one. On a poll that publishes its ballots, the ballot grid follows; on an
invite poll that does not, the reader's own ballot.
The participation card is last and is where turnout is stated; the results
say only that voting was closed early, when it was.

**The answer's banner carries what can be done with it** (`Banner` in
`Results.tsx`): **More results**, one menu
([`MoreResults`](src/components/MoreResults.tsx)) holding, in the order `/choices`
lists them (`CHOICE_PAGE_ORDER`), **Consensus option** (*Consensus time* on
a time poll; two or more options), **Multiple winners**, **Proportional
winners** and **Consensus winners** (*Consensus times*; three or more),
**Fractional winners** and **Option assignment** (two or more; the
assignment only where the poll shows who voted and, on a question that did
not ask for one, publishes its ballots), **Group formation** (wherever
the poll shows who voted), and then the three variants a
finished question can be counted with after the fact, the **Sequential
variant**, the **Weighted variant** and the **Budget variant** (see below),
each opening a modal; then *Add to calendar* under a time poll's
winner or *Flip a coin* under a *Tie*. One menu rather than a
button each keeps the banner to the name and a control or two. **The modals
are short**: no title, but the sentence that kind's card on `/choices` opens
with, the kind's name in bold, ending in *Learn more* (`blurb` in
`CHOICES`, drawn by `ChoiceBlurb`; `ChoiceModal` puts it where the title
would be, which also names the dialog). The same sentence is the popover on
the info mark beside the bar's name. The explaining is done on `/choices`. The
buttons share the name's line when it is short and drop to a row of their own
otherwise, kept to the right (`ml="auto"`); `TallyShape` draws *More
results* beside the name. A
round's *Show tie-break* stays over its round, since it slides that card.

**Multiple winners** (`kind` `ranking`) is the top ten places (see below),
for when several are wanted or the winner falls through. STAR names only a
winner, so the rest comes from running it again on what is left: the winner
steps out, the two highest remaining scorers go to a runoff for the next
place, and so on. Score totals are absolute, so the score order is fixed and
each round is the next runoff down it.

**Proportional winners** (`kind` `multiple`) is for choosing several at once
so each sizeable group of voters gets one it likes; multiple winners' top few
can all belong to one large group. It is a ranking of its own: each spot is a full STAR election
(scores, then a runoff) in which every ballot counts at 5 ÷ (5 + SUM)
(D'Hondt's divisors), SUM being the stars it gave the winners so far, **in the runoff as well as the
scores**, since full-strength runoff votes would let a majority take every
spot. `n` winners are the top `n`, so no number of winners is asked for and
one more never changes the earlier ones; a runoff on every spot keeps the
first spot the single-winner STAR result. `/choices` explains both on one
example, computed in `Learn.tsx` (`rankingOf`, `spotsOf`), where the two
methods' second places differ; `48_multiple_winners` counts the same example.

- **Counted in the database**, like the ranking and on the same gate
  (`get_poll_multiple_winners` / `open_poll_multiple_winners`, via
  `poll_multiple_winners`), on the press, **stopping at ten spots**. Each spot
  is `weighted_star_round`, the round every tally runs (see [Sequential
  polls](#sequential-polls)), with each ballot starting from its strength.
  `weighted_star_round` is `scaled_star_round` at a scale of one; see
  *The budget variant* below.
- **A runoff level on every rule shares the spot**, as in multiple winners,
  and both options are charged to the ballots that starred them.
- **The reader can remove options and count again**, as many times as they
  like (`p_excluded`): the count runs as though those options were never on
  the ballot. Removals are held by `MultipleWinners` for as long as the
  poll's results are on screen, never stored, and can be restored one by one.
  Removing stops at two options left.
- **The sample cannot remove**: it answers the count recorded with nothing
  removed (`multiple_winners` in `samplePollData.ts`).

**Fractional winners** is for a choice that can be split (a budget, a run of
meetings): every option gets a share, chosen to maximise the Nash welfare —
the product of every voter's average stars under the shares. Multiplying is
what makes it proportional: voters in groups that each like only their own
option get that option a share the size of the group, and shares that leave
anybody with nothing score zero. Offered from two options, since how to split
between two is still a question. `/choices` works it on the same example
(`sharesOf`); `49_fractional_winners` checks the same shares.

- **Worked out in the database**, on the same gate and the same press
  (`get_poll_fractional_winners` / `open_poll_fractional_winners`, via
  `poll_fractional_winners`), answering `{ id, name, share }` largest first.
- **Only the ten options with the most stars are shared between**
  (`poll_results_rows()`), so the work grows with the voters, not with a time
  poll's hundreds of windows. The cost is that a small group's favourite
  outside the top ten gets nothing; the modal says how many were not
  considered, and removing one lets the next in.
- **Newton's method, not the multiplicative update** `/choices` describes
  (`p ← p × mean(s ÷ u)`): both climb the same concave product, but the update
  takes thousands of passes on ordinary ballots to settle the shares at 0,
  and Newton on the shares above 0 a handful. Ballots are folded into
  distinct score patterns first. The suite checks the answer against the
  optimality conditions rather than against a second solver.
- **Removing works as in Proportional winners** (`p_excluded`, held by
  `FractionalWinners`, never stored, stopping at two options left, and not on
  the sample, which answers `fractional_winners` in `samplePollData.ts`).
- **A pie and a list.** The pie is inert decoration; the list names every
  option given a share, as whole percentages adding up to 100
  (`percentagesOf` in [`lib/shares.ts`](src/lib/shares.ts), which
  `/choices` uses too), so colour never carries the answer alone. Options
  with no share are left off: the percentages already add up to the whole.
- **The pie is also a wheel.** *Spin the wheel* draws one option with
  probability equal to its share, for a split made one decision at a time
  ([`lib/wheel.ts`](src/lib/wheel.ts)). **The draw is made before the wheel
  moves** — option and resting place both — and the spin only animates
  there, so timing cannot change the answer. Unlike the coin it is a fresh
  draw per spin, per reader, written nowhere. Like the coin it is allowed to
  be enjoyed: it turns for four seconds on a decelerating curve of its own,
  and under reduced motion jumps straight to where it stops.

**The budget variant** is for options of differing costs bought out of one
budget. It is a variant of three choices, and each budgeted choice is a
stored kind of its own, `ranking_budget`, `budget` and `fractional_budget`
(see [Poll variants](#poll-variants)), since unlike a calendar or a sequence
it changes the count. The two that choose winners choose them until nothing
left fits, each funded whole or not at all, so some of the budget can be left
over:

- **Multiple winners with a budget** is STAR again and again over the
  options that still fit, funding each winner and charging nobody, so it
  buys what is most popular and skips whatever no longer fits.
- **Proportional winners with a budget** is for each sizeable group of
  voters getting something it likes rather than the largest spending all of
  it. It is proportional winners with the cost let in twice: every star is scaled by the average cost over the option's cost (in
the scores, the tie-breaks and the runoff), and a ballot is charged each
funded option's stars times its cost over the average, so its strength is
5 ÷ (5 + Σ N × C ÷ A). Each round is STAR over the options that still fit in
what is left, and the count stops when nothing does.

`/variants` works all three on the dinner example (`budgetOf`,
`byPopularity`, `fundedOf`); `54_proportional_budget` and
`58_poll_variants` count the same example.

- **Counted in the database** (`get_poll_budget` / `open_poll_budget`, via
  `poll_budget_count`, whose `p_choice` picks the count: `ranking`,
  `multiple` or `fractional`), on the same gate and the same press as the
  others. Multiple winners with a budget is `poll_budget`'s loop with every
  scale one and no charge, fractional winners `poll_fractional_budget`.
  Each round of the other two is
  `scaled_star_round`, which is `weighted_star_round` with a scale per
  option; a vote for an option counts its ballot's weight times that option's
  scale, and voters scoring the two finalists equally are counted unscaled.
  The answer is proportional winners' spots with a `cost` on each option and
  the budget `left` after each, plus what was spent, the options left
  unfunded or uncosted, and `tied`.
- **The average cost is over the options counted**, so a removed option
  counts as though it was never on the ballot, as removal does everywhere.
- **A runoff level on every rule funds both finalists where both fit**,
  sharing the spot. Where only one would, it funds neither and the count
  stops there, naming them (`tied`): there is no fair way to pick.
- **Costs and the budget are numbers with no unit.** Whole, from 1 to
  `AMOUNT_MAX` (`validate_amount`); the ceiling only catches a typo.
- **Any written list can be costed after the fact.** Voters never see a
  cost, so nothing about the ballots depends on when one was given. A
  budget question stores its own: the budget is its `polls.kind_value` (it
  stands where the number of winners would, since the winners are what it
  buys) and each option's cost its `candidates.kind_value`. On any other the
  *Budget variant* opens on a cost per option, a budget and which of the three
  counts to run (`CostEditor`), and the count runs on those (`p_costs`,
  `p_budget`, `p_choice`); *Edit costs* lets a reader try others on a
  budget question too. Like
  removals, they are held by `useBudgetInputs` for as long as the poll's
  results are on screen and never stored. An option given no cost is left
  out of the count, and said to be.
- **Not on a sequential tally or a time poll**, since a question takes one
  variant at most (and the database refuses a weighted one: the budget would
  ignore its weights), **not on a budget question**, which draws the count
  already, and **not on the sample**, which cannot recount. The sample's
  budget example answers its recorded count.

**Fractional winners with a budget** funds every option in part, up to its
cost: a voter is served the stars they gave each option times the fraction
of it funded, and the amounts make the product of what every voter is served
as large as it can be (the Nash welfare, as fractional winners). So a group
wanting only its own option gets it funded in proportion to the group's size
unless it costs less than that, and a cheaper option buys its fans more per
unit. The whole budget is spent unless everything anybody starred is funded
in full. `59_fractional_budget` holds the rules below.

- **It is fractional winners' problem with a cap on each share.** With a
  budget B, an option costing C and x its share of the budget, x ≤ C ÷ B and
  a voter is served the sum of S × B ÷ C × x, so scaling every score by the
  average cost over its option's cost makes it the fractional problem with
  caps. `nash_capped_shares` solves it: Newton's method on the shares
  strictly between 0 and their cap, a share leaving the set when a step takes
  it to either bound and coming back when its gradient says it should.
  **It is the one solver**: `poll_fractional_winners` calls it with a cap of
  the whole on every option, which is the unbudgeted problem.
- **Only the ten costed options with the most stars are funded**
  (`outside`), as fractional winners shares between ten.
- **Amounts are not whole**: a part of a cost is the answer. One within a
  millionth of the budget of its cost is funded in full, one within a
  millionth of nothing gets nothing.

**The sequential variant** counts a finished question as though it had been a
sequential poll (see [Sequential polls](#sequential-polls)): the reader types,
beside every ballot of the published sheet, the stars that voter gave earlier
winners, picks the best option, multiple winners or proportional winners, and
`get_poll_sequential` / `open_poll_sequential` (via `poll_sequential`) count
it. `SequentialVariant` in
[`WeighingVariants.tsx`](src/components/WeighingVariants.tsx) is the modal.

- **Only where ballots are published with names on them** (`ballots_shown`
  and `voters_shown` on the tally; refused in the database too). Weighing
  one voter's ballot and comparing the results would otherwise isolate it;
  on a named sheet every ballot is in plain view already.
- **The N go in the sheet's order**, one per ballot, so two voters who typed
  one name are two rows rather than an ambiguity. `ballot_sheet` orders by
  name and then ballot id, and `poll_sequential` takes the ballots in the
  same order.
- **The weights reach the count through `ballot_given`**, which reads a
  transaction-local setting (`app.sequential_given`) that `poll_sequential`
  sets and clears; `poll_is_weighted`, `poll_ballot_weights`,
  `poll_multiple_winners` and `ballot_sheet` all read through it, so every
  weighted count works unchanged. `ballot_given` is granted to nobody.
- **The best option is the ranking's first place**: `option` and `ranking`
  both answer `poll_ranking`.
- **Nothing is stored**, and the typed N live only while the modal is
  mounted. Not on a time poll, a budget question or a sequential one (it is
  the count already), nor on the sample.

**The weighted variant** is the same modal for a weighted poll (see
[Weighted polls](#weighted-polls)): the reader types a weight beside every
ballot of the published sheet (an empty box is 1), picks the best option,
multiple winners, proportional winners or fractional winners, and
`get_poll_weighted` / `open_poll_weighted` (via `poll_weighted`) count it.
`WeightedVariant` shares `SequentialVariant`'s body, which differs only in
`SETUP`. `72_weighted_variant` holds the rules below.

- **On the same terms as the sequential variant**: a published sheet with
  names on it, in the sheet's order, nothing stored, and not on a time poll,
  a budget question, a sample or a group's menu.
- **Not on a question whose ballots already carry weights**, a sequence's
  or the creator's (`poll_is_weighted`): one variant per question.
- **The weights reach the count through `ballot_weight`**, as the N do
  through `ballot_given`: it reads `app.voter_weights`, which
  `poll_weighted` sets and clears, and `poll_ballot_weights`,
  `poll_is_weighted`, `poll_multiple_winners` and `poll_fractional_winners`
  read a ballot's weight through it rather than off `ballots`. A new count
  that reads weights must do the same. `ballot_weight` is granted to nobody.
- **A weight is held to `validate_voter_weight`**, the rule a weighted
  question's own weights follow.

**Option assignment** is for handing voters options of their own — chores,
topics, shifts, or which films each friend watches — where an option can go
to as many voters as it has places (one unless it says otherwise) and a
voter can be given up to the question's *Max options per voter*
(`polls.kind_value`, none meaning one). Options are handed out in rounds,
each voter given at most one more a round and never one they already hold,
until every place is filled or every voter is at the cap. Each round
chooses, in order: the most voters given their first star; then the largest
gain in the product of every voter's stars (maximum Nash welfare, one round
at a time: ln(stars) for a first star, ln((held + stars) ÷ held) after);
then the most stars; then a draw. So a voter holding fewer stars is seated
first, and an option somebody gave 0 is handed out only when nothing they
starred has a place left. `/choices` works one round on the dinner example
with seats (`assignmentOf`, by trying every seating); `55_option_assignment`
counts the same example, and a second worked by hand over two rounds.

- **One round is solved exactly in the database** (`get_poll_assignment` /
  `open_poll_assignment`, via `poll_assignment`), on the same gate and the
  same press as the others. Within a round each voter gains one term, so it
  is an assignment problem with capacities, and each round is the Hungarian
  method: ballots taken one at a time, each by the cheapest path to an
  option with a place free or to going without. **Costs are pairs of
  bigints compared in order**, not floats: the first carries "first star"
  and the logarithm rounded to 10⁻¹², the second the stars and a 28-bit hash
  of poll, ballot and option. A gain always rounds to the same integer, so
  equal gains cost exactly the same and fall through to the total and the
  draw, which is the same on every read.
- **More than one round is not guaranteed the best product.** Several
  options per voter make the logarithm of a sum, which does not split; the
  exact answer is an integer program. Rounds take the best next step instead,
  which beats a round robin because each round weighs what voters already
  hold. `/choices` says so beside *Max options per voter*.
- **Bounded by its work**, about voters² × options for the first round and
  about half that for each later one (they get cheaper as options fill).
  Past `15,000,000` by that reckoning (or 2,000 ballots) it refuses as too
  large; the worst cases measured locally run three or four seconds, and
  Supabase's statement timeout (3s for `anon`, 8s for `authenticated` by
  default) is the real ceiling. On an assignment question `poll_tally`
  catches the refusal and carries no `kind_result`, so the page falls back
  to STAR's winner and the menu's modal says why.
- **It names who gets what**, so it needs a poll that shows who voted: an
  assignment question cannot be made without (`validate_poll_row` refuses
  it, and the create form holds the switch on, saying why), and the count
  refuses a poll that hides them. `poll_tally` carries `voters_shown` so
  `offers` can leave it off the menu. Names are what the roster shows: the
  typed name on an open poll, and on an invite poll the invitee's name or,
  where the poll shows addresses, their address (`ballot_voter_label`).
- **On screen an option has a *capacity*, and fills *slots***: the
  database's word for both is `places`. The answer is one card with two
  views, **Option view** (each option, *2 of 3 slots*, and who fills them)
  and **Voter view** (each voter alphabetically, *1 of 2 options*, and what
  they were given); it carries no headline count of who was placed, since
  both views show it. The option view also lists voters given none
  (`unplaced`).
- **It says nothing of anybody's stars**, even where ballots are published:
  they made the lists hard to read, and the published sheet has them. Nor
  does it count the options handed out by the stars they were given: beside
  who got what, that could say how a named voter scored on a private poll.
  `poll_assignment` is `assignment_count` less that count, which only the
  suite reads.
- **A count the reader shapes needs published ballots.** With every option
  given room for everybody and one option a voter, the answer is each named
  voter's favourite; remove it and count again for their second choice. So
  on a poll whose ballots are private, `poll_assignment` answers only an
  assignment question, and only as it was asked (nothing removed, no
  capacities or cap given); everything else it refuses. `offers` leaves the
  assignment off another kind's menu there, and `OptionAssignmentBody` draws
  no *Edit capacity* or removal (`canRecount`). The one count a private poll
  does show is the one its creator asked for when making it; a private poll
  cannot become an assignment later (`change_poll_choice`).
- **Capacities and the cap can be given after the fact**, like costs: an
  assignment question stores its capacities in `candidates.kind_value`
  (optional, none meaning one) and its cap in `polls.kind_value`; on any
  other written list every option starts at a capacity of one and every
  voter at one option, and *Edit capacity* (`PlacesEditor`) sends
  `p_places` and `p_per_voter`, held by `useAssignmentInputs` and never
  stored. **A reader may give an option a capacity of 0**, which is quicker
  than removing options one at a time; such an option is sent in
  `p_excluded` rather than `p_places`, since `validate_amount` holds a
  capacity to at least one, and nobody can be given an option with no
  capacity, so the count is the same.
- **Not on a sequential tally, and not on the sample's other questions**,
  as for the budget. The sample's assignment question answers its recorded
  count. **On a time poll it hands out times** (interview slots, shifts),
  each window given the same capacity; see [How far apart the windows
  start](#how-far-apart-the-windows-start), whose back-to-back default is
  what stops it seating two voters in overlapping slots.

**Consensus option** is for a choice everybody has to live with, a meeting
time above all: the option whose lowest score (its *floor*) is highest, so
whoever likes it least likes it as much as they can (maximin). Offered from
two options, where it can already differ from STAR's winner.
[`Consensus`](src/components/Consensus.tsx) is the modal and the card;
`51_consensus` holds the rules below.

- **Options sharing the highest floor are compared on their next-lowest
  score**, then the next, until one is ahead (leximin). STAR is not run
  between them: it would hand a tie on the floor to whichever option has
  the most stars, which is the opposite of what the question asks.
- **Options level on every score leave no winner**, and the card offers the
  coin between them (see [Settling a tie with a
  coin](#settling-a-tie-with-a-coin)). Level means given the same scores,
  not by the same voters. On a time poll a run of windows painted alike is
  level, so this is a real outcome there.
- **Every ballot counts.** A ballot giving every option 0 adds one 0 to the
  bottom of every option alike, so it pulls every floor to 0 but cannot
  change the winner: the comparison passes over it to the next score up.
- **Counted in the database**, on the same gate and the same press as the
  others (`get_poll_consensus` / `open_poll_consensus`, via
  `poll_consensus`), answering the winner, the highest floor, how many
  shared it, where the winner pulled ahead (`decided_at`) and against which
  option (`runner_up`), the options left level where there is no winner,
  and the top `poll_results_rows()` options in the consensus's order, each
  with its floor and total stars. Each option's scores sorted lowest first
  are an `int[]`, and Postgres compares arrays element by element, so the
  whole order is one `order by`.
- **The card is drawn as STAR's rounds are**: the winner centred under the
  kind's name (*Consensus option: …*), a **Tie-break** card where options
  shared the highest floor (on which score the winner pulled ahead and the
  runner-up's score there), then **Minimum scores**, every option's floor as
  a bar out of five.
- **Removing works as in Proportional winners** (`p_excluded`, held by
  `Consensus`, never stored, stopping at two options left). Not on the
  sample, which answers `consensus` in `samplePollData.ts`.
- **On a time poll a window is the mean of its granules**, so a window with
  one *Can't* hour in it scores 1–4, not 0, and only a window somebody cannot
  make at all has a floor of 0. `/choices` words it that way.

**Consensus winners** generalises the consensus to several options: a set
chosen together, each voter served by the option in it they gave the most
stars, so that the voter it serves worst is served as well as possible —
the egalitarian Chamberlin–Courant rule. For a few sessions of something
where each person needs only one, a meeting time above all (*Consensus
times* on a calendar). [`ConsensusWinners`](src/components/ConsensusWinners.tsx)
is the modal and the card; `56_consensus_winners` holds the rules below and
checks the search against trying every set.

- **Sets are compared as the consensus compares options**: fewest voters
  served 0 stars, then fewest served 1 or fewer, and so on (leximin on what
  each voter is served); then most stars in total; then a draw that is the
  same every time (a 28-bit hash of poll and option, summed over the set).
- **Each number is its own count.** The best three need not include the best
  two, so there is no counting every place once and cutting it
  (`ChoiceCount`'s trick). The number is required on the kind (`validate_kind`,
  2 to `SCORING_ROWS_MAX`), the modal opens on three or one fewer than the
  options (`consensusWinnersFor`), and changing it asks again. Offered from
  three options; asking for as many as there are chooses them all.
- **Counted exactly in the database** (`get_poll_consensus_winners` /
  `open_poll_consensus_winners`, via `poll_consensus_winners`), on the same
  gate and the same press as the others. Choosing the set is NP-hard (it is
  set cover underneath), so `consensus_set_search` is branch and bound:
  each option's voters are five bit masks (one per star level), what an
  option adds is a weighted `bit_count`, and the weights are powers of
  voters + 1, so one sum compares leximin. The worth is submodular (a voter's
  gain only shrinks as the set grows), which makes the bounds safe: the r
  largest gains, each level capped by what everything left could reach, and
  at the last pick only the head of the sorted list. **The masks live in a
  temp table, not an array**: subscripting a `varbit[]` inside a query walks
  it from the start every time, which made every node quadratic.
- **Bounded by its work** (`p_budget`, options looked at), refusing past it
  rather than answering with a set it has not shown to be best. Measured
  locally on painted calendars of 20 voters: 125 windows choose two times in
  20ms, three in 60ms and four in under a second; 500 windows choose three in
  0.6s and refuse four, in under two seconds. The budget is kept under
  Supabase's 3s `anon` statement timeout. On a consensus winners question
  `poll_tally` catches the refusal as it does the assignment's, and carries
  no `kind_result`. Over 5,000 ballots is refused outright, since the weights
  must fit a bigint.
- **It names no one winner**, so a question of the kind is never settled
  with one (`poll_names_one_winner`) and reads *Results ready*, below three
  options STAR's winner standing.
- **Removing works as in Proportional winners**, stopping at three options left.
  The sample can neither remove nor change the number: it answers the count
  `scripts/sample-poll.sql` recorded at the modal's opening number.
- Like the consensus it is easily gamed, and `/choices` says so.

**Group formation** (`kind` `groups`, or `mixed_groups` for *Minimize
group similarity*; one choice on the form, two kinds stored, as a budget
is) splits the voters rather than choosing options: `kind_value` groups,
required, 2 to `SCORING_ROWS_MAX`, sized as evenly as can be (larger
first), and more groups than voters leaves some empty. Two voters are
Σ (stars apart)² over every option; a grouping is that summed over every two
voters in one group, made as small (alike) or as large (mixed) as the
search finds. [`GroupFormation`](src/components/GroupFormation.tsx) is the
modal and the card; `65_group_formation` holds the rules below and checks
the search against trying every split.

- **Found by search, not proven best** (`voter_groups`): seeded starts
  (seeds far apart for alike, a hashed deal for mixed), then swaps between
  groups and moves from a group one larger to one smaller while either
  helps, keeping the best start. Voters are visited in an order hashed from
  poll and ballot and only strict improvements are taken, so every read
  gives the same groups. Distances are bit counts over five per-level masks
  per ballot, not a sum per option. Fewer starts as polls grow; past 500
  ballots, or voters² × (options + 50) over 90 million, it refuses (under two
  seconds locally at the edge), and `poll_tally` then carries no
  `kind_result`.
- **It names voters**, so it needs a poll that shows them, at creation
  (`validate_poll_row`, and the form's switch held on) and when counted.
  Invitees who did not vote are listed apart (`not_grouped`).
- **The number and direction are the reader's on any such poll**, held by
  `useGroupsInputs` and never stored, private ballots included: groups say
  who voted more alike than whom, never how anybody scored, and the card
  shows no distances, which on a group of two would be one. No option can
  be removed, since grouping on one option is grouping by its score.
- **Each group can *Make choice***: the *More results* menu over that
  group's own tally, with every modal counting that group's ballots alone.
  That says how its voters scored, so only where ballots are published
  (`poll_group_count` refuses otherwise). The browser names a group by its
  number, direction and place (`GroupRef`), never by ballots, and the
  database forms the groups again. Every count reads its ballots and scores
  through `counted_ballots` / `counted_scores`, which `poll_group_count`
  narrows with the transaction-local `app.counted_ballots` for its call, as
  `app.sequential_given` weighs ballots; a new count must read through them
  too. A group's menu offers neither group formation nor the *Sequential*
  or *Weighted variant*, and its modals say which group they count (`CountingGroup`).
- **It names no one winner** (`poll_names_one_winner`): the badge reads
  *Results ready*. Not with a sequence or a budget; on a calendar it groups
  people by availability.
- **The sample cannot form them again** or count a group: it answers the
  grouping recorded at the modal's opening number (`groupsFor`: three, or
  two under six voters), kept alike.

**It is a separate request, made when the button is pressed**
(`get_poll_ranking` / `open_poll_ranking`, via `poll_ranking`), because the
ladder is the most expensive thing the app asks the database for and most
readers never open it. `poll_tally` runs the head round and stops — unless
the question asked for the ranking (see below). Opening the
modal re-runs the head round (first place is part of the ranking), and the
modal has a loading state; whether the button appears is decided from the
option count the tally already carries.

**The gate is one function, not four**: both ranking functions call the same
`assert_results_readable` / `open_results_poll_id` as the results functions,
since the ranking discloses more than the tally. `17_ranking_is_gated` holds
each refusal.

The modal states two consequences:

- **The headline runoff's loser is often not second**: it still has to beat
  the third-highest scorer.
- **Most pairs never meet.** n options take n−1 runoffs out of n(n−1)/2
  pairings. Where two met, the loser is placed lower; elsewhere an option can
  be preferred to one placed above it. Only first place is STAR's own output.

#### A question asks for the result it opens on

A question's `kind` is what it asks for, picked on the create form as
*Choice*, and changeable until the results are out (see [Changing the
choice after the first answer](#changing-the-choice-after-the-first-answer)): `option` (*Best option*, the default),
`consensus` (*Consensus option*), `consensus_winners` (*Consensus
winners*), `ranking` (*Multiple winners*), `multiple` (*Proportional winners*),
`fractional` (*Fractional winners*), `budget`, `ranking_budget` and
`fractional_budget` (the budget variant of proportional, multiple and
fractional winners), `assignment` (*Option assignment*) or `groups` and
`mixed_groups` (*Group formation*, kept alike or mixed). **The kind never changes the ballot**:
whether it is a calendar is the schedule, the *Time poll* variant on the form, so
every kind but a budget can be asked of a meeting time (see [A poll that
finds a time](#a-poll-that-finds-a-time)). On a calendar some kinds read
as times (*Best time*, *Consensus time*, *Consensus times*, *Time
assignment*; `choiceOf` and `choiceLabel`), wherever a kind is named — the
form, the answer's bar, the modals, *More results* — and so do the
numbers' labels (`choiceNumberLabel`). The names are in
[`lib/choices.ts`](src/lib/choices.ts), with `offers`, the option counts
each result is offered from. The form's *Choice type* and *Variant* labels
each carry an info icon opening a popover that links to `/choices` or
`/variants` (in a new tab, so the form survives), in place of any
explanation on the form itself.

- **The tally carries the asked-for result** (`kind_result`), so a finished
  poll still opens in one read and the wait is one shape. `poll_tally` calls
  the same function the menu's modal does, with nothing removed, so the two
  never disagree; below the size the kind is offered at it carries none, and
  the page shows STAR's winner. The cost is the ranking's (or the count's) on
  every read of the result, which the creator asked for.
- **It takes the winner's place.** `ChosenResult` draws the modal's own body
  (`RankingBody`, `MultipleWinnersBody`, `FractionalWinnersBody`,
  `ConsensusBody`, `ConsensusWinnersBody`, `BudgetBody`, `OptionAssignmentBody`) in a card at the top, handed the carried result, so it
  asks for nothing until an option is removed. The runoff and the score round
  follow as usual (they are how the first place was chosen, and on a
  consensus how STAR alone would have chosen); the winner's banner and
  STAR's coin are not drawn. A consensus carries its own coin where options
  are left level, and a consensus time (or each consensus time of several)
  its own *Add to calendar*.
  *More results* offers the others, not the one already on the page.
- **One number per question** (`polls.kind_value`), whose meaning belongs to
  the kind: places to rank, winners to choose, the budget, the most options
  an assignment gives a voter. For a ranking or winners, a dropdown of 2 to
  `SCORING_ROWS_MAX` beside *Choice*, because the database counts no more
  places than that (`validate_kind`); null means as many as it holds, except
  on consensus winners, which must have one. An
  assignment's is a dropdown of 1 to `SCORING_ROWS_MAX`, null meaning one
  (`CHOICE_NUMBER` holds each kind's list). A budget is a number box and
  must be given. A kind that takes none must have none
  (`polls_kind_value_ck`).
- **The reader can try another ranking or number of winners** (`ChoiceCount`), in the card only,
  opening on the poll's own. Every place is already counted, so it is a cut
  of the answer on screen (`cutTo`, a shared place kept whole) and costs no
  request. The *More results* modals have no number and show every place: a
  reader who went looking for the ranking wants the whole of it.
- **An option has a number too** (`candidates.kind_value`): its cost on a
  budget question, where every option must have one, or its places on an
  assignment question, where none means one; no other kind may have one
  (`option_cost`). It travels under the name its kind gives it, `cost` or
  `places` (`option_number`, `optionNumberOf`), through every door into
  `candidates` — creation (`p_option_costs` on `create_poll`, which carries
  either; `cost` or `places` on each option of a group's question), the
  plural suggestion doors and the creator's correction — and is read back
  under the same name beside each option (`open_poll_view`, `poll_page`).
  The create form and `CollectOptions` draw one number box beside each name
  on those two kinds; the ballot never shows it.

`50_a_question_asks_for_its_result` covers the rules and that the carried
result is the modal's.

#### Changing the choice after the first answer

**The choice and its number can change until the results are out**, on the
question on screen (`change_poll_choice`, from **Edit choice** in
`CreatorControls`), live polls included. The ballot never shows the kind, so
nobody voted under it; a change only moves which result the page opens on,
and on a live poll which result is drawn under the question. The results
carry no note of it, unlike a late option edit: no vote was cast against a
choice a voter could see.

- **The variant stays.** A calendar is the ballot; a sequence's and a
  weighted poll's weights were claimed by each ballot as it was cast, so
  those keep to the choices they take; a budget poll keeps to the budgeted
  choices and its costs and budget.
- **A poll with private ballots cannot become an option assignment**: with
  room for everyone and one option each, it names every voter's favourite,
  which is why *More results* offers an assignment only where ballots are
  published. One asked for at creation stands.
- **What it may become is the database's answer** (`poll_choice_kinds`),
  asked when the modal opens, so the modal offers only what would be
  accepted. The kinds that name voters still need a poll showing them.
- **An assignment's places go** when it stops being one; a budget's costs
  stay.

`74_change_the_choice` covers the rules.

#### The results stop at ten, and every score is a button away

**The database sends ten rows of the scoring round and ten places of the
ranking** (`poll_results_rows()`), since a time poll can have hundreds of
options, every reader scrolls past the score list to reach the rest, and every
place in the ranking is a STAR round over every ballot. `poll_tally` carries
the field's size as `option_count`, which decides the wording and which tools
*More results* offers. `poll_ranking` stops once ten places are filled (a tied
tenth place is kept whole), and names each place's runoff opponent itself
(`finalist_names`), since that option may be below both cuts.
`SCORING_ROWS_MAX` is the browser's copy of the number, for skeletons and
wording; `limits.test.ts` holds the two together.

The cut cannot lose a finalist: `poll_tally` orders by total and lifts a
tie-break winner above those it tied with, so the finalists are the first two
rows. It also bounds the bars' 40ms stagger (`Results.module.css`).

**All scores** ([`AllScores`](src/components/AllScores.tsx)) sits under a
cut score round, beside *The top 10 of N options*, and opens every option's
total and average in a modal. It is its own request, made on the press
(`get_poll_scores` / `open_poll_scores`, via `poll_scores`), gated exactly as
the tally is. It is plain sums — no tie-breaks, no runoff — ordered by total
then name; the browser lifts the finalists above options they tied with, from
the tally it holds, so the two lists agree. `47_results_stop_at_ten` covers
the cuts and the gate.

**The tie-break's lists stop at twenty** in the browser
([`RESULTS_ROWS_MAX`](src/lib/resultsRows.ts)), as does the sentence naming
who tied (`NameList`'s `max`, "and 28 others"); they come whole from
`scaled_star_round`. `capRows` cuts and `count` words the remainder.

#### The runoff comes first

The runoff is drawn straight under the winner and the scoring round below it
— the opposite of the order STAR runs them — because the runoff elects the
winner, and a reader seeing a score-round leader who lost needs the
explanation next to the name. `TallyShape` follows the same order.

#### Each round carries its own tie-break

Two rounds, **Runoff** and **Scoring**, each a heading over one card
([`RoundCard`](src/components/RoundCard.tsx)). A round's tie-break is behind a
**Show tie-break** button at the right of its heading, which slides a panel
over the round's card. The scoring round's panel holds the ties broken to fill
the runoff; the runoff's holds how a level runoff was settled (total score,
then five-star votes, each marked *Decisive* or *Still tied*). **The card
never changes height**: a longer tie-break scrolls inside it. The hidden side
is `inert`.

**The runoff is half a pie** (`RunoffChart`, on `@mantine/charts`): one
finalist's voters from the left, the other's from the right, names under each
end, so the winner is visible before any number. **At most two slices**: voters
who scored both finalists the same are counted in a line under it, except in a
runoff nobody took a side in, drawn as one grey slice. It is a full pie centred
on the bottom edge of a half-height box. It sweeps in except under reduced
motion (it animates from JavaScript, so it checks `useReducedMotion`). Its
stylesheet is imported in `Results.tsx`, so ballots never fetch it.

### Poll variants

A question asks for one result (its *Choice*, the `kind`) and may take **one
variant at most** on top: a **time poll** (a calendar ballot), a **sequential
poll** (ballots weighed by what their voters won before), a **weighted poll**
(ballots weighed by what the creator gave each voter) or a **budget poll**
(options with costs, winners bought out of a budget). The create form draws a
*Variant* select beside *Choice type* listing only the variants that choice
can take (`variantAllowed` in [`lib/choices.ts`](src/lib/choices.ts)), and
`/variants` explains them.

- **Each is stored where it already was.** A time poll is a `schedule`, and
  a sequential poll and weighted voters are both `carried_weights`, each row
  holding one number: `given` for a sequence, `weight` for weighted
  voters. A budget changes the count, so each
  choice that takes one is a kind of its own: multiple winners with a budget
  is `ranking_budget`, proportional winners with a budget `budget`,
  fractional winners with a budget `fractional_budget` (`budgetKindOf`,
  `choiceOfKind`). On each the question's number is the budget, standing
  where the number of winners would.
- **Which choices take which.** A calendar: every one. A sequence: what STAR
  decides (best option, multiple winners, proportional winners;
  `SEQUENTIAL_KINDS`). A weighted poll: those and fractional winners
  (`WEIGHTED_KINDS`). A budget: multiple, proportional and fractional
  winners.
- **Not combined**, so no pairing needs a meaning of its own: the database
  refuses a schedule on a budget kind (`validate_calendar_kind`,
  `polls_schedule_ck`) and carried voters on a schedule
  (`insert_carried_weights`), and a budget kind is never one STAR's weights
  apply to. A question made before the rule that has both keeps both.
- **The form keeps every variant's fields** whatever is picked, as it keeps
  the calendar, and sends only the one that applies (`variantOf`); a choice
  that cannot take the picked variant leaves the question with none.
- **Three can be tried after the fact** from *More results*: the
  *Sequential variant*, the *Weighted variant* and the *Budget variant* (see
  [Results and the other answers](#results-and-the-other-answers)). A
  calendar cannot, since it is the ballot.

### Sequential polls

A sequential question counts every ballot at the strength proportional
winners would give it, 5 ÷ (5 + N), N being the stars its voter gave the
winners of earlier polls, so over a run of polls the wins are shared out
instead of the largest group taking each one. `/variants` explains it;
`53_sequential_polls` holds the rules below.

- **Nothing links one poll to the next.** A question is sequential exactly
  when it carries earlier voters (`carried_weights`: a name on an open poll, an
  invitee's address on an invite poll, and N), given on the create form under
  the *Sequential poll* variant. On an invite poll the rows are the invite
  list (`carriedForInvitees`), so the creator types only stars, and an
  invitee left without any is new to the run. Only the choices STAR decides can take it
  (`SEQUENTIAL_KINDS`, `insert_carried_weights`): a consensus or a split
  would ignore the weights. *More results* leaves those out on a weighted
  tally for the same reason.
- **A ballot takes its N from the row its voter matches** (`ballots.given`,
  `claim_carried_weight`): the row matching the invitee's address, or the
  open ballot's name, case-insensitively, claimed once. A ballot matching
  nobody is a newcomer, at the N that gives it **the average weight** of the
  carried rows (`newcomer_given`) — the average of weights, not of N, which
  would start a newcomer below the average. A revision moves N only by
  changing an open ballot's name.
- **The tally reads the weights off the ballots** (`poll_round`, through
  `poll_ballot_weights`). A ballot of a question that carries nobody weighs
  exactly one, so **one round counts every question**, `scaled_star_round`
  (via `weighted_star_round`); an unweighted round of its own would be a
  second copy of STAR's rules to keep in step. Its figures are rounded to six
  places, so equal sums compare equal, and trimmed, so an unweighted count
  reads as whole numbers. The head round, the kept winner, multiple winners,
  *All scores* and proportional winners (which starts each ballot from its N
  and charges on top) all go through it; the tally says `weighted`
  (`poll_is_weighted`), and every count is then a weighted sum, read out to
  two places (`figure` in `plural.ts`).
- **Weights are scaled so the strongest ballot counts as one**
  (`poll_ballot_weights`). No comparison changes, the figures stay readable
  after many polls, and the published sheet's *Weight* column
  (`lib/ballotWeight.ts`) is the tally's own numbers. A
  weight is an exact fraction where N is whole.
- **A sequential question shows who voted and the ballots, or neither**
  (refused otherwise, and one switch on the create form): a weight is a
  function of what its voter gave earlier winners, which the creator typed,
  so on an anonymous sheet it would say whose ballot it is.
- **An open poll matches by name.** Showing voters, the name box offers the
  earlier voters still to vote (`carried_names` on `open_poll_view`; a
  Mantine `Autocomplete`, so a new name can still be typed). Hiding them, the
  ballot sends the name this browser last answered under, which finds the
  weight and is then discarded like every name on such a poll; no list is
  shown, since a list losing names as they vote would be a roster.
- **Showing voters, the roster shows who is still to vote**: the same
  `carried_names`, drawn after the names that have voted as outline chips
  (*Pending*, then *Did not vote* once closed), as an invite poll's roster
  draws an invitee still owed (`NameRoster`'s `pending`). So a voter whose
  typed name missed their row sees it still waiting.
- **A ballot's N follows its name.** Changing the name on *Edit vote* lets go
  of the row the old name claimed and claims the one the new name matches,
  or makes the ballot a newcomer (`open_poll_revise`); the name box offers
  the unclaimed names there too. It grants nothing new: any unclaimed name
  could be typed when casting. Ballot names are unique within a poll, so the
  row a name claimed is the row that name matches.
- **A voter who skips a poll keeps their N**: their row stays unclaimed, and
  `get_poll_carried_weights` (creator only, on a question showing voters)
  hands it to the next sequel.
- **A tie charges nobody.**

**Create sequel poll** (`CreatorControls`, once the results are out) opens
the create form at `#/new?sequel=<id>`, which is *Duplicate* plus, for each
STAR question, the earlier voters worked out by `carriedFrom` in
[`lib/sequel.ts`](src/lib/sequel.ts): every published ballot's N plus the
stars it gave this poll's winners (several winners: the places the question
asked for, else the first), then the voters who skipped. Other questions copy
as ordinary ones, and so does a time question, which cannot be sequential too. It reads every voter's own scores, so **it fills in only
from a poll that publishes ballots with names on them**; on any other poll the
button opens a modal saying why, and the creator can still type the voters
in. Everything it fills in stays editable: it does nothing the creator could
not.

### Weighted polls

A weighted question counts every ballot at a weight its creator
gave the voter: a household voting as one, units in a building, shares in a
co-op. `/variants` explains it; `66_weighted_voters` holds the rules below.

- **The sequence's machinery, with a fixed number.** The creator's list is
  `carried_weights` rows holding a `weight` (never a `given`), sent as
  `carried` with `{ voter, weight }` items on the create form's *Weighted
  poll* variant. A ballot claims its row by address or name
  (`claim_voter_weight`) and keeps the weight on `ballots.weight`.
  `poll_ballot_weights` multiplies the two kinds of weight, so every count
  that reads it (the head round, the kept winner, multiple winners, *All
  scores*) needed nothing else.
- **Only listed voters vote.** No newcomer's weight: a ballot whose voter has
  no row is refused, and one naming a row already claimed is told that name
  has voted. On an invite poll every invitee must have a weight at creation,
  and `invite_voter` takes one for anybody added later; `uninvite_voter`
  takes the row with them. On an open poll a stolen name is caught by the
  voter it belongs to, who finds it taken.
- **So the name box is a list to pick from** (a searchable `Select`, on
  `weighs_voters` from `open_poll_view`), where a sequence's is a box to
  type in. Changing a vote offers the ballot's own name too, since a claimed
  name is not among those still to vote.
- **Voters and ballots are always shown.** Unlike a sequence, *neither* is
  not on offer: a creator choosing weights freely (1, 10, 100) could read
  private ballots off the totals, and on a poll hiding its voters the refusal
  "has already voted" would itself be a roster. The create form holds both
  switches on, saying why (`WEIGHTS_SHOWN`).
- **Weights are shown as written**, nothing scaled (`sheetWeightLabels`), so
  a total reads in the creator's units. Above 0, at most `WEIGHT_MAX`, to
  two places (`validate_voter_weight`).
- **Proportional winners starts each ballot at its weight** and charges on
  top: weight × 5 ÷ (5 + SUM). **Fractional winners folds its patterns by
  weight** rather than by head, which is Nash welfare with each voter's
  satisfaction raised to their weight: a weight of 3 is three voters' share.
  A sequence's weights are not split, so the tally says which kind it carries
  (`voter_weights`), and *More results* offers fractional winners only on
  this kind.
- **A weight follows an open ballot's name**, as N does, except that a name
  off the list or already claimed refuses the whole revision.
- **The creator alone reads the weights back** (`get_poll_voter_weights`),
  for *Duplicate*, which copies them, and for the invite list, which shows
  each beside its invitee; a sequel keeps a weighted question weighted.
- **Not with the *Sequential*, *Weighted* or *Budget variant*** after the
  fact: one variant per question.

### Tie-breaks

Documented for readers at the foot of [`/star`](src/pages/Learn.tsx) and implemented in
the migrations. A score-round tie between **two** options goes to the one more
voters preferred head-to-head, then the one with more five-star ballots, then
random (by id); a tie of **three or more** goes straight to five-star counts,
then random. These are the STAR Voting project's published rules, as
[BetterVoting](https://docs.bettervoting.com/help/ties.html) runs them. A
runoff tie goes to the higher total score, then to five-star counts; if still
level, there is no winner and the app reports the tie. **Change a rule in the
SQL, *What is STAR?* and `test/sql/cases/` together.**

Head-to-head is not tried on ties of three or more: a round-robin is quadratic
in the tied group (time polls tie dozens of windows) and hard for readers to
follow.

**A head-to-head step is reported as the comparison it is.** `scaled_star_round`
sends the pair in `steps[].matchups` (always one: both options, voters
preferring each, voters scoring them equally), and `Results.tsx` words it as
the runoff does — "3 voters preferred each, 2 scored them equally". It is an
array because recorded payloads, including the sample, use that shape.

**Rules are named in order, not numbered**: *First rule: Head-to-head
preference*, *Second rule: Five-star votes*.

The counts ride in the payload. `TiebreakStep` is a union on `rule`, so a
head-to-head step cannot be read without its matchup.

### Settling a tie with a coin

When the card names its answer as **Tie**, every rule is spent. It carries **Flip a
coin**, whose modal names one finalist — or, on a consensus, one of the
options level on every score, which can be more than two (`drawOne`, which
for two is the same coin).

**It is not part of the election**: `winner_id` stays null, the poll list
still shows a tie, the modal says so, and nothing is written.

**Every reader gets the same side.** A per-browser draw would give different
readers different answers. `src/lib/coinFlip.ts` hashes the poll id and the
two finalists' ids (sorted) and reads one bit (among more, the hash modulo
their count) — stable on every device, with no
write, no race and no new grant, and the sample poll works too. It cannot be
rigged: the ids are uuids Postgres minted, and the option list is fixed long
before a tie is foreseeable. The hash is FNV-1a with murmur3's avalanche, which
is load-bearing (raw FNV's lowest bit is the parity of the input bytes).
`coinFlip.test.ts` asserts stability and fairness.

**The coin turns** — an exception to the Motion rule, as is the fractional
wheel, because the point is to be seen to be a coin. It takes twice `--motion-slow` and ends on a whole
number of turns. Reduced motion shows the resting frame; the result is also
stated in text.

### The sample poll

The home page's *Example poll* and *Example result* tiles open it.

#### The sample poll is a recording, not rows

`/#/sample-movie` is a three-question poll ("Movie night") still taking
votes; `/#/sample-result-movie` is the same poll after nine people finished
it. The first question is a list with descriptions, the second an option
assignment (`/#/sample-snacks`: a snack each, with only so much of each, so
Gina and Iris cannot both have the one tub of ice cream), the third a
calendar (a Friday evening and a Saturday daytime) asking for the consensus
time, so both ballots are shown. None of it exists in Supabase: it is
answered from [`src/lib/samplePollData.ts`](src/lib/samplePollData.ts), which
`scripts/sample-poll.sh` generates by building the throwaway database, making
the poll **through the app's own functions** (`create_poll_group`,
`open_poll_submit`, `close_poll`), and recording what `open_poll_view`,
`open_poll_results`, `open_poll_ranking`, `open_poll_multiple_winners`,
`open_poll_fractional_winners`, `open_poll_consensus`,
`open_poll_consensus_winners`, `open_poll_scores` and `open_poll_ballots`
answer, and `open_poll_assignment` of the assignment question.

**The finished copy also carries the three variant examples**, served under
ids of their own (`weighed`, `weightedVoters` and `budgetted` in
`samplePoll.ts`):

- `/#/sample-result-movie-as-sequential`: the film question weighed as a
  sequential poll, with the stars each voter gave last month's winners
  written beside the question in the generator (`example_given`). Every read
  the page makes is recorded under those weights (the generator sets
  `app.sequential_given` as `poll_sequential` does), so the whole page,
  sheet included, is the weighted count: Paddington 2 wins where the plain
  count elects Knives Out.
- `/#/sample-result-movie-as-weighted`: the film question with Diego voting
  for himself and two kids (3) and Hugo for himself and a partner (2)
  (`example_weights`). A question takes its weights at creation, so the
  generator writes them straight onto the throwaway database's rows, records
  every read, and puts them back. Paddington 2 wins the runoff 6 to 5.
- `/#/sample-result-snacks-as-budget`: the snack question as a budget poll,
  its prices and budget written in the generator (`cost`, `budget`) and
  counted with `open_poll_budget` as proportional winners, the page opening
  on that count.

`/variants` links all three, and the calendar question. The old sequel's ids
(`sample-sequel-*`) redirect to them (`SAMPLE_ALIASES`). **No sample id may
be twenty-two characters long**: that is a short poll id's length, and the app
would send it to the database (`pollId.test.ts` checks every recorded id).

- **Nothing about the sample is computed in the browser.** Every number came
  from `poll_round()` and `poll_ranking()`. To change what it shows, change
  the ballots in [`scripts/sample-poll.sql`](scripts/sample-poll.sql) and
  regenerate.
- **No count on the sample may come down to a draw.** Ballot and question
  ids are random on every run, and the draws that settle the last ties (the
  assignment's, the score round's by id) are hashed from them, so a tie
  would change the answer from one regeneration to the next. Iris gives
  chocolate 3 rather than 4 for that reason: at 4 her seating and Gina's
  tie exactly.
- **Nothing about the sample is in the database**, where it would be purged
  at six months and votable by anyone holding the link.

The generator pins ids and timestamps from each question's readable name, so
regenerating changes the file only where the poll changed. It keeps a
`sample.link` table for the run, mapping the real uuids to the readable names
substituted into the recording.

#### How the pages know

They do not. Every open-poll call goes through `openPollRpc` in
[`src/lib/samplePoll.ts`](src/lib/samplePoll.ts), the only thing that decides
what answers it. The `sample-` prefix cannot collide with a uuid, and the ids
are words so the links can be read aloud.

**The router must also recognise a sample id**: `PollPage` sends it straight
to `PublicPoll`, because asking the database about `sample-movie` errors on the
uuid cast. `isSampleId` is exported for that. An unknown `sample-` id gets
`PublicPoll`'s *poll not found*, not the sign-in screen.

- **The data is `import()`ed**, not bundled.
- **The open copy takes a vote** and behaves like a real poll afterwards; the
  vote goes nowhere, as the poll's description says.
- **The vote lasts for the visit.** Ballots live in a module-level map in
  `samplePoll.ts`, and `PollPage` clears them (`forgetSampleBallots`) on
  leaving the poll routes, so a returning reader gets a fresh ballot. The
  strip's ticks go with them.
- **Its last ballot leads to the finished copy**: `nextUnansweredKey` plus one
  step for the sample alone. A revision moves nobody.
- **The sample is never subscribed to**, so nothing reads ahead for it:
  `PublicPoll` reads the question on screen, holds its neighbours itself,
  and draws a held read before paint on a crossing, as `prefetched` is drawn.
- **The home page's sample tiles open in this tab**; links off the site open a
  new tab.
