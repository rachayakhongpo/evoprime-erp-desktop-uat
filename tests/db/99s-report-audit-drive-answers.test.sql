-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 19: คำตอบ PR #24 — ส่งตรงเวลาตามวันออกรถ · เกณฑ์ใช้สาร · อายุเก็บ audit + ไฟล์เก็บถาวร · โฟลเดอร์ Drive
-- รันผ่าน: npm run test:db (ต่อจาก 99r)
-- ผู้ใช้: ...01 ผู้บริหาร · ...0a ผู้จัดการ · ...0c การเงิน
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

create function test.as_user(suffix text) returns void language sql as $$
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || suffix, false)
$$;
grant execute on all functions in schema test to authenticated, anon, service_role;


set role authenticated;
select test.as_user('01');
-- 3) ส่งตรงเวลาตามวันออกรถ
select test.assert((select count(*) from public.report_deliveries(current_date - 365, current_date)) >= 1
    and (select bool_and(dispatched_date is not null and late_days = greatest(dispatched_date - promised_date, 0))
         from public.report_deliveries(current_date - 365, current_date)),
  'ส่งตรงเวลา: วัดจากวันออกรถ');
-- 4) เกณฑ์ใช้สาร
select test.assert((select usage_variance_alert_percent from public.inventory_settings) = 2, 'เกณฑ์ใช้สารเริ่มต้น 2%');
update public.inventory_settings set usage_variance_alert_percent = 3.5;
select test.expect_error($$update public.inventory_settings set usage_variance_alert_percent = 0$$, '23514', 'เกณฑ์ต้องมากกว่า 0');
-- 5) อายุเก็บ audit
select test.assert((select audit_retention_years from public.system_settings) = 5, 'เก็บ audit 5 ปี (ค่าเริ่มต้น)');
select test.expect_error($$update public.system_settings set audit_retention_years = 2$$, '23514', 'อายุเก็บอย่างน้อย 3 ปี');
select test.as_user('0a');
update public.system_settings set audit_retention_years = 10;
select test.as_user('01');
select test.assert((select audit_retention_years from public.system_settings) = 5, 'ผู้จัดการแก้อายุเก็บไม่ได้');
select test.expect_error($$select public.purge_audit_month('2019-01-01')$$, '42501', 'ผู้บริหารเรียกลบเองไม่ได้ (เฉพาะระบบ)');
select test.expect_error($$select * from public.audit_archive_candidates()$$, '42501', 'ผู้บริหารเรียกรายการเดือนเก่าเองไม่ได้');
-- 1) โฟลเดอร์ Drive ที่ระบบสร้าง: การเงินเห็นลิงก์
reset role;
update public.accounting_settings set drive_root_folder_url = 'https://drive.google.com/drive/folders/root';
set role authenticated;
select test.as_user('0c');
select test.assert((select drive_root_folder_url from public.accounting_settings) like 'https://drive.google.com/%', 'การเงินเห็นลิงก์โฟลเดอร์หลัก');
reset role;

-- ประวัติเก่า 7 ปี (จำลอง) → เก็บถาวร → ลบ
insert into public.audit_log (table_name, action, new_data, changed_at)
select 'test_old', 'insert', jsonb_build_object('n', n), (date_trunc('month', now()) - interval '7 years' + interval '3 days')
from generate_series(1, 3) as n;
create temporary table old_month as
  select (date_trunc('month', now() at time zone 'Asia/Bangkok') - interval '7 years')::date as month;
grant select on old_month to service_role;
set role service_role;
select test.assert((select row_count from public.audit_archive_candidates() where archive_month = (select month from old_month)) = 3,
  'เดือนเก่ากว่า 5 ปีอยู่ในรายการเก็บถาวร');
select test.assert(not exists (select 1 from public.audit_archive_candidates() where archive_month >= (current_date - interval '4 years')),
  'เดือนที่ยังไม่เกิน 5 ปีไม่อยู่ในรายการ');
select test.expect_error($$select public.purge_audit_month((select month from old_month))$$, '23514', 'ยังไม่มีไฟล์เก็บถาวร = ลบไม่ได้');
insert into public.audit_log_archives (archive_month, storage_path, row_count, sha256)
values ((select month from old_month), 'audit/old.jsonl.gz', 2, 'x');
select test.expect_error($$select public.purge_audit_month((select month from old_month))$$, '23514', 'จำนวนแถวไม่ตรง = ลบไม่ได้');
update public.audit_log_archives set row_count = 3 where archive_month = (select month from old_month);
select test.assert(public.purge_audit_month((select month from old_month)) = 3, 'ลบเดือนที่เก็บถาวรแล้ว 3 แถว');
select test.expect_error($$update public.audit_log set device = 'x'$$, '42501', 'หลังลบ: แก้ audit ยังไม่ได้');
reset role;
select test.assert(not exists (select 1 from public.audit_log where table_name = 'test_old')
    and (select purged_at is not null from public.audit_log_archives where archive_month = (select month from old_month)),
  'แถวเก่าหาย + บันทึกเวลาลบ');
select test.expect_error($$delete from public.audit_log where table_name = 'accounting_settings'$$, '42501', 'ลบนอก purge ยังไม่ได้');
select set_config('erp.audit_purge', 'on', false);
select test.expect_error($$update public.audit_log set device = 'x'$$, '42501', 'สวิตช์ purge ไม่ปลดล็อกการแก้ไข');
select set_config('erp.audit_purge', '', false);

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
