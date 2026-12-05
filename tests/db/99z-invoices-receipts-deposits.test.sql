-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 26: มัดจำ/งวดชำระ + ใบแจ้งหนี้ IV / ใบเสร็จ RC + ใบวางบิลรวมใบแจ้งหนี้ + คำตอบ PR #32
-- รันผ่าน: npm run test:db (ต่อจาก 99y) · ข้อมูลตัวอย่างเท่านั้น
-- ผู้ใช้: ...01 ผู้บริหาร · ...06 วางแผน · ...08 แพ็ค · ...0c การเงิน
-- ตัวอย่างหลัก: PO 20,000 ซอง × 5.00 = 100,000 · มัดจำ 30% + ก่อนส่ง 20% · เครดิต 30 วัน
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
  select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000' || suffix, false);
$$;
create temporary table test_result (label text, result jsonb);
grant all on test_result to authenticated;
create function test.id(result_label text) returns uuid language sql stable as $$
  select (result ->> 'id')::uuid from test_result where label = result_label
$$;
create function test.customer() returns uuid language sql stable as $$
  select id from public.customers where name = 'ลูกค้ามัดจำ ตัวอย่าง'
$$;
create function test.po() returns uuid language sql stable as $$
  select id from public.customer_purchase_orders where customer_reference = 'PO-DEP-001'
$$;
create function test.delivery(reference text) returns uuid language sql stable as $$
  select id from public.delivery_notes where notes = reference
$$;
grant execute on all functions in schema test to authenticated, anon, service_role;

-- ---------------------------------------------------------------------
-- ข้อมูลตัวอย่าง: ลูกค้า (มัดจำ 30% · ก่อนส่ง 20% · เครดิต 30) · SKU · PO 2 รายการ · ใบส่งของ 2 ใบ (ปล่อยแล้ว)
-- ---------------------------------------------------------------------
insert into public.customers (name, contact_code) values ('ลูกค้ามัดจำ ตัวอย่าง', 'C-DEP');
insert into public.customer_finance_terms (customer_id, credit_days, deposit_percent, pre_delivery_percent)
values (test.customer(), 30, 30, 20);
insert into public.skus (code, name, customer_id) values ('IV-SKU', 'ผงชงตัวอย่าง IV', test.customer());
insert into public.sku_packaging_levels (sku_id, level, unit_name, units_per_level_below)
select id, 1, 'ซอง', 1 from public.skus where code = 'IV-SKU';
insert into public.customer_purchase_orders (customer_id, customer_reference, created_by)
values (test.customer(), 'PO-DEP-001', '00000000-0000-0000-0000-000000000006');
insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units, sort_order)
select test.po(), id, 10000, 1, 10000, rank from public.skus, (values (10), (20)) as rank_row(rank) where code = 'IV-SKU';
insert into public.customer_po_item_prices (customer_po_item_id, unit_price)
select id, 5.00 from public.customer_po_items where customer_po_id = test.po();
insert into public.lots (lot_number, lot_kind, sku_id) select 'FG-IV-001', 'fg', id from public.skus where code = 'IV-SKU';
insert into public.delivery_notes (customer_id, customer_po_id, status, notes)
values (test.customer(), test.po(), 'released', 'DN-IV-1'), (test.customer(), test.po(), 'released', 'DN-IV-2');
insert into public.delivery_note_items (delivery_note_id, lot_id, sku_id, customer_po_item_id, base_units)
select test.delivery('DN-IV-' || item.sort_order / 10), (select id from public.lots where lot_number = 'FG-IV-001'),
       item.sku_id, item.id, 10000
from public.customer_po_items as item where item.customer_po_id = test.po();

