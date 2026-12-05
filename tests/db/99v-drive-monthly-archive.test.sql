-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 22: เก็บถาวรรายเดือนเข้า Google Drive (สำรองข้อมูล · รายงาน · สูตร/BOM · ไฟล์แนบ)
-- รันผ่าน: npm run test:db (ต่อจาก 99u)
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
create function test.expect_error(statement text, expected_state text, label text)
returns void language plpgsql as $$
begin
  execute statement;
  raise exception 'SHOULD_HAVE_FAILED';
exception when others then
  if sqlstate <> expected_state then
    raise exception 'เทสต์ไม่ผ่าน: % — ได้ % (%) แทน %', label, sqlstate, sqlerrm, expected_state;
  end if;
end;
$$;
grant execute on all functions in schema test to authenticated, anon, service_role;

-- ระบบ (service role): รายชื่อตาราง · อ่านทีละหน้า · ไฟล์แนบที่ยังไม่ขึ้น Drive
set role service_role;
select test.assert((select count(*) from public.drive_backup_tables()) > 50, 'สำรองทุกตาราง');
select test.assert(not exists (select 1 from public.drive_backup_tables() as name where name in ('audit_log', 'drive_archive_attachments')),
  'ไม่สำรอง audit_log (เก็บถาวรแยก) และสถานะสำเนาไฟล์แนบ');
select test.assert('material_secrets' in (select * from public.drive_backup_tables())
    and 'bom_item_formula_percentages' in (select * from public.drive_backup_tables()),
  'สำรองชื่อสารจริง/% สูตรด้วย (โฟลเดอร์ไม่แชร์)');
select test.assert(jsonb_array_length(public.drive_backup_rows('positions', 0, 5)) = 5
    and jsonb_array_length(public.drive_backup_rows('positions', 10, 5)) = 3,
  'อ่านทีละหน้า (13 ตำแหน่ง — ชุด 27 เพิ่มหัวหน้าบัญชี · ชุด 28 เพิ่มผู้พัฒนาระบบ)');
select test.expect_error($$select public.drive_backup_rows('audit_log', 0, 10)$$, '22023', 'อ่าน audit_log ผ่านช่องนี้ไม่ได้');
select test.expect_error($$select public.drive_backup_rows('x; drop table public.customers', 0, 10)$$, '22023', 'ชื่อตารางแปลก = ปฏิเสธ');
reset role;
insert into storage.buckets (id, name) values ('test-bucket', 'test-bucket') on conflict do nothing;
insert into storage.objects (bucket_id, name) values
  ('test-bucket', 'general/receipt/2026-11/a.jpg'),
  ('test-bucket', 'general/receipt/2026-11/b.jpg'),
  ('audit-archives', 'audit/2019-11.jsonl.gz');
set role service_role;
select test.assert((select count(*) from public.drive_attachment_candidates(100) where bucket_id = 'test-bucket') = 2,
  'ไฟล์แนบใหม่ 2 ไฟล์');
select test.assert(not exists (select 1 from public.drive_attachment_candidates(100) where bucket_id = 'audit-archives'),
  'ไม่ซ้ำกับ audit-log');
insert into public.drive_archive_attachments (bucket_id, object_name, drive_file_id, uploaded_at)
values ('test-bucket', 'general/receipt/2026-11/a.jpg', 'g1', now());
insert into public.drive_archive_attachments (bucket_id, object_name, attempts, error)
values ('test-bucket', 'general/receipt/2026-11/b.jpg', 5, 'quota');
select test.assert((select count(*) from public.drive_attachment_candidates(100) where bucket_id = 'test-bucket') = 0,
  'ขึ้นแล้ว/ล้มครบ 5 ครั้ง = ไม่ทำซ้ำ');
insert into public.drive_archive_files (period_month, kind, file_name, row_count, drive_file_id, uploaded_at)
values ('2026-11-01', 'backup', 'backup-2026-12-01.xlsx', 1234, 'g2', now());
select test.assert((select count(*) from public.drive_archive_files) = 1, 'บันทึกไฟล์รายเดือน');
reset role;

-- ผู้ใช้: ผู้บริหารอ่านได้ · ตำแหน่งอื่นไม่เห็น · ไม่มีใครเขียน/เรียกฟังก์ชันระบบ
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select test.assert((select count(*) from public.drive_archive_files) = 1
    and (select count(*) from public.v_drive_archive_attachment_summary) >= 1, 'ผู้บริหารเห็นสถานะ');
select test.expect_error($$insert into public.drive_archive_files (period_month, kind) values ('2026-10-01', 'reports')$$,
  '42501', 'ผู้บริหารเขียนสถานะเองไม่ได้');
select test.expect_error($$select public.drive_backup_rows('customers', 0, 10)$$, '42501', 'ผู้บริหารเรียกอ่านสำรองตรง ๆ ไม่ได้');
select test.expect_error($$select * from public.drive_attachment_candidates(10)$$, '42501', 'เรียกรายการไฟล์แนบไม่ได้');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000a', false);
select test.assert((select count(*) from public.drive_archive_files) = 0
    and (select count(*) from public.drive_archive_attachments) = 0, 'ผู้จัดการไม่เห็น');
reset role;
delete from public.drive_archive_attachments where bucket_id = 'test-bucket';
delete from storage.objects where bucket_id in ('test-bucket', 'audit-archives');

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
