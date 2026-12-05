-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 14: บัญชีโรงงาน B — ค่าใช้จ่ายโรงงาน · บิลซื้อจาก PO อัตโนมัติ · จ่าย Supplier หลายงวด · อายุหนี้ · แถวส่งออก
-- รันผ่าน: npm run test:db (ต่อจาก 98 — ใบรับของ GR จากเทสต์ 50 ปิดไปแล้ว → มีบิลซื้ออัตโนมัติ)
-- ผู้ใช้: ...01 ผู้บริหาร · ...04 คลัง · ...08 แพ็ค · ...0a ผู้จัดการ · ...0c การเงิน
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
create function test.receipt() returns uuid language sql as $$
  select id from public.goods_receipts where status = 'closed' order by closed_at limit 1
$$;
create function test.supplier() returns uuid language sql as $$
  select purchase_order.supplier_id from public.goods_receipts as receipt
  join public.purchase_orders as purchase_order on purchase_order.id = receipt.purchase_order_id where receipt.id = test.receipt()
$$;
create function test.category(account text) returns uuid language sql as $$
  select id from public.expense_categories where account_code = account order by sort_order limit 1
$$;
create function test.expense(note_text text) returns uuid language sql as $$
  select id from public.expenses where internal_note = note_text
$$;
create function test.state(note_text text) returns text language sql as $$
  select status from public.expenses where internal_note = note_text
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---------------------------------------------------------------------
-- บิลซื้ออัตโนมัติจาก GR ที่ปิดแล้ว
-- ---------------------------------------------------------------------
create temporary table expected_bill as
  select sum(movement.quantity * price.unit_price) as amount, max(purchase_order.vat_percent) as vat_percent
  from public.lots as lot
  join public.stock_movements as movement on movement.lot_id = lot.id and movement.movement_type = 'receive'
  join public.purchase_order_item_prices as price on price.purchase_order_item_id = lot.purchase_order_item_id
  join public.goods_receipts as receipt on receipt.id = lot.goods_receipt_id
  join public.purchase_orders as purchase_order on purchase_order.id = receipt.purchase_order_id
  where lot.goods_receipt_id = test.receipt();
grant select on expected_bill to authenticated;
select test.assert(
  (select count(*) from public.expenses where goods_receipt_id = test.receipt()) = 1
    and (select subtotal from public.expenses where goods_receipt_id = test.receipt()) = (select round(amount, 2) from expected_bill)
    and (select status from public.expenses where goods_receipt_id = test.receipt()) = 'approved'
    and (select count(*) from public.expense_lines as line join public.expenses as expense on expense.id = line.expense_id
         where expense.goods_receipt_id = test.receipt()) = 1
    and (select category.account_code from public.expense_lines as line
         join public.expenses as expense on expense.id = line.expense_id and expense.goods_receipt_id = test.receipt()
         join public.expense_categories as category on category.id = line.category_id) = '51111.01',
  'ปิดใบรับของ → บิลซื้ออัตโนมัติ 1 บรรทัด (ยอด = รับจริง × ราคา PO · หมวดซื้อสินค้า 51111.01 · ค้างจ่าย)');

set role authenticated;
select test.as_user('0a');
select test.assert((select count(*) from public.expenses where source = 'purchase_order') = 0,
  'ผู้จัดการโรงงานไม่เห็นบิลซื้อจาก PO (ราคาวัตถุดิบ)');
select test.as_user('08');
select test.assert((select count(*) from public.expenses) = 0, 'ฝ่ายแพ็คไม่เห็นค่าใช้จ่าย');
select test.expect_error($$select public.record_expense(test.supplier(), current_date, '[]', array['x'])$$, '42501', 'แพ็คบันทึกค่าใช้จ่ายไม่ได้');

-- ---------------------------------------------------------------------
-- บันทึกค่าใช้จ่ายโรงงาน · เกินวงเงิน → อนุมัติ
-- ---------------------------------------------------------------------
select test.as_user('0a');
select test.expect_error(
  $$select public.record_expense(test.supplier(), current_date,
      jsonb_build_array(jsonb_build_object('category_id', test.category('53031.01'), 'description', 'ค่าไฟ', 'quantity', 1, 'unit_price', 48500)), null)$$,
  '23514', 'ต้องมีรูปใบเสร็จ');
select public.record_expense(test.supplier(), current_date,
  jsonb_build_array(jsonb_build_object('category_id', test.category('53031.01'), 'description', 'ค่าไฟฟ้าเดือน พ.ย.',
    'quantity', 1, 'unit', 'เดือน', 'unit_price', 48500, 'vat_type', '7%')),
  array['general/expense/2026-12/e1.jpg'], 30, null, 'ค่าไฟโรงงาน', null, 'เทสต์ค่าไฟ', null, null, 'มือถือผู้จัดการ');