-- ---------------------------------------------------------------------
-- ก-1) คำตอบ PR #32 ข้อ 1: วางแผนกรอกจำนวน/กำหนดส่งอย่างเดียว ไม่เห็นราคา
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('06');
insert into test_result select 'planner_qt', to_jsonb(public.save_quotation(null, test.customer(), current_date + 30,
  jsonb_build_array(jsonb_build_object('sku_id', (select id from public.skus where code = 'IV-SKU'), 'quantity', 1000,
                                       'packaging_level', 1, 'unit_price', 9.99))));
select test.assert((select count(*) from public.quotation_items where quotation_id = test.id('planner_qt')) = 0,
  'วางแผนอ่านตารางรายการ (มีราคา) ไม่ได้');
select test.assert((select count(*) = 1 and bool_and(unit_price is null and agreed_unit_price is null and line_amount is null
                           and price_missing and quantity = 1000 and sku_code = 'IV-SKU')
                    from public.quotation_item_lines(test.id('planner_qt'))), 'วางแผนเห็นรายการ/จำนวน ไม่เห็นราคา');
select test.assert((select subtotal is null and total_amount is null and item_count = 1 and missing_price_count = 1
                    from public.v_quotations where id = test.id('planner_qt')), 'หัวใบ: ไม่มียอดเงิน · รู้ว่ารอใส่ราคา');
select test.expect_error('select public.quotation_sku_prices()', '42501', 'วางแผนไม่เห็นราคาตกลง');
select test.as_user('0d');  -- ชุด 27: ใส่ราคา/ส่ง = หัวหน้าบัญชี (พนักงานบัญชีดูอย่างเดียว)
select test.expect_error(format($$select public.send_quotation(%L)$$, test.id('planner_qt')), '23514',
  'ยังไม่มีราคา → ส่งไม่ได้');
select public.save_quotation(test.id('planner_qt'), test.customer(), current_date + 30,
  jsonb_build_array(jsonb_build_object('sku_id', (select id from public.skus where code = 'IV-SKU'), 'quantity', 1000,
                                       'packaging_level', 1, 'unit_price', 5.5)), null, 7, 'มัดจำ 30%');
select test.assert((select unit_price = 5.5 and line_amount = 5500 from public.quotation_item_lines(test.id('planner_qt'))),
  'การเงินใส่ราคา → เห็นราคา/ยอด');
-- วางแผนแก้จำนวนต่อ → ราคาเดิมคงอยู่ · VAT/เงื่อนไขชำระไม่เปลี่ยน
select test.as_user('06');
select public.save_quotation(test.id('planner_qt'), test.customer(), current_date + 30,
  jsonb_build_array(jsonb_build_object('sku_id', (select id from public.skus where code = 'IV-SKU'), 'quantity', 2000,
                                       'packaging_level', 1, 'unit_price', 0.01)), null, 0, 'วางแผนแก้');
reset role;
select test.assert((select unit_price = 5.5 and quantity = 2000 from public.quotation_items where quotation_id = test.id('planner_qt'))
    and (select vat_percent = 7 and payment_terms = 'มัดจำ 30%' from public.quotations where id = test.id('planner_qt')),
  'วางแผนแก้จำนวน: ราคา/VAT/เงื่อนไขเดิมคงไว้');

-- ---------------------------------------------------------------------
-- ก-3) คำตอบ PR #32 ข้อ 3: ผู้บริหารเปิดงาน R&D ที่ปิดแล้วกลับ (เหตุผล + ประวัติ)
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('01');
insert into test_result select 'rd', to_jsonb(public.save_rd_project(null, null, 'งานทดสอบเปิดกลับ'));
select public.set_rd_project_status(test.id('rd'), 'closed', 'ลูกค้ายกเลิก');
select test.expect_error(format($$select public.set_rd_project_status(%L, 'trial')$$, test.id('rd')), '23514',
  'ปิดแล้ว เปลี่ยนสถานะปกติไม่ได้');
