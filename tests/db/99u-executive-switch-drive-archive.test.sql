-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 21: คำตอบ PR #26 — สลับมุมมองเฉพาะผู้บริหาร · สถานะ Google Drive ของไฟล์เก็บถาวร
-- รันผ่าน: npm run test:db (ต่อจาก 99t)
-- =====================================================================
create schema test;
grant usage on schema test to authenticated, anon, service_role;
create function test.assert(condition boolean, message text) returns void language plpgsql as $$
begin
  if condition is not true then
    raise exception 'เทสต์ไม่ผ่าน: %', message;
  end if;
end;
$$;
grant execute on all functions in schema test to authenticated, anon, service_role;

-- ค่าเดิมที่ไม่ใช่ผู้บริหารถูกบังคับปิด (constraint)
select test.assert(not exists (select 1 from public.profiles where can_switch_role and position_code <> 'executive'),
  'ไม่มีบัญชีที่ไม่ใช่ผู้บริหารเปิดสิทธิ์สลับ');
select test.assert((select count(*) from information_schema.columns
                    where table_name = 'audit_log_archives' and column_name in ('drive_file_id', 'drive_file_url', 'drive_synced_at', 'drive_error')) = 4,
  'ไฟล์เก็บถาวรมีสถานะ Google Drive');
select test.assert((select count(*) from information_schema.columns
                    where table_name = 'system_settings' and column_name in ('drive_archive_folder_id', 'drive_archive_folder_url')) = 2,
  'จำโฟลเดอร์เก็บถาวร');
-- ผู้จัดการเห็นตั้งค่าระบบ แต่ไม่เห็นไฟล์เก็บถาวร audit (ผู้บริหารเท่านั้น)
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
select test.assert((select count(*) from public.audit_log_archives) = 0, 'ผู้จัดการไม่เห็นไฟล์เก็บถาวร');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
