-- =====================================================================
-- Migration 34 (ชุด 21): คำตอบ PR #26
--   1) สลับมุมมองตำแหน่งได้เฉพาะ "บัญชีผู้บริหาร" (ข้อ 1)
--      - can_switch_role = true ได้เฉพาะ position_code = 'executive' (ฐานข้อมูลบังคับ)
--      - เปลี่ยนตำแหน่งออกจากผู้บริหาร → ปิดสิทธิ์สลับ + ล้างมุมมองที่ค้างอัตโนมัติ
--      - set_view_as_position() ต้องเป็นผู้บริหารจริง
--   5) Google Drive โฟลเดอร์เก็บถาวร (Gmail บริษัทเดียวกับไฟล์บัญชี):
--      "ERP Evoprime – เก็บถาวร" (ระบบสร้างเอง · ไม่แชร์ให้สำนักงานบัญชี — มีข้อมูลลับ)
--        └ audit-log/  ไฟล์เก็บถาวรประวัติการแก้ไข (.jsonl.gz) — Edge Function drive-sync (action archive) อัปโหลด
--      จำโฟลเดอร์ไว้ที่ system_settings · สถานะอัปโหลดต่อไฟล์ที่ audit_log_archives
-- ถอยกลับ: supabase/rollbacks/202612151000_executive_switch_drive_archive.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) สลับมุมมองเฉพาะผู้บริหาร
-- ---------------------------------------------------------------------
-- บัญชีที่ไม่ใช่ผู้บริหารแต่เคยเปิดสิทธิ์ไว้ (PR #26) → ปิด (ตัวอย่าง: ผู้จัดการโรงงานที่เปิดไว้ = ปิด + กลับตำแหน่งจริง)
update public.profiles
set can_switch_role = false
where can_switch_role and position_code is distinct from 'executive';

-- ตรวจก่อนบันทึก: ไม่ใช่ผู้บริหาร = ปิดสิทธิ์สลับเสมอ · ปิดสิทธิ์ = ล้างมุมมอง · มุมมองเปลี่ยนผ่าน set_view_as_position() เท่านั้น
create or replace function public.guard_view_as_position()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.position_code is distinct from 'executive' then
    new.can_switch_role := false;
  end if;
  if not new.can_switch_role then
    new.view_as_position := null;
  elsif new.view_as_position is distinct from old.view_as_position
        and coalesce(current_setting('erp.view_as_change', true), '') <> 'on' then
    raise exception 'เปลี่ยนมุมมองตำแหน่งผ่านเมนู "ดูในฐานะ…" เท่านั้น' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;

alter table public.profiles
  add constraint profiles_switch_role_executive_only
  check (not can_switch_role or position_code = 'executive');
comment on column public.profiles.can_switch_role is 'สลับมุมมองตำแหน่งได้ — เฉพาะบัญชีผู้บริหาร (คำตอบ PR #26 ข้อ 1)';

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
  if profile_row.id is null or profile_row.position_code is distinct from 'executive' then
    raise exception 'สลับมุมมองตำแหน่งได้เฉพาะบัญชีผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not profile_row.can_switch_role then
    raise exception 'บัญชีนี้ยังไม่ได้เปิดสิทธิ์สลับมุมมอง (ตั้งค่า → ผู้ใช้และตำแหน่ง)' using errcode = 'insufficient_privilege';
  end if;
  if wanted = profile_row.position_code then
    wanted := null;
  end if;
  if wanted is not null and not exists (select 1 from public.positions where code = wanted) then
    raise exception 'ไม่พบตำแหน่ง %', wanted using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.view_as_change', 'on', true);
  update public.profiles set view_as_position = wanted where id = profile_row.id;
  perform set_config('erp.view_as_change', 'off', true);
  return coalesce(wanted, profile_row.position_code);
end;
$$;

-- ---------------------------------------------------------------------
-- 5) โฟลเดอร์เก็บถาวรใน Google Drive
-- ---------------------------------------------------------------------
alter table public.system_settings add column drive_archive_folder_id text;
alter table public.system_settings add column drive_archive_folder_url text;
comment on column public.system_settings.drive_archive_folder_url is
  'โฟลเดอร์ "ERP Evoprime – เก็บถาวร" ใน Google Drive ที่ระบบสร้าง (ไม่แชร์ให้สำนักงานบัญชี)';

alter table public.audit_log_archives add column drive_file_id text;
alter table public.audit_log_archives add column drive_file_url text;
alter table public.audit_log_archives add column drive_synced_at timestamptz;
alter table public.audit_log_archives add column drive_error text;
comment on column public.audit_log_archives.drive_file_url is 'ไฟล์เดียวกันใน Google Drive › ERP Evoprime – เก็บถาวร › audit-log';
