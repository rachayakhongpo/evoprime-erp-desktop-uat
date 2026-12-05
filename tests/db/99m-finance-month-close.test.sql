-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 15: บัญชีโรงงาน C — ผู้รับเงินทั่วไป · คืนของรอปรับบิล · แถวส่งออกรายการขาย · รายงาน · ปิดเดือน/ล็อก
-- รันผ่าน: npm run test:db (ต่อจาก 99 — มีใบวางบิลรับเงินแล้วจากเทสต์ 95 · คืน Lot M-0002 จากเทสต์ 50 · บิลซื้อจาก GR)
-- ผู้ใช้: ...01 ผู้บริหาร · ...08 แพ็ค · ...0a ผู้จัดการ · ...0c การเงิน
-- =====================================================================

create schema test;
grant usage on schema test to authenticated, anon;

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
-- เดือนที่แล้ว (ปิดได้) · วันที่ 15 ของเดือนที่แล้ว
create function test.last_month() returns date language sql as $$
  select (date_trunc('month', current_date) - interval '1 month')::date
$$;
create function test.last_month_day() returns date language sql as $$
  select test.last_month() + 14
$$;
create function test.folder() returns text language sql as $$
  select 'FlowAccount/' || to_char(test.last_month(), 'YYYY-MM') || '/'
$$;
create function test.payee() returns uuid language sql as $$
  select id from public.suppliers where name = 'การไฟฟ้าส่วนภูมิภาค (เทสต์)'
$$;
create function test.category(account text) returns uuid language sql as $$
  select id from public.expense_categories where account_code = account order by sort_order limit 1
$$;
create function test.expense(note_text text) returns uuid language sql as $$
  select id from public.expenses where internal_note = note_text
$$;
create function test.paid_bill() returns uuid language sql as $$
  select id from public.billing_notes where status = 'paid' order by created_at limit 1
$$;
create function test.files(path text) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('file_kind', 'expenses', 'file_name', 'FlowAccount-Expenses.xlsx',
    'storage_path', path || 'FlowAccount-Expenses.xlsx', 'row_count', 2))
$$;
grant execute on all functions in schema test to authenticated, anon;

set role authenticated;

-- ---------------------------------------------------------------------
-- 1) ผู้รับเงินทั่วไป: ผู้จัดการโรงงานเพิ่มได้เฉพาะประเภทนี้
-- ---------------------------------------------------------------------
select test.as_user('0a');
insert into public.suppliers (name, supplier_kind) values ('การไฟฟ้าส่วนภูมิภาค (เทสต์)', 'general_payee');
select test.assert((select contact_code like 'SP-%' from public.suppliers where id = test.payee()), 'ผู้รับเงินทั่วไปได้รหัส SP อัตโนมัติ');
select test.expect_error($$insert into public.suppliers (name) values ('Supplier วัตถุดิบใหม่')$$, '42501',
  'ผู้จัดการโรงงานเพิ่ม Supplier วัตถุดิบไม่ได้');
select test.expect_error($$update public.suppliers set supplier_kind = 'material' where id = test.payee()$$, '42501',
  'ผู้จัดการเปลี่ยนเป็น Supplier วัตถุดิบไม่ได้');
update public.suppliers set name = name || ' ' where supplier_kind = 'material';
reset role;
select test.assert(not exists (select 1 from public.suppliers where supplier_kind = 'material' and name like '% '),
  'ผู้จัดการแก้ Supplier วัตถุดิบไม่ได้');
set role authenticated;

-- ---------------------------------------------------------------------
-- 2) คืนของ Supplier รอปรับบิล (Lot M-0002 คืนในเทสต์ 50 · GR มีบิลซื้อจาก PO)
-- ---------------------------------------------------------------------
select test.as_user('0c');
select test.assert((select count(*) from public.v_supplier_return_adjustments where adjusted_at is null) >= 1
    and (select bool_and(unit_price is null and material_code like 'M-%') from public.v_supplier_return_adjustments),
  'การเงินเห็นคืนของรอปรับบิล (รหัสสาร ไม่เห็นราคาวัตถุดิบ)');
