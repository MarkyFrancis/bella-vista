-- Record dashboard changes in the same transaction as the change itself.
create table if not exists public.staff_activity (
 id bigint generated always as identity primary key,
 occurred_at timestamptz not null default now(),
 actor_id uuid not null, actor_email text,
 action text not null, target text not null,
 before_value jsonb, after_value jsonb
);
alter table public.staff_activity enable row level security;
revoke all on public.staff_activity from anon, authenticated;
grant select, insert on public.staff_activity to service_role;

create or replace function public.capture_staff_activity() returns trigger
language plpgsql security definer set search_path=public,auth,pg_temp as $$
declare actor uuid; actor_mail text; hdr jsonb; target_name text;
begin
 hdr:=coalesce(nullif(current_setting('request.headers',true),'')::jsonb,'{}'::jsonb);
 if nullif(hdr->>'x-staff-actor','') is null then return new; end if;
 actor:=(hdr->>'x-staff-actor')::uuid;
 select email into actor_mail from auth.users where id=actor;
 if actor_mail is null then raise exception 'Unknown activity actor'; end if;
 if tg_table_name='appointments' then
  target_name:=new.reference;
  if old.receipt_status is distinct from new.receipt_status then
   insert into staff_activity(actor_id,actor_email,action,target,before_value,after_value) values(actor,actor_mail,'Receipt status',target_name,to_jsonb(old.receipt_status),to_jsonb(new.receipt_status));
  end if;
  if old.payment_recorded is distinct from new.payment_recorded then
   insert into staff_activity(actor_id,actor_email,action,target,before_value,after_value) values(actor,actor_mail,'Payment recorded',target_name,to_jsonb(old.payment_recorded),to_jsonb(new.payment_recorded));
  end if;
  if old.status is distinct from new.status then
   insert into staff_activity(actor_id,actor_email,action,target,before_value,after_value) values(actor,actor_mail,'Appointment status',target_name,to_jsonb(old.status),to_jsonb(new.status));
  end if;
  if old.therapist_id is distinct from new.therapist_id then
   insert into staff_activity(actor_id,actor_email,action,target,before_value,after_value) values(actor,actor_mail,'Therapist assignment',target_name,to_jsonb(old.therapist_id),to_jsonb(new.therapist_id));
  end if;
 elsif tg_table_name='rooms' and (old.under_maintenance,old.maintenance_until) is distinct from (new.under_maintenance,new.maintenance_until) then
  insert into staff_activity(actor_id,actor_email,action,target,before_value,after_value) values(actor,actor_mail,'Room maintenance',new.id,jsonb_build_object('under_maintenance',old.under_maintenance,'until',old.maintenance_until),jsonb_build_object('under_maintenance',new.under_maintenance,'until',new.maintenance_until));
 elsif tg_table_name='staff_roles' and old.active is distinct from new.active then
  insert into staff_activity(actor_id,actor_email,action,target,before_value,after_value) values(actor,actor_mail,'Staff dashboard access',new.user_id::text,to_jsonb(old.active),to_jsonb(new.active));
 end if;
 return new;
end $$;
revoke all on function public.capture_staff_activity() from public, anon, authenticated;
drop trigger if exists capture_appointment_activity on public.appointments;
create trigger capture_appointment_activity after update on public.appointments for each row execute function public.capture_staff_activity();
drop trigger if exists capture_room_activity on public.rooms;
create trigger capture_room_activity after update on public.rooms for each row execute function public.capture_staff_activity();
drop trigger if exists capture_staff_access_activity on public.staff_roles;
create trigger capture_staff_access_activity after update on public.staff_roles for each row execute function public.capture_staff_activity();
