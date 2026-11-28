-- Existing indefinite maintenance remains in effect until an administrator updates it.
alter table public.rooms add column if not exists maintenance_started_at timestamptz;
alter table public.rooms add column if not exists maintenance_until date;
create or replace function public.reserve_appointment(p_token_hash text,p_name text,p_email text,p_health boolean,p_details text,p_service text,p_guests integer,p_start timestamptz,p_receipt text,p_terms text,p_phone text,p_payment_option text)
returns public.appointments language plpgsql security definer set search_path=public,pg_temp as $$
declare d integer; cost integer; r record; a public.appointments; local_time timestamp;
begin
 if p_phone is null or p_phone !~ '^[0-9]{7,15}$' or p_payment_option is null or p_payment_option not in ('downpayment','full') or p_terms <> '2026-11-24' or p_name is null or length(trim(p_name)) not between 1 and 120 or p_email !~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' or p_health is null or (p_health and length(trim(coalesce(p_details,''))) not between 1 and 2000) or p_receipt is null then raise exception 'Invalid booking'; end if;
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
create or replace function public.move_appointment(p_token_hash text,p_start timestamptz) returns public.appointments language plpgsql security definer set search_path=public,pg_temp as $$
declare a public.appointments; r record; d integer; local_time timestamp;
begin
 select * into a from public.appointments where token_hash=p_token_hash and status='booked' for update;
 if not found or a.start_at<=now() then raise exception 'Appointment unavailable';end if;
 d:=case when a.service='family' then 90 else 60 end;local_time:=p_start at time zone 'Asia/Manila';
 if p_start<=now() or local_time::time < time '13:00' or (local_time+make_interval(mins=>d))::time > time '21:00' or local_time::date<>(local_time+make_interval(mins=>d))::date or local_time::time not in (select (time '13:00'+make_interval(mins=>n))::time from generate_series(0,480,d+30) n union select (time '21:00'-make_interval(mins=>d))::time) then raise exception 'Invalid session time';end if;
 for r in select id from public.rooms where service=a.service and (not under_maintenance or (maintenance_started_at is not null and p_start+make_interval(mins=>d+30)<=maintenance_started_at) or (maintenance_until is not null and p_start>=((maintenance_until+1)::timestamp at time zone 'Asia/Manila'))) order by id for update loop
  begin
   update public.appointments set room_id=r.id,start_at=p_start,end_at=p_start+make_interval(mins=>d),reserved_until=p_start+make_interval(mins=>d+30),therapist_id=null,late_review=late_review or (a.start_at-now()<interval '6 hours') where id=a.id returning * into a;
   return a;
  exception when exclusion_violation then null;end;
 end loop;
 raise exception 'No room available' using errcode='P0001';
end $$;


create or replace function public.set_room_maintenance(p_room text,p_maintenance boolean,p_until date) returns public.rooms language plpgsql security definer set search_path=public,pg_temp as $$
declare room public.rooms; ends_at timestamptz; starts_at timestamptz:=now();
begin
 select * into room from public.rooms where id=p_room for update;
 if not found or p_maintenance is null then raise exception 'Invalid room'; end if;
 if p_maintenance then
  if p_until is null or p_until < (now() at time zone 'Asia/Manila')::date then raise exception 'Invalid maintenance end date'; end if;
  ends_at:=(p_until+1)::timestamp at time zone 'Asia/Manila';
  if room.under_maintenance and (room.maintenance_until is null or room.maintenance_until >= (now() at time zone 'Asia/Manila')::date) then starts_at:=coalesce(room.maintenance_started_at,now()); end if;
  if exists(select 1 from public.appointments where room_id=p_room and status='booked' and start_at<ends_at and reserved_until>now()) then raise exception 'Room has bookings during maintenance'; end if;
  update public.rooms set under_maintenance=true,maintenance_started_at=starts_at,maintenance_until=p_until where id=p_room returning * into room;
 else
  update public.rooms set under_maintenance=false,maintenance_started_at=null,maintenance_until=null where id=p_room returning * into room;
 end if;
 return room;
end $$;
revoke all on function public.set_room_maintenance(text,boolean,date) from public,anon,authenticated;
grant execute on function public.set_room_maintenance(text,boolean,date) to service_role;