select test.as_user('01');
select test.assert((select bool_and(return_value > 0) from public.v_supplier_return_adjustments), 'ผู้บริหารเห็นมูลค่าคืน');
select test.as_user('0a');
select test.assert((select count(*) from public.v_supplier_return_adjustments) = 0, 'ผู้จัดการไม่เห็นรายการปรับบิล');
select test.expect_error($$select public.acknowledge_supplier_return((select stock_movement_id from public.v_supplier_return_adjustments limit 1), 'x')$$,
  '42501', 'ผู้จัดการบันทึกปรับบิลไม่ได้');
select test.as_user('0c');
create temporary table return_row as select stock_movement_id as id from public.v_supplier_return_adjustments limit 1;
grant select on return_row to authenticated;
select test.expect_error($$select public.acknowledge_supplier_return((select id from return_row), ' ')$$, '23514', 'ต้องมีหมายเหตุ');
select public.acknowledge_supplier_return((select id from return_row), 'หักบิลแล้ว รอใบลดหนี้ CN-01', 'มือถือการเงิน');
select test.assert((select adjusted_at is not null and adjusted_by_name is not null from public.v_supplier_return_adjustments
                    where stock_movement_id = (select id from return_row)), 'บันทึกปรับบิลแล้ว + ชื่อผู้ทำ');
select test.expect_error($$select public.acknowledge_supplier_return((select id from return_row), 'ซ้ำ')$$, '23514', 'บันทึกซ้ำไม่ได้');

-- ---------------------------------------------------------------------
-- 3) แถวส่งออกรายการขาย
-- ---------------------------------------------------------------------
select test.assert(
  (select count(*) from public.v_sales_export_rows where billing_note_id = test.paid_bill()) >= 1
    and (select bool_and(reference like 'BN-%' and sku_code is not null and sku_name is not null and unit_name is not null
                         and quantity > 0 and paid_on is not null and payment_channel = 'โอนเงิน' and customer_name is not null
                         and internal_note like 'ERP BN-%')
         from public.v_sales_export_rows where billing_note_id = test.paid_bill())
    and not exists (select 1 from public.v_sales_export_rows where status = 'cancelled'),
  'แถวขาย: BN · รหัส/ชื่อ/หน่วย · รับครบ = วันที่ + ช่องทาง · ไม่รวมใบยกเลิก');
select test.assert((select count(distinct (customer_name, tax_id, billing_address, branch_code, notes, internal_note, paid_on))
                    from public.v_sales_export_rows where billing_note_id = test.paid_bill()) = 1,
  'ข้อมูลลูกค้า/หมายเหตุเหมือนกันทุกแถวของใบเดียวกัน');
select public.record_sales_export(array[test.paid_bill()], 'FlowAccount-Sales-test.xlsx', 1, current_date, current_date);
select test.assert((select flowaccount_export_id is not null from public.billing_notes where id = test.paid_bill()), 'บันทึกว่าส่งออกขายแล้ว');
select test.assert((select count(*) from public.v_cash_movements where direction = 'in') >= 1
    and (select count(*) from public.v_cash_movements where direction = 'out') >= 1, 'รายงานรับ-จ่าย: มีเงินเข้าและเงินออก');
select test.assert((select count(*) from public.v_expense_category_totals) >= 1, 'ค่าใช้จ่ายตามหมวด');

-- ---------------------------------------------------------------------
-- 4) ยอดยกมา · ต้นทุน/กำไร
-- ---------------------------------------------------------------------
select test.assert(
  (select jsonb_typeof(report -> 'receivables') = 'array' and jsonb_typeof(report -> 'payables') = 'array'
          and report -> 'stock' = 'null'::jsonb and not (report ->> 'stock_visible')::boolean
   from (select public.opening_balance_report(current_date) as report) as result),
  'การเงิน: ยอดยกมาลูกหนี้/เจ้าหนี้ ไม่เห็นมูลค่าสต็อก');
select test.assert(
  (select jsonb_array_length(report -> 'payables') >= 1 from (select public.opening_balance_report(current_date) as report) as result),
  'เจ้าหนี้คงค้างมีบิลซื้อ/ค่าใช้จ่าย');
select test.assert(
  (select jsonb_array_length(report -> 'receivables') = 0 and jsonb_array_length(report -> 'payables') = 0
   from (select public.opening_balance_report('2000-01-01') as report) as result),
  'ยอดยกมาก่อนมีเอกสาร = ว่าง');
