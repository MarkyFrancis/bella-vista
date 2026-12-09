-- Therapist portraits are private and accessed only through the authenticated staff API.
alter table public.therapists add column if not exists photo_path text;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('therapist-photos','therapist-photos',false,1000000,array['image/jpeg','image/png'])
on conflict(id) do update set public=false,file_size_limit=1000000,allowed_mime_types=excluded.allowed_mime_types;
