-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 12: รับเงินหลายงวด · ปิด PO ลูกค้า/ใบสั่งผลิตอัตโนมัติ + เปิดกลับ · ตัดเศษรอแพ็ค · ตัดสต็อค BOM+FIFO
-- รันผ่าน: npm run test:db (ต่อจาก 95 — ใบสั่งผลิต "เทสต์ผลิต 3 ขั้น" แพ็คแล้ว: Lot FG 1 เหลือ 4,000 · Lot FG 2 เหลือ 6,890
--          ใบส่งของใบที่ 2 (1,000) ปล่อยแล้ว ใบวางบิลถูกยกเลิก → รอวางบิล)
-- ผู้ใช้: ...01 ผู้บริหาร · ...06 วางแผน (ขอตัดสต็อค — R&D ...02 ถูกปิดในเทสต์ 10) · ...07 ผลิต · ...08 แพ็ค · ...0a ผู้จัดการ · ...0c การเงิน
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
create function test.location(code text) returns uuid language sql as $$
  select id from public.storage_locations where storage_locations.code = location.code
$$;
create function test.the_order() returns uuid language sql as $$
  select id from public.production_orders where notes = 'เทสต์ผลิต 3 ขั้น'
$$;
create function test.order_status() returns text language sql as $$
  select status from public.production_orders where id = test.the_order()
$$;
create function test.sku() returns uuid language sql as $$
  select id from public.skus where code = 'SKU-TEST-01'
$$;
create function test.customer() returns uuid language sql as $$
  select customer_id from public.skus where code = 'SKU-TEST-01'
$$;
create function test.fg_lot(run_index integer) returns uuid language sql as $$
  select fg_lot_id from public.packing_runs where production_order_id = test.the_order()
  order by created_at, id offset run_index - 1 limit 1
$$;
create function test.balance(target_lot uuid, location_kind text) returns numeric language sql as $$
  select coalesce(sum(quantity), 0) from public.v_lot_location_balances as balance
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = location_kind
  where balance.lot_id = target_lot
$$;
create function test.new_po() returns uuid language sql as $$
  select id from public.customer_purchase_orders where notes = 'เทสต์ปิดอัตโนมัติ'
$$;
create function test.bill_state(bill uuid) returns text language sql as $$
  select status from public.billing_notes where id = bill
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---------------------------------------------------------------------
-- รับเงินหลายงวด
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('0c');
create temporary table bill as
  select (public.create_billing_note(test.customer(),
    array(select delivery_note_id from public.v_unbilled_delivery_notes where customer_id = test.customer()), 0)).id as id;
grant select on bill to authenticated;
select test.assert((select total_amount from public.billing_notes where id = (select id from bill)) = 4500, 'ใบวางบิลใหม่ 1,000 × 4.50 = 4,500 (VAT 0)');
select public.record_billing_payment((select id from bill), current_date, 2000, 'transfer', 'งวด 1');
select test.assert(
  test.bill_state((select id from bill)) = 'partially_paid'
    and (select outstanding_amount from public.v_billing_notes where id = (select id from bill)) = 2500
    and (select received_amount from public.v_billing_notes where id = (select id from bill)) = 2000
    and (select payment_state from public.v_billing_notes where id = (select id from bill)) = 'partially_paid',
  'งวด 1 รับ 2,000 → "รับบางส่วน" คงเหลือ 2,500');
select test.expect_error($$select public.record_billing_payment((select id from bill), current_date, 3000, 'cash')$$, '23514', 'รับเกินคงเหลือไม่ได้');
select test.expect_error($$select public.record_billing_payment((select id from bill), current_date, 2400, 'cash', null, 100)$$, '23514',
  'หัก ณ ที่จ่ายต้องมีหมายเหตุ');
