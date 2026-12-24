-- จำลองส่วนที่ Supabase มีให้อยู่แล้ว เพื่อเทสต์ migration บน PostgreSQL ธรรมดา (ใช้เฉพาะเทสต์ ห้ามรันบน Supabase จริง)
-- role anon/authenticated · schema auth + auth.users + auth.uid() · สิทธิ์เริ่มต้นแบบ Supabase
-- role ใช้ร่วมทั้งเซิร์ฟเวอร์ (ทุกฐานข้อมูลทดสอบ) จึงสร้างเฉพาะครั้งแรก
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin noinherit;
    create role authenticated nologin noinherit;
    create role service_role nologin noinherit bypassrls;
  end if;
end;
$$;

create schema auth;
create table auth.users (
  id uuid primary key default gen_random_uuid(),
  email text,
  raw_user_meta_data jsonb default '{}'::jsonb,
  raw_app_meta_data jsonb default '{}'::jsonb,
  email_confirmed_at timestamptz,
  last_sign_in_at timestamptz,
  encrypted_password text
);

-- เหมือน Supabase: อ่าน user id จาก JWT claim ของ request
create function auth.uid() returns uuid language sql stable as $$
  select nullif(
    coalesce(
      current_setting('request.jwt.claim.sub', true),
      current_setting('request.jwt.claims', true)::jsonb ->> 'sub'
    ),
    ''
  )::uuid
$$;

grant usage on schema auth to anon, authenticated, service_role;
grant execute on function auth.uid() to anon, authenticated, service_role;
grant usage on schema public to anon, authenticated, service_role;

-- Supabase ให้สิทธิ์ตารางใหม่ใน public แก่ anon/authenticated โดยอัตโนมัติ (RLS เป็นตัวกันจริง)
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;

create schema supabase_migrations;
create table supabase_migrations.schema_migrations (version text primary key, statements text[], name text);

-- Storage แบบย่อ (bucket + object + storage.foldername) เพื่อเทสต์สิทธิ์ไฟล์รูปแนบ
create schema storage;
create table storage.buckets (
  id text primary key, name text not null, public boolean default false,
  file_size_limit bigint, allowed_mime_types text[]
);
create table storage.objects (
  id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets (id), name text not null
);
alter table storage.objects enable row level security;
create function storage.foldername(name text) returns text[] language sql immutable as $$
  select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1]
$$;
grant usage on schema storage to anon, authenticated;
grant select, insert on storage.objects to authenticated;
grant execute on function storage.foldername(text) to anon, authenticated;
