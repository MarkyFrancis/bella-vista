-- Track the exact payment and excess that staff confirm was returned.
alter table public.appointments add column if not exists excess_returned_amount numeric(10,2) not null default 0 check (excess_returned_amount >= 0);
alter table public.appointments add column if not exists excess_returned_payment numeric(10,2);
create or replace function public.mark_excess_returned(p_id uuid, p_payment numeric)
returns setof public.appointments language plpgsql security definer set search_path=public,pg_temp as $$
declare a public.appointments;
begin
 select * into a from public.appointments where id=p_id for update;
 if not found or a.status <> 'booked' or a.receipt_status <> 'reviewed' or a.payment_recorded <> p_payment or a.payment_recorded <= a.price then
  raise exception 'The payment changed or the excess is not eligible. Refresh the booking and try again.';
 end if;
 if a.excess_returned_payment = a.payment_recorded and a.excess_returned_amount = a.payment_recorded-a.price then return; end if;
 update public.appointments set excess_returned_amount=payment_recorded-price, excess_returned_payment=payment_recorded where id=p_id returning * into a;
 return next a;
end $$;
revoke all on function public.mark_excess_returned(uuid,numeric) from public,anon,authenticated;
grant execute on function public.mark_excess_returned(uuid,numeric) to service_role;