select test.expect_error(format($$select public.reopen_rd_project(%L, ' ')$$, test.id('rd')), '23514', 'เปิดกลับต้องมีเหตุผล');
select test.as_user('0c');
select test.expect_error(format($$select public.reopen_rd_project(%L, 'x')$$, test.id('rd')), '42501', 'การเงินเปิดกลับไม่ได้');
select test.as_user('01');
select test.assert((select status = 'in_progress' and closed_reason is null
                    from public.reopen_rd_project(test.id('rd'), 'ลูกค้ากลับมาสั่ง', 'มือถือผู้บริหาร')), 'เปิดกลับ → กำลังทำ');
select test.assert((select count(*) = 1 and min(previous_closed_reason) = 'ลูกค้ายกเลิก' and min(reason) = 'ลูกค้ากลับมาสั่ง'
                           and min(device) = 'มือถือผู้บริหาร' and min(created_by::text) = '00000000-0000-0000-0000-000000000001'
                    from public.rd_project_reopenings where project_id = test.id('rd')), 'เก็บประวัติเปิดกลับ');
select test.expect_error(format($$select public.reopen_rd_project(%L, 'x')$$, test.id('rd')), '23514',
  'งานที่ยังไม่ปิดเปิดกลับไม่ได้');
reset role;
select test.assert(exists (select 1 from public.audit_log where table_name = 'rd_project_reopenings'), 'audit เปิดกลับ');

-- ---------------------------------------------------------------------
-- ข) เงื่อนไขชำระต่อ PO: ค่าเริ่มต้นจากลูกค้า · เห็น/แก้เฉพาะผู้บริหาร/การเงิน
-- ---------------------------------------------------------------------
select test.assert((select deposit_percent = 30 and pre_delivery_percent = 20 and credit_days = 30
                    from public.customer_po_payment_terms where customer_po_id = test.po()), 'PO ใหม่ดึงเงื่อนไขจากลูกค้า');
select test.assert(not exists (select 1 from public.customer_purchase_orders as po
                               where not exists (select 1 from public.customer_po_payment_terms as terms
                                                 where terms.customer_po_id = po.id)), 'ทุก PO มีเงื่อนไขชำระ');
set role authenticated;
select test.as_user('06');
select test.assert((select count(*) from public.customer_po_payment_terms) = 0, 'วางแผนไม่เห็นเงื่อนไขชำระ');
select test.expect_error(format($$select public.set_customer_po_payment_terms(%L, 10, 0, 0)$$, test.po()), '42501',
  'วางแผนแก้เงื่อนไขไม่ได้');
select test.assert((select count(*) from public.v_invoices) = 0 and (select count(*) from public.v_customer_po_balances) = 0,
  'วางแผนไม่เห็นใบแจ้งหนี้/ยอดค้าง');
-- การ์ดมัดจำยังไม่เข้า (วางแผนเห็น ไม่มียอดเงิน)
select test.assert((select deposit_state = 'not_invoiced' from public.v_deposit_holds where customer_po_id = test.po()),
  'การ์ด: ยังไม่ออกใบแจ้งหนี้มัดจำ');
select test.as_user('0c');
select test.expect_error(format($$select public.set_customer_po_payment_terms(%L, 60, 50, 30)$$, test.po()), '23514',
  'มัดจำ + ก่อนส่ง เกิน 100% ไม่ได้');
select public.set_customer_po_payment_terms(test.po(), 30, 20, 30, 'ตามใบเสนอราคา');
select test.as_user('0d');  -- ชุด 27: ตั้งค่าบัญชี = หัวหน้าบัญชี/ผู้บริหาร
update public.accounting_settings set deposit_hold_enabled = false;
select test.as_user('06');
select test.assert((select count(*) from public.v_deposit_holds where customer_po_id = test.po()) = 0
    and public.customer_po_deposit_state(test.po()) = 'disabled', 'ปิดการเตือนที่ตั้งค่า → ไม่มีการ์ด');
select test.as_user('0d');
update public.accounting_settings set deposit_hold_enabled = true;
select test.as_user('0c');

