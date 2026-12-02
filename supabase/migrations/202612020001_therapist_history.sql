-- Preserve therapist assignment history so assigned therapists cannot be deleted.
create table if not exists public.therapist_assignment_history (
 therapist_id uuid primary key references public.therapists(id) on delete restrict
);
alter table public.therapist_assignment_history enable row level security;
revoke all on public.therapist_assignment_history from public, anon, authenticated;
grant select on public.therapist_assignment_history to service_role;

-- Include current assignments and earlier assignments captured by the activity log.
insert into public.therapist_assignment_history(therapist_id)
select distinct therapist_id from public.appointments where therapist_id is not null
on conflict do nothing;
insert into public.therapist_assignment_history(therapist_id)
select distinct t.id from public.therapists t
join public.staff_activity a on a.action='Therapist assignment'
 and (a.before_value=to_jsonb(t.id) or a.after_value=to_jsonb(t.id))
on conflict do nothing;

create or replace function public.remember_therapist_assignment() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if new.therapist_id is not null then
  insert into public.therapist_assignment_history(therapist_id) values(new.therapist_id) on conflict do nothing;
 end if;
 return new;
end $$;
revoke all on function public.remember_therapist_assignment() from public, anon, authenticated;
drop trigger if exists remember_therapist_assignment on public.appointments;
create trigger remember_therapist_assignment after insert or update of therapist_id on public.appointments
for each row execute function public.remember_therapist_assignment();