select test.expect_error($$select public.cancel_billing_note((select id from bill), 'ผิด')$$, '23514', 'มีงวดรับเงินแล้วยกเลิกใบไม่ได้');
select public.record_billing_payment((select id from bill), current_date, 2400, 'cheque', 'หัก ณ ที่จ่าย 100 บาท ใบ 50ทวิ เลข 12', 100);
select test.assert(
  test.bill_state((select id from bill)) = 'paid'
    and (select paid_amount from public.billing_notes where id = (select id from bill)) = 4500
    and (select withheld_amount from public.v_billing_notes where id = (select id from bill)) = 100
    and (select count(*) from public.v_billing_payments where billing_note_id = (select id from bill)) = 2,
  'งวด 2 รับ 2,400 + หัก ณ ที่จ่าย 100 → รับครบ (2 งวด)');
select test.expect_error($$select public.void_billing_payment(id, ' ') from public.billing_payments where note = 'งวด 1'$$, '23514', 'ยกเลิกงวดต้องมีเหตุผล');
select public.void_billing_payment(id, 'บันทึกซ้ำกับใบอื่น') from public.billing_payments where note = 'งวด 1';
select test.assert(
  test.bill_state((select id from bill)) = 'partially_paid'
    and (select outstanding_amount from public.v_billing_notes where id = (select id from bill)) = 2000
    and (select voided_by from public.billing_payments where note = 'งวด 1') = '00000000-0000-0000-0000-00000000000c',
  'ยกเลิกงวด 1 (ไม่ลบ บันทึกผู้ยกเลิก) → กลับเป็นรับบางส่วน คงเหลือ 2,000');
select public.record_billing_payment((select id from bill), current_date, 2000, 'transfer', 'งวด 3');
select test.assert(test.bill_state((select id from bill)) = 'paid', 'งวด 3 → รับครบอีกครั้ง');
select test.as_user('08');
select test.assert((select count(*) from public.billing_payments) = 0, 'ฝ่ายแพ็คไม่เห็นงวดรับเงิน');
reset role;

-- ---------------------------------------------------------------------
-- ตัดเศษรอแพ็คเป็นของเสีย (เศษ 15 ซองจำลองค้างห้องรอแพ็ค)
-- ---------------------------------------------------------------------
insert into public.lots (lot_number, lot_kind, sku_id, status, production_order_id, batch_reference)
values ('WF-เทสต์เศษ', 'wip_fg', test.sku(), 'released', test.the_order(), 'B-เทสต์');
select public.record_stock_movement((select id from public.lots where lot_number = 'WF-เทสต์เศษ'), 'production_output', null,
  test.location('PACK-WAIT'), 15, 'ผลผลิตจาก Batch');
set role authenticated;
select test.as_user('07');
select test.expect_error($$select public.write_off_wip_fg(test.the_order(), 'ซองยับ', array['general/x.jpg'])$$, '42501', 'ฝ่ายผลิตตัดเศษไม่ได้');
select test.as_user('08');
select test.expect_error($$select public.write_off_wip_fg(test.the_order(), 'ซองยับ', null)$$, '23514', 'ตัดเศษต้องมีรูป');
select test.expect_error($$select public.write_off_wip_fg(test.the_order(), ' ', array['general/x.jpg'])$$, '23514', 'ตัดเศษต้องมีเหตุผล');
select test.expect_error($$select public.write_off_wip_fg(test.the_order(), 'ซองยับ', array['general/x.jpg'], 20)$$, '23514', 'ตัดเกินเศษไม่ได้');
create temporary table written as
  select public.write_off_wip_fg(test.the_order(), 'ซองยับ แพ็คไม่ได้', array['general/stock_movement/2026-12/w.jpg']) as quantity;
grant select on written to authenticated;
select test.assert(
  (select quantity from written) = 15
    and test.balance((select id from public.lots where lot_number = 'WF-เทสต์เศษ'), 'awaiting_packing') = 0
    and test.balance((select id from public.lots where lot_number = 'WF-เทสต์เศษ'), 'scrap') = 15
    and exists (select 1 from public.attachments where caption = 'รูปเศษรอแพ็ค → ของเสีย'),
  'ตัดเศษ 15 ซอง → ห้องของเสีย + รูป');