-- ---------------------------------------------------------------------
-- ค) ใบแจ้งหนี้ตามงวด: มัดจำ 30% = 30,000 + VAT 2,100 = 32,100 · ก่อนส่ง 20% = 20,000 + 1,400 = 21,400
-- ---------------------------------------------------------------------
select test.as_user('06');
select test.expect_error(format($$select public.create_advance_invoice(%L, 'deposit')$$, test.po()), '42501',
  'วางแผนออกใบแจ้งหนี้ไม่ได้');
select test.as_user('0c');
insert into test_result select 'deposit', to_jsonb(public.create_advance_invoice(test.po(), 'deposit'));
select test.assert((select document_number like 'IV-____-____' and goods_amount = 30000 and subtotal = 30000 and vat_amount = 2100
                           and total_amount = 32100 and due_date = invoiced_on and status = 'issued' and customer_po_id = test.po()
                    from public.invoices where id = test.id('deposit')), 'มัดจำ 30% = 32,100 (รวม VAT) ครบกำหนดวันออก');
select test.assert((select count(*) = 1 and min(description) = 'เงินมัดจำ 30% ตาม ' || (select document_number from public.customer_purchase_orders where id = test.po()) || ' (PO ลูกค้า PO-DEP-001)'
                    from public.invoice_items where invoice_id = test.id('deposit')), 'รายการงวด: คำอธิบาย');
select test.expect_error(format($$select public.create_advance_invoice(%L, 'deposit')$$, test.po()), '23505',
  'มัดจำออกได้ PO ละ 1 ใบ');
select test.expect_error(format($$select public.create_advance_invoice(%L, 'pre_delivery', 7, null, null, 80000)$$, test.po()), '23514',
  'งวดรวมเกินยอด PO ไม่ได้');
insert into test_result select 'pre', to_jsonb(public.create_advance_invoice(test.po(), 'pre_delivery', 7, null, current_date + 5));
select test.assert((select total_amount = 21400 and due_date = current_date + 5 and credit_days = 5 from public.invoices where id = test.id('pre')),
  'ก่อนส่ง 20% = 21,400 · ครบกำหนดตามที่ใส่');
select test.as_user('06');
select test.assert((select deposit_state = 'unpaid' from public.v_deposit_holds where customer_po_id = test.po()),
  'การ์ด: ออกใบแล้ว ยังไม่รับเงิน');

-- ---------------------------------------------------------------------
-- ง) ใบเสร็จรับเงิน: รับมัดจำครบ → มัดจำเข้า (การ์ดหาย + LINE วางแผน)
-- ---------------------------------------------------------------------
select test.as_user('0c');
select test.expect_error(format($$select public.record_receipt(%L, current_date, 'transfer', %L)$$, test.customer(),
  jsonb_build_array(jsonb_build_object('invoice_id', test.id('deposit'), 'amount', 31000, 'withholding_amount', 1100))), '23514',
  'หัก ณ ที่จ่ายต้องมีหมายเหตุ');
select test.expect_error(format($$select public.record_receipt(%L, current_date, 'transfer', %L)$$, test.customer(),
  jsonb_build_array(jsonb_build_object('invoice_id', test.id('deposit'), 'amount', 40000))), '23514', 'ยอดเกินคงเหลือไม่ได้');
insert into test_result select 'rc_deposit', to_jsonb(public.record_receipt(test.customer(), current_date, 'transfer',
  jsonb_build_array(jsonb_build_object('invoice_id', test.id('deposit'), 'amount', 32100)), null, 'PC การเงิน'));
select test.assert((select document_number like 'RC-____-____' and amount = 32100 and device = 'PC การเงิน'
                    from public.receipts where id = test.id('rc_deposit')), 'ออกใบเสร็จ RC');
select test.assert((select status = 'paid' and paid_on = current_date from public.invoices where id = test.id('deposit')),
  'ใบแจ้งหนี้มัดจำ → รับครบ');
