# Your task: make invite codes expire after 7 days

> **Status: already done** — Jennifer shipped this on 13 December 2026; the finished
> version is `backend/invite-expiry.sql`. Kept as a worked example of how a small
> backend change goes, and because the Sitting 1 setup is worth doing anyway.

Welcome aboard. This is a real change that we'll ship — it isn't busywork.

You've not used Supabase before, so this guide starts from zero. Take it in three
sittings if you like. Nothing here can damage the live app: you'll be working in
your own private copy of the database.

**What you're building, in one sentence:** when a coach invites a client, the code
they're given stops working after 7 days, and the app says "this code has expired"
instead of pretending it never existed.

**Why it matters:** right now a code mailed in January still works in December.
Anyone who ever saw that code — forwarded email, old screenshot, shared laptop —
can still join that coach's client list and read their training.

---

## Some background, so the rest makes sense

Gymnazo keeps its data in **Postgres**, a database, hosted by a company called
**Supabase**. A database is a set of tables, like spreadsheet sheets. The one you
care about is `clients`.

Each row in `clients` is one person's training. A row can be in one of two states:

- **active** — a real person's training, attached to their account
- **invited** — a placeholder a coach made. No account on it yet, and it carries an
  `invite_code` like `K7F2QX`. When the client types that code, the row becomes theirs.

You'll find all of this written out in `schema.sql`, in this same folder. That file
*is* the database: running it creates everything. Don't be put off by its length,
you only need about 20 lines of it.

---

## Sitting 1 — get your own database (about 30 minutes)

Never test against the real one. You get your own, free.

1. Go to https://supabase.com and sign up (GitHub login is fine).
2. Click **New project**. Name it `gymnazo-dev`. Choose any region near you.
   Set a database password and save it somewhere — you probably won't need it,
   but losing it is annoying.
3. Wait about two minutes while it builds.
4. In the left sidebar click **SQL Editor**, then **New query**.
5. Open `backend/schema.sql` from this repo, select all of it, copy it, paste it
   into that box, and click **Run**.
6. You should see **Success. No rows returned.** That's what success looks like
   here — it means every table and rule was created.

**Checkpoint:** click **Table Editor** in the sidebar. You should see five tables:
`coaches`, `clients`, `templates`, `exercises`, `photos`. They're all empty.

Now give yourself something to look at. A coach row has to belong to a real login,
so make one first: sidebar → **Authentication** → **Users** → **Add user** →
**Create new user**. Any email and password will do (`coach@test.com`). Then copy
the **UID** it shows you — a long string like `8f14e45f-ceea-467a-9c2b-...`.

Back in **SQL Editor**, new query. Paste the UID where it says `PASTE-UID-HERE`:

```sql
insert into coaches (id, user_id, data)
values ('coach_test', 'PASTE-UID-HERE', '{"name":"Test Coach"}');

insert into clients (id, coach_id, status, invite_code, data)
values ('client_test', 'coach_test', 'invited', 'ABC123', '{"name":"Test Client"}');
```

(If you skip the Authentication step you'll get a *violates foreign key constraint*
error. That's the database refusing to have a coach who isn't a real person — which
is exactly what it should do.)

Then run this, which is how the app checks a code before someone has an account:

```sql
select invite_info('ABC123');
```

You should get back something containing `Test Coach`. **That's the thing you're
about to change.** Have a poke around the Table Editor before you move on — look at
the `clients` row you made, and the columns it has.

> One oddity to know about: in the SQL Editor you are the database owner, so the
> security rules don't apply to you. That's why you can insert rows freely here but
> the app can't. It's normal.

---

## Sitting 2 — the change itself

Work in a new file: **`backend/invite-expiry.sql`**. Don't edit `schema.sql`.
Jennifer and Claude are editing other files, and keeping yours separate means
your work can't clash with theirs.

There are three pieces.

### Piece 1 — remember when each code dies

The `clients` table has no idea when an invite was made, so it can't know when
it's old. Give it a new column, `expires_at`, that holds a date and time, and
that fills itself in with "7 days from now" whenever a new invite row is created.

Things to look up: `alter table ... add column`, the `timestamptz` type,
`default`, and how to add 7 days to `now()`.

**Checkpoint:** run your file, then look at `clients` in the Table Editor. Your
`client_test` row should now have an `expires_at` about a week from now. Insert a
brand new invite row and check that one too.

### Piece 2 — stop `invite_info` describing a dead code

Find `invite_info` in `schema.sql` (around line 199). It's a small function that
takes a code and returns the coach's name, and it has a `where` line listing the
conditions a code must satisfy. There are three of them today.

You need a fourth: the code must not have expired. Copy the whole function into
your file, add the condition, and run it.

**Checkpoint:** prove it both ways. Make an invite that is already stale:

