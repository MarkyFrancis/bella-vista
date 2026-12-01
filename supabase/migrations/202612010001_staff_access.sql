-- Existing accounts remain active. Staff roles and appointment records are retained.
alter table public.staff_roles add column if not exists active boolean not null default true;

create or replace function public.list_staff_accounts()
returns table(user_id uuid, email text, role text, active boolean, email_confirmed boolean)
language sql security definer set search_path=public,auth,pg_temp as $$
 select r.user_id, u.email::text, r.role, r.active, (u.email_confirmed_at is not null)
 from public.staff_roles r join auth.users u on u.id=r.user_id
 order by lower(u.email), r.user_id;
$$;
revoke all on function public.list_staff_accounts() from public, anon, authenticated;
grant execute on function public.list_staff_accounts() to service_role;