select test.as_user('06');
select test.assert((select count(*) from public.v_deposit_holds where customer_po_id = test.po()) = 0
    and public.customer_po_deposit_state(test.po()) = 'paid', 'มัดจำเข้าแล้ว → ไม่มีการ์ด');
reset role;
select test.assert(exists (select 1 from public.notifications where event_type = 'customer_deposit_received'
                           and link = '#/customer-pos/' || test.po() and message not like '%32%'),
  'LINE: มัดจำเข้าครบ (ไม่มียอดเงิน)');

-- ---------------------------------------------------------------------
-- ค) ใบแจ้งหนี้ตามใบส่งของ: หักงวดล่วงหน้าตามสัดส่วน · ใบสุดท้ายหักที่เหลือ
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('0c');
select test.assert((select count(*) from public.v_unbilled_delivery_notes where customer_id = test.customer()) = 2,
  'ใบส่งของรอออกใบแจ้งหนี้ 2 ใบ');
insert into test_result select 'iv1', to_jsonb(public.create_delivery_invoice(test.customer(), array[test.delivery('DN-IV-1')]));
-- ค่าสินค้า 50,000 · งวดล่วงหน้า 50,000 ÷ PO 100,000 = 50% → หัก 25,000 · VAT 1,750 · รวม 26,750 · เครดิต 30
select test.assert((select goods_amount = 50000 and advance_deduction = 25000 and subtotal = 25000 and vat_amount = 1750
                           and total_amount = 26750 and credit_days = 30 and due_date = invoiced_on + 30 and customer_po_id = test.po()
                    from public.invoices where id = test.id('iv1')), 'ใบแรก: หักมัดจำ/งวด 25,000 · เครดิต 30 วัน');
select test.assert((select count(*) = 1 and sum(amount) = 25000 from public.invoice_advance_deductions where invoice_id = test.id('iv1')),
  'บันทึกการหักต่อ PO');
select test.expect_error(format($$select public.create_delivery_invoice(%L, array[%L]::uuid[])$$, test.customer(), test.delivery('DN-IV-1')),
  '23514', 'ใบส่งของออกใบแจ้งหนี้ซ้ำไม่ได้');
select test.expect_error(format($$select public.create_billing_note(%L, array[%L]::uuid[])$$, test.customer(), test.delivery('DN-IV-1')),
  '23514', 'ใบวางบิลแบบเดิมจากใบส่งของที่ออกใบแจ้งหนี้แล้วไม่ได้');
select test.expect_error(format($$select public.cancel_invoice(%L, 'ผิด')$$, test.id('pre')), '23514',
  'ใบงวดที่ถูกหักไปแล้ว ยกเลิกไม่ได้');
insert into test_result select 'iv2', to_jsonb(public.create_delivery_invoice(test.customer(), array[test.delivery('DN-IV-2')], 7,
  null, '{}'::jsonb, 'ส่งงวดสุดท้าย'));
select test.assert((select advance_deduction = 25000 and total_amount = 26750 from public.invoices where id = test.id('iv2')),
  'ใบสุดท้าย: หักส่วนที่เหลือทั้งหมด');
select test.assert((select order_subtotal = 100000 and advance_invoiced = 50000 and advance_deducted = 50000
                           and delivery_goods_invoiced = 100000 and uninvoiced_amount = 0 and invoice_count = 4
                           and invoiced_total = 107000 and received_total = 32100 and outstanding_total = 74900
                           and deposit_state = 'paid' and deposit_amount = 30000
                    from public.v_customer_po_balances where customer_po_id = test.po()),
  'ยอดต่อ PO: ออกใบครบ 107,000 · รับ 32,100 · ค้าง 74,900');

-- ---------------------------------------------------------------------
-- จ) ใบวางบิลรวมหลายใบแจ้งหนี้
-- ---------------------------------------------------------------------
insert into test_result select 'bn', to_jsonb(public.create_billing_note_from_invoices(test.customer(),
  array[test.id('pre'), test.id('iv1'), test.id('iv2')], current_date, 'วางบิลรวม'));