-- ---------------------------------------------------------------------
-- ปิด PO ลูกค้าอัตโนมัติ (ส่งครบ + รับเงินครบ) · ใบสั่งผลิตปิดเมื่อส่ง FG ครบ · ผู้บริหารเปิดกลับ
-- ---------------------------------------------------------------------
reset role;
insert into public.customer_purchase_orders (document_number, customer_id, notes) values ('x', test.customer(), 'เทสต์ปิดอัตโนมัติ');
insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units)
values (test.new_po(), test.sku(), 10, 3, 1);   -- 10 ลัง = 9,000 ซอง (ระบบคำนวณ)
set role authenticated;
select test.as_user('08');
create temporary table po_note as
  select (public.create_delivery_note(test.customer(), jsonb_build_array(
    jsonb_build_object('lot_id', test.fg_lot(1), 'base_units', 4000),
    jsonb_build_object('lot_id', test.fg_lot(2), 'base_units', 5000)), test.new_po())).id as id;
grant select on po_note to authenticated;
select test.as_user('0a');
select public.decide_delivery_release((select id from po_note), true);
select test.assert(
  (select status from public.customer_purchase_orders where id = test.new_po()) = 'open'
    and test.order_status() = 'packed',
  'ส่งครบ 9,000 แต่ยังไม่วางบิล/รับเงิน → PO ยังเปิด · FG ใบสั่งผลิตยังเหลือ → ยังไม่ปิด');
select test.as_user('0c');
select public.set_customer_po_item_price(id, 4) from public.customer_po_items where customer_po_id = test.new_po();
create temporary table po_bill as
  select (public.create_billing_note(test.customer(), array[(select id from po_note)], 7)).id as id;
grant select on po_bill to authenticated;
select public.record_billing_payment((select id from po_bill), current_date, 20000, 'transfer', 'งวดแรก');
select test.assert((select status from public.customer_purchase_orders where id = test.new_po()) = 'open', 'รับเงินบางส่วน → PO ยังเปิด');
select public.record_billing_payment((select id from po_bill), current_date,
  (select outstanding_amount from public.v_billing_notes where id = (select id from po_bill)), 'transfer', 'งวดสุดท้าย');
select test.assert(
  (select status from public.customer_purchase_orders where id = test.new_po()) = 'completed'
    and exists (select 1 from public.customer_po_events where customer_po_id = test.new_po() and event_type = 'auto_completed'),
  'ส่งครบ + รับเงินครบ → PO ลูกค้าปิดอัตโนมัติ + ไทม์ไลน์');
select test.as_user('06');
select test.expect_error($$update public.customer_purchase_orders set status = 'open' where id = test.new_po()$$, '42501',
  'แก้สถานะ PO ที่ปิดแล้วตรง ๆ ไม่ได้');
select test.as_user('0a');
select test.expect_error($$select public.reopen_customer_po(test.new_po(), 'ลูกค้าสั่งเพิ่ม')$$, '42501', 'ผู้จัดการเปิด PO กลับไม่ได้');
select test.as_user('01');
select test.expect_error($$select public.reopen_customer_po(test.new_po(), ' ')$$, '23514', 'เปิดกลับต้องมีเหตุผล');
select public.reopen_customer_po(test.new_po(), 'ลูกค้าแจ้งของเสียหาย ส่งทดแทน');
select test.assert(
  (select status from public.customer_purchase_orders where id = test.new_po()) = 'open'
    and (select note from public.customer_po_events where customer_po_id = test.new_po() and event_type = 'reopened') = 'ลูกค้าแจ้งของเสียหาย ส่งทดแทน'
    and (select created_by from public.customer_po_events where customer_po_id = test.new_po() and event_type = 'reopened')
        = '00000000-0000-0000-0000-000000000001',
  'ผู้บริหารเปิด PO กลับ (เหตุผล + ผู้ทำ)');

-- ส่ง FG ที่เหลือของใบสั่งผลิตจนหมด → ใบสั่งผลิต "ส่งแล้ว/ปิดงาน"
select test.as_user('08');
create temporary table last_note as
  select (public.create_delivery_note(test.customer(), jsonb_build_array(
    jsonb_build_object('lot_id', test.fg_lot(2), 'base_units', test.balance(test.fg_lot(2), 'fg')::integer)))).id as id;