select test.expect_error($$select * from public.finance_sku_margins(current_date - 365, current_date)$$, '42501', 'การเงินไม่เห็นกำไร');
select test.as_user('01');
select test.assert(
  (select jsonb_array_length(report -> 'stock') >= 1 and (report -> 'stock' -> 0 ->> 'quantity')::numeric > 0
   from (select public.opening_balance_report(current_date) as report) as result),
  'ผู้บริหาร: เห็นสต็อกคงเหลือ + มูลค่า');
select test.assert((select count(*) from public.finance_sku_margins(current_date - 365, current_date)) >= 1,
  'ผู้บริหาร: ต้นทุนจริง vs ราคาขายต่อ SKU');
select test.as_user('08');
select test.expect_error($$select public.opening_balance_report(current_date)$$, '42501', 'แพ็คดูยอดยกมาไม่ได้');
select test.assert((select count(*) from public.v_sales_export_rows) = 0 and (select count(*) from public.v_cash_movements) = 0,
  'แพ็คไม่เห็นรายการขาย/เงินรับจ่าย');

-- ---------------------------------------------------------------------
-- 5) ปิดเดือน + ล็อก
-- ---------------------------------------------------------------------
-- ชุด 27: ปิดเดือน = หัวหน้าบัญชี/ผู้บริหาร → เพิ่มหัวหน้าบัญชี ...0d (พนักงานบัญชี ...0c บันทึก/เตรียมไฟล์)
reset role;
insert into auth.users (id, email, raw_user_meta_data)
values ('00000000-0000-0000-0000-00000000000d', 'chief-accountant@test.local', '{"full_name": "ทดสอบ หัวหน้าบัญชี"}')
on conflict do nothing;
update public.profiles set position_code = 'chief_accountant' where id = '00000000-0000-0000-0000-00000000000d';
set role authenticated;
select test.as_user('0c');
-- ค่าใช้จ่ายเดือนที่แล้ว: ค่าขนส่ง 1,000 (อนุมัติแล้ว ค้างจ่าย) · ค่าซ่อม 9,000 (เกินวงเงิน รออนุมัติ)
select public.record_expense(test.payee(), test.last_month_day(),
  jsonb_build_array(jsonb_build_object('category_id', test.category('52031'), 'description', 'ค่าขนส่งเดือนที่แล้ว', 'unit_price', 1000)),
  array['general/expense/2026-12/ma.jpg'], 30, null, null, null, 'เทสต์ปิดเดือน-ขนส่ง');
select public.record_expense(test.payee(), test.last_month_day(),
  jsonb_build_array(jsonb_build_object('category_id', test.category('53060'), 'description', 'ค่าซ่อม', 'unit_price', 9000)),
  array['general/expense/2026-12/mb.jpg'], 0, null, null, null, 'เทสต์ปิดเดือน-ซ่อม');
select test.as_user('0d');
select test.expect_error($$select public.close_accounting_period(current_date, test.files('FlowAccount/' || to_char(current_date, 'YYYY-MM') || '/'))$$,
  '23514', 'ปิดเดือนปัจจุบันไม่ได้');
select test.expect_error($$select public.close_accounting_period(test.last_month(), test.files(test.folder()))$$,
  '23514', 'มีค่าใช้จ่ายรออนุมัติ → ปิดไม่ได้');
select public.cancel_expense(test.expense('เทสต์ปิดเดือน-ซ่อม'), 'บันทึกซ้ำ');
select test.expect_error($$select public.close_accounting_period(test.last_month(), test.files('FlowAccount/1999-01/'))$$,
  '23514', 'ไฟล์ต้องอยู่ในโฟลเดอร์ของเดือน');
select test.as_user('08');
select test.expect_error($$select public.close_accounting_period(test.last_month(), test.files(test.folder()))$$, '42501', 'แพ็คปิดเดือนไม่ได้');
select test.as_user('0d');
select public.close_accounting_period(test.last_month(), test.files(test.folder()), array[test.expense('เทสต์ปิดเดือน-ขนส่ง')], '{}', 'มือถือการเงิน');
select test.assert(
  public.is_month_locked(test.last_month_day())
    and (select status = 'closed' and closed_by_name is not null and close_device = 'มือถือการเงิน'
         from public.v_accounting_periods where period_month = test.last_month())
    and (select count(*) from public.accounting_period_files) = 1
    and (select flowaccount_export_id is not null from public.expenses where id = test.expense('เทสต์ปิดเดือน-ขนส่ง')),
  'ปิดเดือน: ล็อก · ผู้ปิด/อุปกรณ์ · ไฟล์ · ค่าใช้จ่ายส่งออกแล้ว');