select test.assert((select document_number like 'BN-%' and total_amount = 74900 and subtotal = 70000 and vat_amount = 4900
                           and due_date = current_date + 30 and status = 'billed'
                    from public.billing_notes where id = test.id('bn')), 'ใบวางบิลรวม 3 ใบ = 74,900 · นัดชำระ = ครบกำหนดช้าสุด');
select test.assert((select invoice_count = 3 and outstanding_amount = 74900 and delivery_note_numbers like 'DN-%, DN-%'
                    from public.v_billing_notes where id = test.id('bn')), 'view ใบวางบิล: เลขใบแจ้งหนี้/ใบส่งของ');
select test.expect_error(format($$select public.create_billing_note_from_invoices(%L, array[%L]::uuid[])$$, test.customer(), test.id('iv1')),
  '23514', 'ใบแจ้งหนี้อยู่ในใบวางบิลอื่นแล้ว');
select test.expect_error(format($$select public.create_billing_note_from_invoices(%L, array[%L]::uuid[])$$, test.customer(), test.id('deposit')),
  '23514', 'ใบที่รับครบแล้ววางบิลไม่ได้');
select test.expect_error(format($$select public.cancel_invoice(%L, 'ผิด')$$, test.id('iv2')), '23514',
  'ใบในใบวางบิล ยกเลิกไม่ได้');
select test.expect_error(format($$select public.record_billing_payment(%L, current_date, 100, 'cash')$$, test.id('bn')), '23514',
  'ใบวางบิลแบบใหม่ รับเงินผ่านใบเสร็จเท่านั้น');

-- รับเงินตามใบวางบิล: ก่อนส่งครบ + ใบแรก (หัก ณ ที่จ่าย 750) → บางส่วน
insert into test_result select 'rc_bn', to_jsonb(public.record_receipt(test.customer(), current_date, 'transfer',
  jsonb_build_array(jsonb_build_object('invoice_id', test.id('pre'), 'amount', 21400),
                    jsonb_build_object('invoice_id', test.id('iv1'), 'amount', 26000, 'withholding_amount', 750)),
  'หนังสือรับรองหัก 3% เลข 001'));
select test.assert((select amount = 47400 and withholding_amount = 750 and invoice_numbers like 'IV-%, IV-%'
                    from public.v_receipts where id = test.id('rc_bn')), 'ใบเสร็จ 1 ใบ ตัด 2 ใบแจ้งหนี้');
select test.assert((select status = 'partially_paid' and outstanding_amount = 26750 and received_amount = 47400 and withheld_amount = 750
                    from public.v_billing_notes where id = test.id('bn')), 'ใบวางบิล: รับบางส่วน คงเหลือ 26,750');
reset role;
select test.assert((select status = 'open' from public.customer_purchase_orders where id = test.po()), 'ยังค้างรับ → PO ยังไม่ปิด');
set role authenticated;
select test.as_user('0c');
-- ใบเสร็จผิด → ยกเลิก (เหตุผล) → ใบแจ้งหนี้กลับค้างรับ
insert into test_result select 'rc_wrong', to_jsonb(public.record_receipt(test.customer(), current_date, 'cash',
  jsonb_build_array(jsonb_build_object('invoice_id', test.id('iv2'), 'amount', 26750))));
select test.assert((select status = 'paid' from public.billing_notes where id = test.id('bn')), 'รับครบ → ใบวางบิลรับเงินแล้ว');
reset role;
select test.assert((select status = 'completed' from public.customer_purchase_orders where id = test.po()),
  'ส่งครบ + ใบแจ้งหนี้รับครบ → ปิด PO อัตโนมัติ');