grant select on last_note to authenticated;
select test.as_user('0a');
select public.decide_delivery_release((select id from last_note), true);
select test.assert(
  test.order_status() = 'shipped_closed'
    and exists (select 1 from public.production_order_events where production_order_id = test.the_order()
                and to_status = 'shipped_closed' and note = 'ส่ง FG ครบ (อัตโนมัติ)'),
  'FG ของใบสั่งผลิตส่งหมด → "ส่งแล้ว/ปิดงาน" อัตโนมัติ');
select test.expect_error($$select public.reopen_production_order(test.the_order(), 'ลูกค้าตีกลับ')$$, '42501', 'ผู้จัดการเปิดใบสั่งผลิตกลับไม่ได้');
select test.as_user('01');
select public.reopen_production_order(test.the_order(), 'ลูกค้าตีกลับ 1 ลัง');
select test.assert(
  test.order_status() = 'packed'
    and exists (select 1 from public.production_order_events where production_order_id = test.the_order()
                and to_status = 'packed' and note = 'ผู้บริหารเปิดกลับ: ลูกค้าตีกลับ 1 ลัง'),
  'ผู้บริหารเปิดใบสั่งผลิตกลับ (เหตุผลในไทม์ไลน์)');

-- ---------------------------------------------------------------------
-- ตัดสต็อค BOM+FIFO (เมนูแยก)
-- ---------------------------------------------------------------------
select test.as_user('08');
select test.expect_error($$select public.request_bom_stock_deduction(test.sku(), 3000, 'base_units', 'rd', 'ทดลอง')$$, '42501',
  'ฝ่ายแพ็คขอตัดสต็อคไม่ได้');
select test.as_user('06');
select test.expect_error($$select public.request_bom_stock_deduction(test.sku(), 3000, 'base_units', 'rd', ' ')$$, '23514', 'ต้องมีเหตุผล');
select test.expect_error($$select public.request_bom_stock_deduction(test.sku(), 0, 'base_units', 'rd', 'x')$$, '23514', 'จำนวนต้องมากกว่า 0');
select test.expect_error($$select public.request_bom_stock_deduction(test.sku(), 1, 'batches', 'rd', 'x', test.location('MAIN'))$$, '23514',
  'ปลายทางต้องเป็น WIP หรือใช้ไปเลย');
create temporary table rd_request as
  select (public.request_bom_stock_deduction(test.sku(), 3000, 'base_units', 'rd', 'ทดลองสูตรรสใหม่', null, 'มือถือ R&D')).id as id;
grant select on rd_request to authenticated;
create temporary table expected_lines as
  select quantity.material_id,
         round(sum(quantity.quantity_per_batch * 3000.0 / bom.output_base_units_per_batch
               * case when item.usage_basis = 'per_batch' then 1 + bom.loss_allowance_percent / 100 else 1 end), 4) as required
  from public.v_bom_item_quantities as quantity
  join public.bom_items as item on item.id = quantity.bom_item_id
  join public.boms as bom on bom.id = quantity.bom_id and bom.status = 'active' and bom.sku_id = test.sku()
  group by quantity.material_id;
grant select on expected_lines to authenticated;
select test.assert(
  (select document_number from public.bom_stock_deductions where id = (select id from rd_request)) like 'SD-____-____'
    and (select status from public.bom_stock_deductions where id = (select id from rd_request)) = 'pending_approval'
    and (select count(*) from public.bom_stock_deduction_lines where deduction_id = (select id from rd_request))
        = (select count(*) from expected_lines)
    and not exists (
      select 1 from public.bom_stock_deduction_lines as line join expected_lines as expected on expected.material_id = line.material_id
      where line.deduction_id = (select id from rd_request) and line.required_quantity <> expected.required)
    and not exists (select 1 from information_schema.columns where table_name = 'v_bom_stock_deduction_lines' and column_name like '%name%'),
  'ขอตัด 3,000 ซอง → รายการสารจาก BOM active × (3,000 ÷ ซองต่อ Batch) × Loss % (Code เท่านั้น) รออนุมัติ');
