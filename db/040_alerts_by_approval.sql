-- 040: alerts only by approval. No automatic free trial any more.
--  * a member taps "request access" on the site; the request shows in the admin queue
--  * staff approve (no end date, until revoked) or give a number of days from the members list
--  * still free without asking: team roles (staff / employee / vip) and agency clients staff activated
--  * crypto subscriptions keep working as before
--  * trials already running are left to end on their own date
-- Requires 024, 027, 030. Safe to run more than once.

alter table public.profiles add column if not exists alerts_approved boolean not null default false;
alter table public.profiles add column if not exists alerts_requested_at timestamptz;
alter table public.profiles alter column alerts_trial_until drop default;      -- new members: no trial

create or replace function public.protect_profile_fields() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and coalesce(current_setting('twsiat.sys', true), '') <> '1'
     and coalesce(public.my_role(), 'client') not in ('manager','admin') then
    if new.role is distinct from old.role
       or new.ib_verified is distinct from old.ib_verified
       or new.room is distinct from old.room
       or new.balance_usd is distinct from old.balance_usd
       or new.verified_at is distinct from old.verified_at
       or new.verified_by is distinct from old.verified_by
       or new.alerts_paid_until is distinct from old.alerts_paid_until
       or new.alerts_trial_until is distinct from old.alerts_trial_until
       or new.alerts_approved is distinct from old.alerts_approved
       or new.alerts_requested_at is distinct from old.alerts_requested_at
       or new.activation_rejected_at is distinct from old.activation_rejected_at
       or new.activation_note is distinct from old.activation_note then
      raise exception 'not allowed';
    end if;
  end if;
  return new;
end $$;

