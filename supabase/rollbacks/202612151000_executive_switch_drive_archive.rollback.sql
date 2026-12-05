-- ถอย migration 34: คำตอบ PR #26 (สลับมุมมองเฉพาะผู้บริหาร · โฟลเดอร์เก็บถาวร Google Drive)
-- คำเตือน: ลิงก์/สถานะ Google Drive ของไฟล์เก็บถาวรหาย (ไฟล์ใน Drive ยังอยู่) · บัญชีที่ถูกปิดสิทธิ์สลับไม่ถูกเปิดคืน
begin;
alter table public.audit_log_archives drop column if exists drive_error;
alter table public.audit_log_archives drop column if exists drive_synced_at;
alter table public.audit_log_archives drop column if exists drive_file_url;
alter table public.audit_log_archives drop column if exists drive_file_id;
alter table public.system_settings drop column if exists drive_archive_folder_url;
alter table public.system_settings drop column if exists drive_archive_folder_id;
alter table public.profiles drop constraint if exists profiles_switch_role_executive_only;
-- ฟังก์ชันแบบชุด 20
create or replace function public.guard_view_as_position()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not new.can_switch_role then
    new.view_as_position := null;
  elsif new.view_as_position is distinct from old.view_as_position
        and coalesce(current_setting('erp.view_as_change', true), '') <> 'on' then
    raise exception 'เปลี่ยนมุมมองตำแหน่งผ่านเมนู "ดูในฐานะ…" เท่านั้น' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;
create or replace function public.set_view_as_position(target_position text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile_row public.profiles%rowtype;
  wanted text := nullif(btrim(coalesce(target_position, '')), '');
begin
  select * into profile_row from public.profiles where id = auth.uid() and is_active;
  if profile_row.id is null or profile_row.position_code is null then
    raise exception 'บัญชีนี้ยังไม่มีตำแหน่ง' using errcode = 'insufficient_privilege';
  end if;
  if not profile_row.can_switch_role then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์สลับมุมมองตำแหน่ง (ให้ผู้บริหารเปิดในหน้าผู้ใช้)' using errcode = 'insufficient_privilege';
  end if;
  if wanted = profile_row.position_code then
    wanted := null;
  end if;
  if wanted is not null then
    if not exists (select 1 from public.positions where code = wanted) then
      raise exception 'ไม่พบตำแหน่ง %', wanted using errcode = 'invalid_parameter_value';
    end if;
    if wanted = 'executive' and profile_row.position_code <> 'executive' then
      raise exception 'สลับเป็นผู้บริหารได้เฉพาะบัญชีผู้บริหาร' using errcode = 'insufficient_privilege';
    end if;
  end if;
  perform set_config('erp.view_as_change', 'on', true);
  update public.profiles set view_as_position = wanted where id = profile_row.id;
  perform set_config('erp.view_as_change', 'off', true);
  return coalesce(wanted, profile_row.position_code);
end;
$$;
delete from supabase_migrations.schema_migrations where version = '202612151000';
commit;
