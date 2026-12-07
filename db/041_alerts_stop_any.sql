-- 041: staff can stop the alerts for anyone (agency clients and paid members too) without touching the rooms.
--  * "stop" blocks the alerts until staff approve again; team roles (staff / employee / vip) are changed by role instead
--  * a stopped member can still send a new request
-- Requires 040. Safe to run more than once.

alter table public.profiles add column if not exists alerts_blocked boolean not null default false;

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
       or new.alerts_blocked is distinct from old.alerts_blocked
       or new.activation_rejected_at is distinct from old.activation_rejected_at
       or new.activation_note is distinct from old.activation_note then
      raise exception 'not allowed';
    end if;
  end if;
  return new;
end $$;


create or replace function public.alerts_access_of(p_uid uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select case
    when p.id is null then jsonb_build_object('ok', false, 'reason', 'none')
    when p.role in ('analyst','manager','admin') then jsonb_build_object('ok', true, 'reason', 'staff', 'role', p.role)
    when p.role = 'employee' then jsonb_build_object('ok', true, 'reason', 'employee', 'role', p.role)
    when p.role = 'vip' then jsonb_build_object('ok', true, 'reason', 'vip', 'role', p.role)
    when p.alerts_blocked then jsonb_build_object('ok', false, 'reason', 'blocked', 'role', p.role)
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


create or replace function public.admin_set_alerts(p_user uuid, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(my_role(), '') not in ('manager','admin') then raise exception 'not allowed'; end if;
  update profiles set alerts_approved = coalesce(p_on, false), alerts_blocked = not coalesce(p_on, false),
         alerts_requested_at = null,
         alerts_trial_until = case when p_on then alerts_trial_until else least(alerts_trial_until, now()) end
  where id = p_user;
end $$;
revoke all on function public.admin_set_alerts(uuid, boolean) from public;
grant execute on function public.admin_set_alerts(uuid, boolean) to authenticated;