-- staff > team roles > agency client > approved > paid > days given by staff (or an old trial)
create or replace function public.alerts_access_of(p_uid uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select case
    when p.id is null then jsonb_build_object('ok', false, 'reason', 'none')
    when p.role in ('analyst','manager','admin') then jsonb_build_object('ok', true, 'reason', 'staff', 'role', p.role)
    when p.role = 'employee' then jsonb_build_object('ok', true, 'reason', 'employee', 'role', p.role)
    when p.role = 'vip' then jsonb_build_object('ok', true, 'reason', 'vip', 'role', p.role)
    when p.ib_verified then jsonb_build_object('ok', true, 'reason', 'ib', 'role', p.role)
    when p.alerts_approved then jsonb_build_object('ok', true, 'reason', 'approved', 'role', p.role)
    when p.alerts_paid_until > now() then jsonb_build_object('ok', true, 'reason', 'paid', 'role', p.role, 'until', p.alerts_paid_until)
    when p.alerts_trial_until > now() then jsonb_build_object('ok', true, 'reason', 'trial', 'role', p.role, 'until', p.alerts_trial_until)
    when p.alerts_requested_at is not null then jsonb_build_object('ok', false, 'reason', 'requested', 'role', p.role, 'at', p.alerts_requested_at)
    when p.alerts_paid_until is not null then jsonb_build_object('ok', false, 'reason', 'expired', 'role', p.role, 'until', p.alerts_paid_until)
    else jsonb_build_object('ok', false, 'reason', 'not_approved', 'role', p.role, 'until', p.alerts_trial_until)
  end
  from (select 1) one left join profiles p on p.id = p_uid
$$;
revoke all on function public.alerts_access_of(uuid) from public, anon, authenticated;

-- member asks for access (needs a WhatsApp number so the team can reach them)
create or replace function public.request_alerts() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if (select phone from profiles where id = auth.uid()) is null then raise exception 'phone required'; end if;
  perform set_config('twsiat.sys', '1', true);
  update profiles set alerts_requested_at = coalesce(alerts_requested_at, now()) where id = auth.uid();
end $$;
revoke all on function public.request_alerts() from public;
grant execute on function public.request_alerts() to authenticated;

-- staff: approve (true) / revoke (false). Approving or rejecting clears the request.
create or replace function public.admin_set_alerts(p_user uuid, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(my_role(), '') not in ('manager','admin') then raise exception 'not allowed'; end if;
  update profiles set alerts_approved = coalesce(p_on, false), alerts_requested_at = null,
         alerts_trial_until = case when p_on then alerts_trial_until else least(alerts_trial_until, now()) end
  where id = p_user;
end $$;
revoke all on function public.admin_set_alerts(uuid, boolean) from public;
grant execute on function public.admin_set_alerts(uuid, boolean) to authenticated;

-- staff: open requests for the admin queue
create or replace function public.admin_alert_requests()
returns table (id uuid, name text, email text, phone text, requested_at timestamptz, ib_account text)
language plpgsql stable security definer set search_path = public as $$
begin
  if coalesce(my_role(), '') not in ('manager','admin') then raise exception 'not allowed'; end if;
  return query
  select p.id, coalesce(nullif(p.display_name, ''), p.username), u.email::text, p.phone, p.alerts_requested_at, p.broker_account
  from profiles p join auth.users u on u.id = p.id
  where p.alerts_requested_at is not null and not p.alerts_approved
  order by p.alerts_requested_at;
end $$;
revoke all on function public.admin_alert_requests() from public;
grant execute on function public.admin_alert_requests() to authenticated;

-- members list: 'none' filter also covers members not approved for the alerts
drop function if exists public.admin_members(text, text, int, int);
create or replace function public.admin_members(p_search text default null, p_status text default null,
                                                p_limit int default 100, p_offset int default 0)
returns table (
  id uuid, name text, username text, email text, provider text, role text,
  signed_up timestamptz, last_login timestamptz, email_confirmed boolean,
  ib_verified boolean, broker text, broker_account text, balance_usd numeric, room smallint,
  activation_requested_at timestamptz, verified_at timestamptz, verified_by_name text,
  alerts_paid_until timestamptz, alerts_reason text,
  phone text, has_ib_account boolean, alerts_trial_until timestamptz, activation_rejected_at timestamptz, activation_note text,
  total bigint)
language plpgsql stable security definer set search_path = public as $$
declare q text := nullif(btrim(coalesce(p_search, '')), '');
begin
  if coalesce(my_role(), '') not in ('manager','admin') then raise exception 'not allowed'; end if;
  return query
  with m as (
    select p.id, p.display_name as name, p.username, u.email::text as email,
           coalesce(u.raw_app_meta_data->>'provider', 'email') as provider, p.role,
           u.created_at as signed_up, u.last_sign_in_at as last_login, (u.email_confirmed_at is not null) as email_confirmed,
           p.ib_verified, p.broker, p.broker_account, p.balance_usd, p.room,
           p.activation_requested_at, p.verified_at,
           (select coalesce(nullif(v.display_name, ''), v.username) from profiles v where v.id = p.verified_by) as verified_by_name,
           p.alerts_paid_until,
           alerts_access_of(p.id)->>'reason' as alerts_reason,
           p.phone, p.has_ib_account, p.alerts_trial_until, p.activation_rejected_at, p.activation_note
    from profiles p join auth.users u on u.id = p.id
    where (q is null or u.email ilike '%' || q || '%' or p.display_name ilike '%' || q || '%'
           or p.username ilike '%' || q || '%' or p.broker_account = q or p.phone like '%' || q || '%')
  ), f as (
    select * from m
    where p_status is null or p_status = ''
       or (p_status = 'ib' and m.ib_verified)
       or (p_status = 'pending' and not m.ib_verified and m.activation_requested_at is not null and m.activation_rejected_at is null)
       or (p_status = 'transfer' and not m.ib_verified and m.has_ib_account is false and m.activation_rejected_at is null)
       or (p_status = 'paid' and m.alerts_reason = 'paid')
       or (p_status = 'trial' and m.alerts_reason = 'trial')
       or (p_status = 'none' and not m.ib_verified and m.activation_requested_at is null and m.alerts_reason in ('none','expired','trial_over','not_approved','requested'))
       or (p_status = 'staff' and m.role in ('analyst','manager','admin'))
  )
  select f.*, count(*) over () as total from f
  order by f.signed_up desc
  limit least(greatest(p_limit, 1), 5000) offset greatest(p_offset, 0);
end $$;
revoke all on function public.admin_members(text, text, int, int) from public;
grant execute on function public.admin_members(text, text, int, int) to authenticated;