set role authenticated;
select test.as_user('0c');
select test.expect_error(format($$select public.void_receipt(%L, '')$$, test.id('rc_wrong')), '23514', 'ยกเลิกใบเสร็จต้องมีเหตุผล');
select public.void_receipt(test.id('rc_wrong'), 'บันทึกวิธีรับเงินผิด');
select test.assert((select status = 'issued' from public.invoices where id = test.id('iv2'))
    and (select status = 'partially_paid' from public.billing_notes where id = test.id('bn')), 'ยกเลิกใบเสร็จ → กลับค้างรับ');
insert into test_result select 'rc_final', to_jsonb(public.record_receipt(test.customer(), current_date, 'transfer',
  jsonb_build_array(jsonb_build_object('invoice_id', test.id('iv2'), 'amount', 26750))));
select test.assert((select status = 'paid' and payment_method = 'transfer' from public.billing_notes where id = test.id('bn')),
  'รับครบอีกครั้ง → ใบวางบิลรับเงินแล้ว');

-- ---------------------------------------------------------------------
-- ฉ) ยอดค้างต่อลูกค้า · เงินเข้า · Dashboard · รายงาน
-- ---------------------------------------------------------------------
select test.assert((select outstanding_amount = 0 and open_document_count = 0 from public.v_customer_balances
                    where customer_id = test.customer()), 'ยอดค้างลูกค้า = 0');
select test.assert((select count(*) = 3 and sum(amount) = 32100 + 47400 + 26750 from public.v_cash_movements
                    where document_number like 'RC-%' and party_name = 'ลูกค้ามัดจำ ตัวอย่าง'), 'เงินเข้า: ใบเสร็จที่ไม่ยกเลิก');
select test.assert((select count(*) = 4 and sum(subtotal) = 100000 from public.v_receivable_documents
                    where customer_id = test.customer()), 'เอกสารลูกหนี้: ใบแจ้งหนี้ 4 ใบ รวมก่อน VAT = ยอด PO');
select test.assert((public.dashboard_finance(current_date, current_date) -> 'kpis' ->> 'sales')::numeric >= 100000,
  'Dashboard การเงิน: ยอดขายรวมใบแจ้งหนี้');
select test.assert(jsonb_array_length(public.opening_balance_report(current_date) -> 'receivables') >= 0, 'ยอดยกมาทำงานได้');
reset role;
select test.assert((select count(*) from public.line_daily_sections(current_date) where event_type = 'payment_overdue') = 1,
  'สรุป LINE ยังทำงาน');
set role authenticated;
select test.as_user('01');
select test.assert((select sales_amount = 100000 and units_sold = 20000 from public.finance_sku_margins(current_date, current_date)
                    where sku_code = 'IV-SKU'), 'กำไรขั้นต้น: ยอดขาย SKU จากใบแจ้งหนี้ (ก่อนหักมัดจำ)');

-- ---------------------------------------------------------------------
-- ซ) FlowAccount: เลขอ้างอิง = IV · หักมัดจำเป็นส่วนลด · งวด = หน่วย "งวด"
-- ---------------------------------------------------------------------
select test.as_user('0c');
select test.assert((select count(*) = 4 and bool_and(reference like 'IV-%') and sum(amount) = 100000 and sum(discount) = 50000
                    from public.v_sales_export_rows where customer_name = 'ลูกค้ามัดจำ ตัวอย่าง'),
  'ส่งออก: 4 แถว อ้างอิง IV · ส่วนลด = ที่หัก');
select test.assert((select quantity = 1 and unit_name = 'งวด' and sku_code is null and unit_price = 30000
                           and paid_on = current_date and payment_channel is not null
                    from public.v_sales_export_rows where invoice_id = test.id('deposit')), 'แถวมัดจำ: 1 งวด · รับเงินแล้ว');
select test.assert((select unit_name = 'ซอง' and quantity = 10000 and unit_price = 5 and discount = 25000 and amount = 25000
                    from public.v_sales_export_rows where invoice_id = test.id('iv1')), 'แถวสินค้า: ส่วนลด 25,000');
