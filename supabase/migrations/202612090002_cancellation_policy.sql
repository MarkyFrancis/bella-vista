-- Preserve accepted terms per booking; allow old deployments during rollout.
create or replace function public.reserve_appointment(p_token_hash text,p_name text,p_email text,p_health boolean,p_details text,p_service text,p_guests integer,p_start timestamptz,p_receipt text,p_terms text,p_phone text,p_payment_option text)
returns public.appointments language plpgsql security definer set search_path=public,pg_temp as $$
declare d integer; cost integer; r record; a public.appointments; local_time timestamp;
begin
 if p_phone is null or p_phone !~ '^[0-9]{7,15}$' or p_payment_option is null or p_payment_option not in ('downpayment','full') or p_terms not in ('2026-11-24','2026-12-09') or p_name is null or length(trim(p_name)) not between 1 and 120 or p_email !~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or p_health is null or (p_health and length(trim(coalesce(p_details,''))) not between 1 and 2000) or p_receipt is null then raise exception 'Invalid booking'; end if;
 case p_service when 'single' then d:=60;cost:=800;if p_guests<>1 then raise exception 'Invalid guest count';end if;
 when 'couples' then d:=60;cost:=1800;if p_guests<>2 then raise exception 'Invalid guest count';end if;
 when 'family' then d:=90;cost:=4000+greatest(p_guests-4,0)*750;if p_guests not between 1 and 6 then raise exception 'Invalid guest count';end if;
 else raise exception 'Invalid service';end case;
 local_time:=p_start at time zone 'Asia/Manila';
 if p_start<=now() or local_time::time < time '13:00' or (local_time+make_interval(mins=>d))::time > time '21:00' or local_time::date<>(local_time+make_interval(mins=>d))::date or local_time::time not in (select (time '13:00'+make_interval(mins=>n))::time from generate_series(0,480,d+30) n union select (time '21:00'-make_interval(mins=>d))::time) then raise exception 'Invalid session time';end if;
 for r in select id from public.rooms where service=p_service and (not under_maintenance or (maintenance_started_at is not null and p_start+make_interval(mins=>d+30)<=maintenance_started_at) or (maintenance_until is not null and p_start>=((maintenance_until+1)::timestamp at time zone 'Asia/Manila'))) order by id for update loop
  begin
   insert into public.appointments(token_hash,customer_name,customer_email,health_yes,health_details,service,guests,price,room_id,start_at,end_at,reserved_until,receipt_path,terms_version,customer_phone,payment_option)
   values(p_token_hash,trim(p_name),lower(trim(p_email)),p_health,case when p_health then trim(p_details) else null end,p_service,p_guests,cost,r.id,p_start,p_start+make_interval(mins=>d),p_start+make_interval(mins=>d+30),p_receipt,p_terms,p_phone,p_payment_option) returning * into a;
   return a;
  exception when exclusion_violation then null;end;
 end loop;
 raise exception 'No room available' using errcode='P0001';
end $$;
