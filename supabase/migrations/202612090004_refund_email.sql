alter table public.appointments add column if not exists refund_email_state text not null default 'not_sent' check (refund_email_state in ('not_sent','sending','sent','failed'));
alter table public.appointments add column if not exists refund_email_amount numeric(10,2);
alter table public.appointments add column if not exists refund_email_claim uuid;
create or replace function public.claim_refund_email(p_id uuid) returns setof public.appointments language plpgsql security definer set search_path=public,pg_temp as $$
declare a public.appointments;
begin
 select * into a from public.appointments where id=p_id for update;
 if not found or a.status <> 'cancelled' or not a.refund_finalized or a.refund_recorded <= 0 or a.refund_email_state='sending' or (a.refund_email_state='sent' and a.refund_email_amount=a.refund_recorded) then return; end if;
 update public.appointments set refund_email_state='sending',refund_email_amount=refund_recorded,refund_email_claim=gen_random_uuid() where id=p_id returning * into a;
 return next a;
end $$;
create or replace function public.finish_refund_email(p_id uuid,p_claim uuid,p_sent boolean) returns void language plpgsql security definer set search_path=public,pg_temp as $$
begin
 update public.appointments set refund_email_state=case when p_sent then 'sent' else 'failed' end,refund_email_claim=null where id=p_id and refund_email_claim=p_claim;
end $$;
revoke all on function public.claim_refund_email(uuid),public.finish_refund_email(uuid,uuid,boolean) from public,anon,authenticated;
grant execute on function public.claim_refund_email(uuid),public.finish_refund_email(uuid,uuid,boolean) to service_role;