select test.expect_error($$select public.close_accounting_period(test.last_month(), test.files(test.folder()))$$, '23514', 'ปิดซ้ำไม่ได้');
select test.expect_error($$select public.record_expense(test.payee(), test.last_month_day(),
  jsonb_build_array(jsonb_build_object('category_id', test.category('52031'), 'description', 'ย้อนหลัง', 'unit_price', 100)),
  array['general/expense/2026-12/mc.jpg'])$$, '23514', 'บันทึกค่าใช้จ่ายย้อนเข้าเดือนที่ปิดไม่ได้');
select test.expect_error($$select public.record_expense_payment(test.expense('เทสต์ปิดเดือน-ขนส่ง'), test.last_month_day(), 100, 'cash')$$,
  '23514', 'จ่ายลงวันที่ในเดือนที่ปิดไม่ได้');
select public.record_expense_payment(test.expense('เทสต์ปิดเดือน-ขนส่ง'), current_date, 1070, 'transfer');
select test.assert((select status from public.expenses where id = test.expense('เทสต์ปิดเดือน-ขนส่ง')) = 'paid',
  'จ่ายบิลของเดือนที่ปิดในเดือนใหม่ได้ (สถานะเปลี่ยนได้)');
select test.as_user('0a');
select test.expect_error($$select public.cancel_expense(test.expense('เทสต์ปิดเดือน-ซ่อม'), 'x')$$, '23514', 'ยกเลิกแล้ว/เดือนปิด');
reset role;
select test.expect_error($$update public.expenses set notes = 'แก้ย้อนหลัง' where internal_note = 'เทสต์ปิดเดือน-ขนส่ง'$$, '23514',
  'แก้ยอด/รายละเอียดเอกสารในเดือนที่ปิดไม่ได้ (แม้ผู้ดูแลฐานข้อมูล)');
select test.expect_error($$delete from public.expense_lines where expense_id = test.expense('เทสต์ปิดเดือน-ขนส่ง')$$, '23514',
  'ลบบรรทัดในเดือนที่ปิดไม่ได้');
select test.expect_error($$update public.billing_notes set status = 'cancelled', cancel_reason = 'x' where id = test.paid_bill()$$, '23514',
  'ใบวางบิลที่ส่งออกแล้วยกเลิกไม่ได้');
set role authenticated;

-- ปลดล็อก: ผู้บริหารเท่านั้น + เหตุผล
select test.as_user('0c');
select test.expect_error($$select public.reopen_accounting_period(test.last_month(), 'แก้')$$, '42501', 'การเงินปลดล็อกไม่ได้');
select test.as_user('01');
select test.expect_error($$select public.reopen_accounting_period(test.last_month(), ' ')$$, '23514', 'ปลดล็อกต้องมีเหตุผล');
select public.reopen_accounting_period(test.last_month(), 'สำนักงานบัญชีขอแก้ค่าขนส่ง');
select test.assert(not public.is_month_locked(test.last_month_day())
    and (select reopened_by_name is not null and reopen_reason like 'สำนักงานบัญชี%' from public.v_accounting_periods
         where period_month = test.last_month()), 'ปลดล็อกแล้ว + ชื่อ/เหตุผล');
select test.as_user('0c');
select public.record_expense(test.payee(), test.last_month_day(),
  jsonb_build_array(jsonb_build_object('category_id', test.category('52031'), 'description', 'ตกหล่น', 'unit_price', 200)),
  array['general/expense/2026-12/md.jpg'], 0, null, null, null, 'เทสต์ปิดเดือน-ตกหล่น');
select test.as_user('0d');
select public.close_accounting_period(test.last_month(), test.files(test.folder()), array[test.expense('เทสต์ปิดเดือน-ตกหล่น')]);
select test.assert((select close_count from public.accounting_periods where period_month = test.last_month()) = 2
    and (select max(close_round) from public.accounting_period_files) = 2, 'ปิดใหม่ = รอบที่ 2 (ไฟล์รอบใหม่)');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.accounting_periods$$, '42501', 'anon อ่านงวดบัญชีไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
