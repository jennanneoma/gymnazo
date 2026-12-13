/* Gymnazo: invite codes stop working after 7 days.
   How to use: open your Supabase project → SQL Editor → New query → paste this whole file → Run.
   It's safe to run again later, and safe to run on a database that already has people in it.

   Why: before this, a code a coach sent in January still worked in December. Anyone who
   ever saw it — a forwarded email, an old screenshot — could join that coach's client list.

   What it does:
   - clients gets an "expires_at" column. A new invite fills it in with "7 days from now".
   - invite_info (the check on the welcome screen, before anyone has an account) says the
     code has expired instead of naming the coach.
   - join_with_code (accepting the invite) refuses it, and says why: 'expired', so the app
     can tell "that code ran out" apart from "we've never seen that code".

   Invites that already exist get 7 days from the moment you run this, so nothing that's
   genuinely in the post dies on the spot. */

/* ---------- 1. when does this code die? ---------- */
alter table public.clients
  add column if not exists expires_at timestamptz default (now() + interval '7 days');

comment on column public.clients.expires_at is
  'Invite codes only: after this moment the code is refused. Filled in automatically, 7 days ahead.';

-- anything already in the table has no expiry yet: give it the same 7 days
update public.clients set expires_at = now() + interval '7 days'
  where status = 'invited' and user_id is null and expires_at is null;

/* ---------- 2. the check before someone has an account ----------
   Returns the coach's name, or {"expired": true}, or nothing at all if there's no such code. */
create or replace function public.invite_info(p_code text) returns json
language sql stable security definer set search_path = public as $$
  select case
    when c.expires_at is not null and c.expires_at <= now() then json_build_object('expired', true)
    else json_build_object('coach', coalesce(nullif(co.data->>'business',''), co.data->>'name'))
  end
  from clients c join coaches co on co.id = c.coach_id
  where c.invite_code = upper(trim(p_code)) and c.status = 'invited' and c.user_id is null
$$;

/* ---------- 3. accepting the invite ----------
   Identical to the version in schema.sql apart from the expiry check near the top. */
create or replace function public.join_with_code(p_code text, p_my_id text default null) returns json
language plpgsql security definer set search_path = public as $$
declare inv clients; co coaches;
begin
  if auth.uid() is null then return json_build_object('ok', false, 'why', 'signin'); end if;
  select * into inv from clients
    where invite_code = upper(trim(p_code)) and status = 'invited' and user_id is null for update;
  if not found then return json_build_object('ok', false, 'why', 'nocode'); end if;
  if inv.expires_at is not null and inv.expires_at <= now() then
    return json_build_object('ok', false, 'why', 'expired');
  end if;
  select * into co from coaches where id = inv.coach_id;
  if co.user_id = auth.uid() then return json_build_object('ok', false, 'why', 'own'); end if;

  perform set_config('gymnazo.trusted', '1', true);   -- lets the guard rail allow this one change
  if p_my_id is null then
    update clients set user_id = auth.uid(), status = 'active', invite_code = null, version = version + 1,
      data = data || jsonb_build_object('status', 'active', 'inviteCode', null)
      where id = inv.id;
  else
    update clients set coach_id = inv.coach_id, version = version + 1,
      data = data || jsonb_build_object('coachId', inv.coach_id, 'solo', false)
      where id = p_my_id and user_id = auth.uid();
    if not found then perform set_config('gymnazo.trusted', '', true); return json_build_object('ok', false, 'why', 'notyou'); end if;
    delete from clients where id = inv.id;
  end if;
  perform set_config('gymnazo.trusted', '', true);
  return json_build_object('ok', true, 'invite', inv.data, 'invite_id', inv.id, 'coach_id', co.id, 'coach', co.data);
end $$;

-- the grants from schema.sql still stand, but repeating them costs nothing and keeps this file whole
revoke execute on function public.invite_info(text), public.join_with_code(text, text) from public;
grant execute on function public.invite_info(text) to anon, authenticated;
grant execute on function public.join_with_code(text, text) to authenticated;