select test.assert(
  test.state('เทสต์ค่าไฟ') = 'pending_approval'
    and (select total_amount || '|' || net_payable from public.expenses where id = test.expense('เทสต์ค่าไฟ')) = '51895.00|51895.00'
    and (select due_date - expense_date from public.expenses where id = test.expense('เทสต์ค่าไฟ')) = 30
    and (select document_number from public.expenses where id = test.expense('เทสต์ค่าไฟ')) like 'EXP-____-____'
    and (select count(*) from public.attachments where entity_type = 'expense' and entity_id = test.expense('เทสต์ค่าไฟ')) = 1,
  'ค่าไฟ 48,500 + VAT 7% = 51,895 เกินวงเงิน 5,000 → รออนุมัติ · ครบกำหนด +30 วัน · รูปใบเสร็จ');
select test.expect_error($$select public.decide_expense(test.expense('เทสต์ค่าไฟ'), true)$$, '42501', 'อนุมัติรายการตัวเองไม่ได้');
select test.as_user('0c');
select test.expect_error($$select public.decide_expense(test.expense('เทสต์ค่าไฟ'), true)$$, '42501', 'การเงินอนุมัติไม่ได้');
select test.expect_error($$select public.record_expense_payment(test.expense('เทสต์ค่าไฟ'), current_date, 100, 'transfer')$$, '23514',
  'รออนุมัติจ่ายไม่ได้');
select test.as_user('01');
select test.expect_error($$select public.decide_expense(test.expense('เทสต์ค่าไฟ'), false)$$, '23514', 'ไม่อนุมัติต้องมีเหตุผล');
select public.decide_expense(test.expense('เทสต์ค่าไฟ'), true, 'ตามบิลการไฟฟ้า', 'แท็บเล็ตผู้บริหาร');
select test.assert(test.state('เทสต์ค่าไฟ') = 'approved'
    and (select decided_by from public.expenses where id = test.expense('เทสต์ค่าไฟ')) = '00000000-0000-0000-0000-000000000001',
  'ผู้บริหารอนุมัติ (ชื่อ เวลา อุปกรณ์) → ค้างจ่าย');
-- ชุด 27: บันทึกจ่ายได้หลังอนุมัติจ่าย (51,895 เกินวงเงินหัวหน้าบัญชี 50,000 → ผู้บริหาร)
select public.approve_expense_payment(test.expense('เทสต์ค่าไฟ'), null, 'แท็บเล็ตผู้บริหาร');

-- จ่ายหลายงวด
select test.as_user('0c');
select public.record_expense_payment(test.expense('เทสต์ค่าไฟ'), current_date, 20000, 'transfer', 'งวด 1');
select test.assert(test.state('เทสต์ค่าไฟ') = 'partially_paid'
    and (select outstanding_amount from public.v_expenses where id = test.expense('เทสต์ค่าไฟ')) = 31895,
  'จ่ายงวด 1 → จ่ายบางส่วน คงค้าง 31,895');
select test.expect_error($$select public.record_expense_payment(test.expense('เทสต์ค่าไฟ'), current_date, 40000, 'transfer')$$, '23514',
  'จ่ายเกินยอดค้างไม่ได้');
select public.void_expense_payment(id, 'บันทึกผิดใบ') from public.expense_payments where note = 'งวด 1';
select test.assert(test.state('เทสต์ค่าไฟ') = 'approved', 'ยกเลิกงวด → กลับเป็นค้างจ่าย');
select public.record_expense_payment(test.expense('เทสต์ค่าไฟ'), current_date, 51895, 'cash');
select test.assert(test.state('เทสต์ค่าไฟ') = 'paid', 'จ่ายครบ → จ่ายแล้ว');

-- หัก ณ ที่จ่าย + จ่ายทันที
select public.record_expense(test.supplier(), current_date,
  jsonb_build_array(jsonb_build_object('category_id', test.category('52031'), 'description', 'ค่าขนส่งวัตถุดิบ',
    'quantity', 1, 'unit', 'ครั้ง', 'unit_price', 1000, 'vat_type', '7%',
    'withholding_form', 'ภงด 53', 'income_type', '5. การจ่ายเงินได้ที่ต้องหักภาษี ณ ที่จ่ายตามคำสั่งกรมสรรพากรฯ',
    'withholding_rate', 1)),
  array['general/expense/2026-12/e2.jpg'], 0, null, null, null, 'เทสต์ขนส่ง', current_date, 'transfer');
select test.assert(
  test.state('เทสต์ขนส่ง') = 'paid'
    and (select total_amount || '|' || withholding_amount || '|' || net_payable from public.expenses where id = test.expense('เทสต์ขนส่ง'))
        = '1070.00|10.00|1060.00',
  'ขนส่ง 1,000 + VAT 70 = 1,070 · หัก 1% = 10 → จ่ายจริง 1,060 · จ่ายทันที = จ่ายแล้ว');
select test.expect_error(
  $$select public.record_expense(test.supplier(), current_date, jsonb_build_array(jsonb_build_object('category_id', test.category('52031'),
      'description', 'x', 'unit_price', 100, 'withholding_form', 'ภงด 53')), array['p'])$$,
  '23514', 'หัก ณ ที่จ่ายต้องครบชุด');