select public.record_sales_export_documents(array[test.id('deposit'), test.id('pre'), test.id('iv1'), test.id('iv2')],
  'FlowAccount-Sales.xlsx', 4, current_date, current_date, 'PC');
select test.assert((select count(*) = 4 from public.invoices where customer_id = test.customer() and flowaccount_export_id is not null),
  'บันทึกส่งออกแล้ว');

-- ยกเลิก + ล็อกเดือน
insert into test_result select 'pre2', to_jsonb(public.create_advance_invoice(
  (select id from public.customer_purchase_orders where status = 'open' and customer_id <> test.customer() limit 1),
  'deposit', 0, null, null, 100));
select test.assert((select status = 'cancelled' and cancel_reason = 'ลูกค้าไม่จ่ายมัดจำ'
                    from public.cancel_invoice(test.id('pre2'), 'ลูกค้าไม่จ่ายมัดจำ')), 'ยกเลิกใบแจ้งหนี้ที่ยังไม่รับเงิน');
-- ปิดเดือน: ส่ง id ใบแจ้งหนี้ (และ null) ใน billing_note_ids → ผูกไฟล์ขาย
insert into test_result select 'old_iv', to_jsonb(public.create_advance_invoice(
  (select id from public.customer_purchase_orders where status = 'open' and customer_id <> test.customer() limit 1),
  'deposit', 7, (date_trunc('month', current_date) - interval '3 months')::date, null, 100));
select test.as_user('0d');  -- ชุด 27: ปิดเดือน = หัวหน้าบัญชี
select public.close_accounting_period((date_trunc('month', current_date) - interval '3 months')::date,
  jsonb_build_array(jsonb_build_object('file_kind', 'sales', 'file_name', 'FlowAccount-Sales.xlsx', 'row_count', 1,
    'storage_path', 'FlowAccount/' || to_char(date_trunc('month', current_date) - interval '3 months', 'YYYY-MM') || '/FlowAccount-Sales.xlsx')),
  '{}', array[test.id('old_iv'), null], 'PC');
select test.assert((select flowaccount_export_id is not null from public.invoices where id = test.id('old_iv')),
  'ปิดเดือน: ใบแจ้งหนี้ถูกผูกไฟล์ขาย');
select test.as_user('0c');
select test.expect_error(format($$select public.cancel_invoice(%L, 'x')$$, test.id('old_iv')), '23514', 'ส่งออกแล้ว/เดือนปิด ยกเลิกไม่ได้');
reset role;
insert into public.accounting_periods (period_month, status) values ((date_trunc('month', current_date) - interval '2 months')::date, 'closed');
set role authenticated;
select test.as_user('0c');
select test.expect_error(format($$select public.record_receipt(%L, %L, 'cash', %L)$$, test.customer(),
  (date_trunc('month', current_date) - interval '2 months')::date,
  jsonb_build_array(jsonb_build_object('invoice_id', test.id('iv2'), 'amount', 1))), '23514', 'เดือนปิดแล้ว ออกใบเสร็จย้อนไม่ได้');
select test.as_user('08');
select test.expect_error(format($$select public.void_receipt(%L, 'x')$$, test.id('rc_final')), '42501', 'ฝ่ายแพ็คยกเลิกใบเสร็จไม่ได้');
select test.assert((select count(*) from public.v_receipts) = 0, 'ฝ่ายแพ็คไม่เห็นใบเสร็จ');
reset role;
delete from public.accounting_period_files where accounting_period_id in (select id from public.accounting_periods
  where period_month in ((date_trunc('month', current_date) - interval '2 months')::date, (date_trunc('month', current_date) - interval '3 months')::date));
delete from public.accounting_periods where period_month in ((date_trunc('month', current_date) - interval '2 months')::date,
  (date_trunc('month', current_date) - interval '3 months')::date);
drop table test_result;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