```sql
insert into clients (id, coach_id, status, invite_code, data, expires_at)
values ('client_old', 'coach_test', 'invited', 'OLD999', '{"name":"Old"}',
        now() - interval '1 day');

select invite_info('OLD999');   -- should come back empty
select invite_info('ABC123');   -- should still name Test Coach
```

If the first one still returns the coach, your condition isn't doing what you
think. Don't move on until both lines behave.

### Piece 3 — stop `join_with_code` accepting a dead code

This is the function that actually hands the training row over, just below
`invite_info` in `schema.sql`. It's longer, but you only care about its first few
lines, where it looks the invite up and, if it can't find one, returns
`{"ok": false, "why": "nocode"}`.

Two things to do:

- Make it refuse an expired code.
- Make it say **`why` = `expired`** in that case, not `nocode`. The app needs to tell
  these apart so it can show the right message. "That code doesn't exist" and
  "that code has run out" should not look the same to the person typing it.

Hint on shape: it's cleaner to *find* the invite whether or not it's expired, then
check the date separately, than to bolt the date onto the lookup. That way you know
which of the two messages to send back.

**Checkpoint:** running `select join_with_code('OLD999');` on its own returns
`{"ok": false, "why": "signin"}`. That's correct, not a bug — the SQL editor isn't
logged in as anybody, and that's the first thing the function checks.

To get past it, tell the editor to pretend to be your test user. Use the same UID
from Sitting 1, and run **both lines together in one go** — it only lasts for the
one run:

```sql
select set_config('request.jwt.claims', '{"sub":"PASTE-UID-HERE"}', false);
select join_with_code('OLD999');
```

Expected: `{"ok": false, "why": "expired"}`.

Then try `ABC123` the same way. That one should come back `"ok": true` with the
coach's details — and it really does accept the invite, so `client_test` is used up.
Make a new invite row if you want to run it again.

(Don't edit the `auth.uid()` check to get around this. Seems quicker, but leaving
that line out by accident would let anybody accept anybody's invite.)

---

## Sitting 3 — hand it over

In the file, at the top, write a short comment block saying what it does and how to
run it — copy the tone of the top of `schema.sql`.

Then send Jennifer:

1. The file `backend/invite-expiry.sql`.
2. The output of your checkpoint queries — paste what the SQL editor printed.
3. Anything that confused you or that you're unsure about. Say it plainly; it's
   useful, not embarrassing.

Don't run anything against the live database. Jennifer does that.

---

## Rules of the road

- **Never paste the live project's keys or URL anywhere**, and don't connect to the
  live project. Your `gymnazo-dev` project only.
- **Don't edit `schema.sql`, or any `.js` file.** Those are being worked on.
- The app's error message for an expired code is Claude's job, not yours. You just
  need to return `why = expired`; the message gets wired up afterwards.
- Re-running your file should be safe and repeatable — same as `schema.sql`, which
  can be run over and over. Look at how it uses `if not exists` and
  `create or replace`.

## If you get stuck

Being stuck for an hour is learning. Being stuck for two days is waste. Ask.

Good things to search: "postgres add column default", "postgres timestamptz now
interval", "supabase create or replace function". The Supabase docs are good.

The answers are at the bottom of this file. Have a real go first — but if you're
sinking, look. Reading a working answer and understanding *why* it works is also
learning, and it beats giving up.

---
---

## Answers — try first, then look

<details>
<summary>Piece 1</summary>

```sql
alter table public.clients
  add column if not exists expires_at timestamptz default (now() + interval '7 days');
```

Note what happens to invites that already exist: they get 7 days from the moment you
run this. That's deliberate and kind — it doesn't kill codes that are in the post.
</details>

<details>
<summary>Piece 2</summary>

```sql
create or replace function public.invite_info(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('coach', coalesce(nullif(co.data->>'business',''), co.data->>'name'))
  from clients c join coaches co on co.id = c.coach_id
  where c.invite_code = upper(trim(p_code)) and c.status = 'invited' and c.user_id is null
    and (c.expires_at is null or c.expires_at > now())
$$;
```

The `is null` half matters: a row that somehow has no expiry shouldn't be treated as
expired. Be generous in what you accept.
</details>

<details>
<summary>Piece 3</summary>

Only the opening of the function changes. Replace these two lines:

```sql
  select * into inv from clients
    where invite_code = upper(trim(p_code)) and status = 'invited' and user_id is null for update;
  if not found then return json_build_object('ok', false, 'why', 'nocode'); end if;
```

with:

```sql
  select * into inv from clients
    where invite_code = upper(trim(p_code)) and status = 'invited' and user_id is null for update;
  if not found then return json_build_object('ok', false, 'why', 'nocode'); end if;
  if inv.expires_at is not null and inv.expires_at <= now() then
    return json_build_object('ok', false, 'why', 'expired');
  end if;
```

Everything below stays exactly as it is. Copy the whole function into your file with
that change — `create or replace function` means your version simply takes over.
</details>