select test.expect_error($$select public.decide_bom_stock_deduction((select id from rd_request), true)$$, '42501', 'ผู้ขอ (วางแผน) อนุมัติเองไม่ได้');
select test.as_user('0a');
select test.expect_error($$select public.decide_bom_stock_deduction((select id from rd_request), false)$$, '23514', 'ไม่อนุมัติต้องมีเหตุผล');
create temporary table main_before as
  select material_id, (select coalesce(sum(balance.quantity), 0) from public.v_lot_location_balances as balance
                       join public.lots as lot on lot.id = balance.lot_id and lot.material_id = expected_lines.material_id
                       join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'main') as quantity
  from expected_lines;
grant select on main_before to authenticated;
select public.decide_bom_stock_deduction((select id from rd_request), true, 'อนุมัติงาน R&D', 'แท็บเล็ตผู้จัดการ');
select test.assert(
  (select status from public.bom_stock_deductions where id = (select id from rd_request)) = 'executed'
    and (select decided_by from public.bom_stock_deductions where id = (select id from rd_request)) = '00000000-0000-0000-0000-00000000000a'
    and not exists (
      select 1 from public.v_bom_stock_deduction_lines as line
      where line.deduction_id = (select id from rd_request) and line.deducted_quantity <> line.required_quantity)
    and not exists (
      select 1 from public.v_bom_stock_deduction_picks where deduction_id = (select id from rd_request) and movement_type <> 'consume')
    and not exists (
      select 1 from main_before join expected_lines using (material_id)
      where main_before.quantity - (select coalesce(sum(balance.quantity), 0) from public.v_lot_location_balances as balance
                                    join public.lots as lot on lot.id = balance.lot_id and lot.material_id = main_before.material_id
                                    join public.storage_locations as location on location.id = balance.location_id
                                      and location.location_type = 'main') <> expected_lines.required),
  'ผู้จัดการอนุมัติ → ตัดคลังหลักตาม FIFO ครบทุกสาร ("ใช้ไปเลย" = consume) · ย้อนรอย Lot ได้');
-- ไป WIP ที่เลือก
select test.as_user('07');
create temporary table wip_request as
  select (public.request_bom_stock_deduction(test.sku(), 1, 'batches', 'urgent', 'งานด่วนลูกค้าขอตัวอย่าง',
    (select id from public.storage_locations where production_order_id = test.the_order() and location_type = 'wip'))).id as id;
grant select on wip_request to authenticated;
select test.as_user('01');
select public.decide_bom_stock_deduction((select id from wip_request), true);
select test.assert(
  not exists (select 1 from public.v_bom_stock_deduction_picks where deduction_id = (select id from wip_request) and movement_type <> 'transfer')
    and exists (select 1 from public.stock_movements as movement
                join public.bom_stock_deduction_picks as pick on pick.stock_movement_id = movement.id
                join public.bom_stock_deduction_lines as line on line.id = pick.line_id and line.deduction_id = (select id from wip_request)
                join public.storage_locations as location on location.id = movement.to_location_id and location.location_type = 'wip'),
  'ปลายทาง WIP → ย้ายคลังหลัก → WIP (transfer)');
-- ของไม่พอ → อนุมัติไม่ได้ · ผู้ขอยกเลิกเอง
select test.as_user('06');
create temporary table huge_request as
  select (public.request_bom_stock_deduction(test.sku(), 100000, 'batches', 'trial', 'ทดลองใหญ่')).id as id;
grant select on huge_request to authenticated;
select test.as_user('0a');
select test.expect_error($$select public.decide_bom_stock_deduction((select id from huge_request), true)$$, '23514', 'ของไม่พอ → อนุมัติไม่ได้');
select test.as_user('07');
select test.expect_error($$select public.cancel_bom_stock_deduction((select id from huge_request), 'x')$$, '42501', 'คนอื่นยกเลิกใบไม่ได้');
select test.as_user('06');
select public.cancel_bom_stock_deduction((select id from huge_request), 'ขอผิดจำนวน');
select test.assert((select status from public.bom_stock_deductions where id = (select id from huge_request)) = 'cancelled',
  'ผู้ขอยกเลิกใบที่รออนุมัติได้');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.bom_stock_deductions$$, '42501', 'anon อ่านใบตัดสต็อคไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