select test.expect_error(
  $$select public.record_expense(test.supplier(), current_date, jsonb_build_array(jsonb_build_object('category_id', test.category('52031'),
      'description', 'x', 'unit_price', 100, 'withholding_form', 'ภงด 53', 'income_type', '6. อื่นๆ (กรุณาระบุ)', 'withholding_rate', 3)), array['p'])$$,
  '23514', 'ประเภทเงินได้ข้อ 6 ต้องมีคำอธิบาย');
select test.expect_error(
  $$select public.record_expense(test.supplier(), current_date, jsonb_build_array(jsonb_build_object('category_id', test.category('52031'),
      'description', 'x', 'unit_price', 100, 'unit', 'หน่วยยาวเกินสิบตัว')), array['p'])$$,
  '23514', 'หน่วยไม่เกิน 10 ตัวอักษร');
select test.expect_error(
  $$select public.record_expense(test.supplier(), current_date, jsonb_build_array(jsonb_build_object('category_id', test.category('52031'),
      'description', 'x', 'unit_price', 100, 'discount', 200)), array['p'])$$,
  '23514', 'ส่วนลดไม่เกินราคารวม');
select test.expect_error(
  $$select public.record_expense(test.supplier(), current_date, jsonb_build_array(jsonb_build_object('category_id', test.category('52031'),
      'description', 'x', 'unit_price', 100)), array['p'], 0, null, null, null, null, current_date, null)$$,
  '23514', 'จ่ายแล้วต้องมีทั้งวันที่และวิธีจ่าย');

-- เกินกำหนด → อายุหนี้
select public.record_expense(test.supplier(), current_date - 40,
  jsonb_build_array(jsonb_build_object('category_id', test.category('53060'), 'description', 'ซ่อมเครื่องผสม',
    'quantity', 1, 'unit_price', 3000, 'vat_type', '7%')),
  array['general/expense/2026-12/e3.jpg'], 30, null, null, null, 'เทสต์ซ่อม');
select test.assert(
  (select payable_state || '|' || days_until_due from public.v_expenses where id = test.expense('เทสต์ซ่อม')) = 'overdue|-10'
    and (select overdue_1_30 from public.v_ap_aging where supplier_id = test.supplier()) >= 3210
    and (select not_due_amount from public.v_ap_aging where supplier_id = test.supplier()) > 0,
  'บิลเลยกำหนด 10 วัน → เกินกำหนด · อายุหนี้ช่อง 1-30 วัน · บิลซื้อ PO ยังไม่ถึงกำหนด');

-- ---------------------------------------------------------------------
-- แถวส่งออก + บันทึกส่งออก + ยกเลิก
-- ---------------------------------------------------------------------
select test.assert(
  (select reference from public.v_expense_export_rows where expense_id = (select id from public.expenses where goods_receipt_id = test.receipt()))
      = (select document_number from public.goods_receipts where id = test.receipt())
    and (select account_label from public.v_expense_export_rows where internal_note like 'ERP %' and line_description = 'ค่าไฟฟ้าเดือน พ.ย.')
        = '53031.01 / ค่าไฟฟ้า'
    and (select supplier_label from public.v_expense_export_rows where line_description = 'ค่าไฟฟ้าเดือน พ.ย.')
        = (select contact_code || ' / ' || name from public.suppliers where id = test.supplier())
    and (select paid_on = current_date and payment_channel = 'เงินสด' from public.v_expense_export_rows where line_description = 'ค่าไฟฟ้าเดือน พ.ย.')
    and (select paid_on is null from public.v_expense_export_rows where line_description = 'ซ่อมเครื่องผสม'),
  'แถวส่งออก: เลขอ้างอิง = GR · ผังบัญชี "รหัส / ชื่อ" · ผู้จำหน่าย "SP-… / ชื่อ" · จ่ายแล้ว = วันที่ + ช่องทาง (ตั้งค่า) · ค้างจ่าย = ว่าง');
select public.record_expense_export(array[test.expense('เทสต์ซ่อม')], 'FlowAccount-Expenses-2026-11.xlsx', 1,
  date_trunc('month', current_date - 40)::date, (date_trunc('month', current_date - 40) + interval '1 month - 1 day')::date);
select test.assert((select flowaccount_export_id is not null from public.expenses where id = test.expense('เทสต์ซ่อม')), 'บันทึกว่าส่งออกแล้ว');
select test.expect_error($$select public.cancel_expense(test.expense('เทสต์ซ่อม'), 'ผิด')$$, '23514', 'ส่งออกแล้วยกเลิกไม่ได้');
select test.expect_error($$select public.cancel_expense(test.expense('เทสต์ค่าไฟ'), 'ผิด')$$, '23514', 'จ่ายแล้วยกเลิกไม่ได้');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.expenses$$, '42501', 'anon อ่านค่าใช้จ่ายไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
