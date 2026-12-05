-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 18: audit log ถาวร + อุปกรณ์ · ทุกตารางมี audit · รายงาน 5 แบบตามสิทธิ์ · สถานะ Google Drive
-- รันผ่าน: npm run test:db (ต่อจาก 99p — มี Batch ปิดแล้ว ใบส่งของส่งถึงแล้ว QC ไม่ผ่าน จากเทสต์ก่อนหน้า)
-- ผู้ใช้: ...01 ผู้บริหาร · ...07 ผลิต · ...08 แพ็ค · ...0a ผู้จัดการ · ...0c การเงิน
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


-- ---------------------------------------------------------------------
-- 1) audit log
-- ---------------------------------------------------------------------
select test.assert(not exists (
    select 1 from information_schema.tables as table_row
    where table_row.table_schema = 'public' and table_row.table_type = 'BASE TABLE'
      and table_row.table_name not in ('audit_log', 'audit_trigger_additions')
      and not exists (select 1 from pg_trigger as trigger_row join pg_class as class_row on class_row.oid = trigger_row.tgrelid
                      join pg_proc as proc_row on proc_row.oid = trigger_row.tgfoid
                      where class_row.relname = table_row.table_name and proc_row.proname = 'write_audit_log')),
  'ทุกตารางมี trigger audit');

set role authenticated;
select test.as_user('01');
-- จำลอง request จากมือถือ (PostgREST ใส่ header ใน request.headers)
select set_config('request.headers', '{"user-agent": "Mozilla/5.0 (Linux; Android 14) ทดสอบ", "x-forwarded-for": "203.0.113.7, 10.0.0.1"}', false);
update public.accounting_settings set expense_approval_limit = 6000;
select test.assert(
  (select device like '%Android 14%' and ip_address = '203.0.113.7' and changed_by_name is not null and action = 'update'
          and (old_data ->> 'expense_approval_limit')::numeric = 5000 and (new_data ->> 'expense_approval_limit')::numeric = 6000
   from public.v_audit_log where table_name = 'accounting_settings' order by changed_at desc limit 1),
  'audit: ค่าก่อน/หลัง · ผู้ทำ · อุปกรณ์ · IP');
update public.notification_rules set is_enabled = true where event_type = 'qc_failed';
select test.assert((select record_key = 'qc_failed' and record_id is null from public.audit_log
                    where table_name = 'notification_rules' order by changed_at desc limit 1),
  'ตารางที่คีย์ไม่ใช่ uuid เก็บคีย์ไว้ที่ record_key');
select test.assert((select count(*) from public.v_audit_log where search_text ilike '%6000%') >= 1
    and (select count(*) from public.v_audit_tables where table_name = 'accounting_settings') = 1, 'ค้นหาประวัติด้วยข้อความ/ตาราง');
select test.expect_error($$update public.audit_log set action = 'insert'$$, '42501', 'ผู้บริหารแก้ audit ไม่ได้');
select test.expect_error($$delete from public.audit_log$$, '42501', 'ผู้บริหารลบ audit ไม่ได้');
select test.as_user('0a');
select test.assert((select count(*) from public.v_audit_log) = 0, 'ผู้จัดการไม่เห็น audit');
reset role;
select test.expect_error($$delete from public.audit_log$$, '42501', 'แม้ผู้ดูแลฐานข้อมูลก็ลบ audit ไม่ได้');
select test.expect_error($$truncate public.audit_log$$, '42501', 'ล้าง audit ไม่ได้');
set role service_role;
select test.expect_error($$update public.audit_log set device = 'x'$$, '42501', 'service role แก้ audit ไม่ได้');
reset role;
select set_config('request.headers', '', false);

-- ---------------------------------------------------------------------
-- 2) รายงาน
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('01');
select test.assert((select count(*) from public.report_production_batches(current_date - 365, current_date)) >= 1
    and (select bool_and(yield_percent is not null and produced_units is not null and batch_number like 'B-%')
         from public.report_production_batches(current_date - 365, current_date)),
  'รายงานผลิต: Batch ที่ปิด + Yield');
select test.assert((select count(*) from public.report_production_batches('2000-01-01', '2000-12-31')) = 0, 'ช่วงที่ไม่มีข้อมูล = ว่าง');
select test.assert((select count(*) from public.report_deliveries(current_date - 365, current_date)) >= 1
    and (select bool_and(late_days >= 0 and customer_name is not null) from public.report_deliveries(current_date - 365, current_date)),
  'รายงานส่งตรงเวลา: ใบส่งของที่ส่งถึง + จำนวนวันช้า');
select test.assert((select count(*) from public.v_stock_movement_report where created_at >= now() - interval '365 days') >= 1
    and (select bool_and(item_code is not null) from public.v_stock_movement_report), 'สต็อกเคลื่อนไหว + รหัส');
select test.assert((select count(*) from public.report_material_usage(current_date - 365, current_date)) >= 1
    and (select bool_and(target_quantity > 0 and material_code like 'M-%') from public.report_material_usage(current_date - 365, current_date))
    and (select bool_or(material_name is not null) from public.report_material_usage(current_date - 365, current_date)),
  'ใช้สารจริง vs สูตร: เป้า/จริง (ผู้บริหารเห็นชื่อ)');
select test.assert((select count(*) from public.report_qc_failures(current_date - 365, current_date)) >= 1
    and (select bool_and(reference is not null) from public.report_qc_failures(current_date - 365, current_date)),
  'QC ไม่ผ่าน: อ้างอิง Lot/Batch');
select test.as_user('07');
select test.assert((select bool_and(material_name is null) from public.report_material_usage(current_date - 365, current_date))
    and (select bool_and(item_name is null) from public.v_stock_movement_report where lot_kind = 'material'),
  'ผลิตดูรายงานได้แต่ไม่เห็นชื่อสาร');
reset role;

-- ---------------------------------------------------------------------
-- 3) Google Drive: คอลัมน์สถานะใน view
-- ---------------------------------------------------------------------
update public.accounting_periods set drive_folder_url = 'https://drive.google.com/drive/folders/x', drive_synced_at = now()
where period_month = (select min(period_month) from public.accounting_periods);
set role authenticated;
select test.as_user('0c');
select test.assert((select count(*) from public.v_accounting_periods where drive_folder_url like 'https://drive.google.com/%') = 1,
  'การเงินเห็นลิงก์โฟลเดอร์ Google Drive ของเดือนที่ปิด');
reset role;

set role anon;
select test.expect_error($$select * from public.report_production_batches(current_date - 30, current_date)$$, '42501', 'anon ดูรายงานไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
