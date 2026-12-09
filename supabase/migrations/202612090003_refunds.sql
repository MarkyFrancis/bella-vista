alter table public.appointments add column if not exists cancellation_late boolean;
alter table public.appointments add column if not exists cancelled_by text check (cancelled_by in ('customer','spa'));
alter table public.appointments add column if not exists refund_recorded numeric(10,2) not null default 0 check (refund_recorded >= 0);
alter table public.appointments add column if not exists refund_finalized boolean not null default false;
create or replace function public.record_cancellation_refund(p_id uuid,p_amount numeric,p_expected_payment numeric)
returns setof public.appointments language plpgsql security definer set search_path=public,pg_temp as $$
declare a public.appointments; already_returned numeric; expected_refund numeric; actor uuid; actor_mail text; hdr jsonb;
begin
 select * into a from public.appointments where id=p_id for update;
 if not found or a.status <> 'cancelled' or a.receipt_status <> 'reviewed' or a.payment_recorded <> p_expected_payment or p_amount is null or p_amount < 0 or p_amount <> round(p_amount,2) then
  raise exception 'The booking or payment changed or the receipt requires review.';
 end if;
 already_returned := case when a.excess_returned_payment=a.payment_recorded then a.excess_returned_amount else 0 end;
 if p_amount + already_returned > a.payment_recorded then raise exception 'Refund exceeds the recorded payment.'; end if;
 if a.cancelled_by='spa' then expected_refund:=greatest(0,a.payment_recorded-already_returned);
 elsif a.cancelled_by='customer' and a.terms_version='2026-12-09' and a.cancellation_late is not null then expected_refund:=greatest(0,a.payment_recorded-already_returned-case when a.cancellation_late then a.price/2.0 else 0 end);
 else expected_refund:=null; end if;
 if expected_refund is not null and p_amount<>expected_refund then raise exception 'Record the complete eligible refund.'; end if;
 hdr:=coalesce(nullif(current_setting('request.headers',true),'')::jsonb,'{}'::jsonb);
 actor:=nullif(hdr->>'x-staff-actor','')::uuid;
 select email into actor_mail from auth.users where id=actor;
 if actor_mail is null then raise exception 'Unknown activity actor'; end if;
 insert into public.staff_activity(actor_id,actor_email,action,target,before_value,after_value) values(actor,actor_mail,'Refund recorded',a.reference,to_jsonb(a.refund_recorded),to_jsonb(p_amount));
 update public.appointments set refund_recorded=p_amount,refund_finalized=true where id=p_id returning * into a;
 return next a;
end $$;
revoke all on function public.record_cancellation_refund(uuid,numeric,numeric) from public,anon,authenticated;
grant execute on function public.record_cancellation_refund(uuid,numeric,numeric) to service_role;

-- Prevent a later payment edit from making returns exceed the recorded payment.
alter table public.appointments drop constraint if exists returns_within_payment;
alter table public.appointments add constraint returns_within_payment check (refund_recorded + (case when excess_returned_payment=payment_recorded then excess_returned_amount else 0 end) <= payment_recorded);
create or replace function public.reopen_refund_review() returns trigger language plpgsql as $$
begin
 if old.status='cancelled' and (new.payment_recorded is distinct from old.payment_recorded or new.receipt_status is distinct from old.receipt_status or new.excess_returned_amount is distinct from old.excess_returned_amount) then new.refund_finalized=false; end if;
 return new;
end $$;
drop trigger if exists reopen_refund_review on public.appointments;
create trigger reopen_refund_review before update on public.appointments for each row execute function public.reopen_refund_review();
