-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 11: แพ็ค → Lot FG → QC FG → ใบส่งของ (อนุมัติปล่อย ออกรถ ถึงแล้ว) → ใบวางบิล → รับเงิน
--                      + คำตอบ PR #14 (สูญเสียตอนคืนเฉลี่ยเข้า Batch · ปุ่ม FG ชั่วคราวปิด)
-- รันผ่าน: npm run test:db (ต่อจาก 90 — ใบสั่งผลิต "เทสต์ผลิต 3 ขั้น" รอแพ็ค: WIP-FG Batch 1 = 8,900 · Batch 2 = 7,990)
-- ผู้ใช้: ...01 ผู้บริหาร · ...05 QC · ...07 ผลิต · ...08 แพ็ค · ...0a ผู้จัดการ · ...0c การเงิน (สร้างในเทสต์นี้)
-- SKU-TEST-01: 1 ลัง = 30 กล่อง × 30 ซอง = 900 ซอง · ลูกค้าเครดิต 30 วัน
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
create function test.customer() returns uuid language sql as $$
  select customer_id from public.skus where code = 'SKU-TEST-01'
$$;
create function test.customer_po() returns uuid language sql as $$
  select po.id from public.customer_purchase_orders as po
  join public.customer_po_items as item on item.customer_po_id = po.id
  join public.skus as sku on sku.id = item.sku_id and sku.code = 'SKU-TEST-01'
  where po.customer_id = test.customer() and po.status = 'open'
  order by po.created_at limit 1
$$;
create function test.po_item() returns uuid language sql as $$
  select item.id from public.customer_po_items as item
  join public.skus as sku on sku.id = item.sku_id and sku.code = 'SKU-TEST-01'
  where item.customer_po_id = test.customer_po() order by item.sort_order limit 1
$$;
-- Lot FG จากแพ็คครั้งที่ n ของใบสั่งผลิตนี้
create function test.fg_lot(run_index integer) returns uuid language sql as $$
  select fg_lot_id from public.packing_runs where production_order_id = test.the_order()
  order by created_at, id offset run_index - 1 limit 1
$$;
create function test.fg_quantity(target_lot uuid) returns numeric language sql as $$
  select coalesce(sum(quantity), 0) from public.v_lot_location_balances as balance
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'fg'
  where balance.lot_id = target_lot
$$;
create function test.note_status(note_id uuid) returns text language sql as $$
  select status from public.delivery_notes where id = note_id
$$;
grant execute on all functions in schema test to authenticated, anon;

-- พนักงานการเงิน (ตำแหน่งใหม่ชุด 11)
insert into auth.users (id, email, raw_user_meta_data)
values ('00000000-0000-0000-0000-00000000000c', 'finance@test.local', '{"full_name": "ทดสอบ finance"}');
update public.profiles set position_code = 'finance' where id = '00000000-0000-0000-0000-00000000000c';

-- ---------------------------------------------------------------------
-- คำตอบ PR #14
-- ---------------------------------------------------------------------
select test.assert(
  (select column_default from information_schema.columns
   where table_name = 'inventory_settings' and column_name = 'manual_fg_enabled') = 'false',
  'ชุด C: ปุ่ม FG ชั่วคราวปิดเป็นค่าเริ่มต้น');
update public.inventory_settings set manual_fg_enabled = false;
set role authenticated;
select test.as_user('01');
create temporary table loss_check as
  select batch_id, loss_cost, loss_adjusted_at, produced_units from public.v_batch_actual_costs
  where production_order_id = test.the_order();
grant select on loss_check to authenticated;
select test.assert(
  (select count(*) from loss_check where loss_cost > 0 and loss_adjusted_at is not null) = 2
    and (select round(sum(loss_cost), 2) from loss_check) = (
      select round(sum(movement.quantity * cost.unit_cost), 2) from public.stock_movements as movement
      join public.v_lot_unit_costs as cost on cost.lot_id = movement.lot_id
      where movement.movement_type = 'production_loss' and movement.production_order_id = test.the_order())
    and abs((select loss_cost from loss_check where produced_units = 8900) / (select loss_cost from loss_check where produced_units = 7990)
            - 8900.0 / 7990) < 0.001,
  'สูญเสียตอนคืนของเฉลี่ยเข้าทั้ง 2 Batch ตามสัดส่วนผลผลิต (8,900 : 7,990) · บันทึกเวลาที่ปรับ');
select test.as_user('0c');
select test.assert(
  public.can_see_billing() and (select count(*) from public.v_batch_actual_costs) = 0,
  'การเงินเห็นการเงิน แต่ไม่เห็นต้นทุนวัตถุดิบ');

-- ---------------------------------------------------------------------
-- แพ็ค
-- ---------------------------------------------------------------------
select test.as_user('07');
select test.expect_error($$select public.pack_wip_fg(test.the_order(), '{"3": 1}')$$, '42501', 'ฝ่ายผลิตแพ็คไม่ได้');
select test.as_user('08');
select test.assert(
  (select waiting_base_units from public.v_packing_queue where production_order_id = test.the_order()) = 8900 + 7990,
  'คิวแพ็ค: รอแพ็ค 16,890 ซอง');
select test.expect_error($$select public.pack_wip_fg(test.the_order(), '{"3": 100}')$$, '23514', 'แพ็คเกินของรอแพ็คไม่ได้');
select test.expect_error($$select public.pack_wip_fg(test.the_order(), '{"5": 1}')$$, '23514', 'ชั้นบรรจุที่ไม่มีไม่ได้');
select test.expect_error($$select public.pack_wip_fg(test.the_order(), '{"3": -1}')$$, '23514', 'จำนวนติดลบไม่ได้');
select public.pack_wip_fg(test.the_order(), '{"3": 10}', 'แพ็ครอบเช้า', null, 'มือถือแพ็ค');
select test.assert(
  (select lot_kind || '|' || status from public.lots where id = test.fg_lot(1)) = 'fg|hold'
    and (select lot_number from public.lots where id = test.fg_lot(1)) like 'FG-____-___-01'
    and test.fg_quantity(test.fg_lot(1)) = 9000
    and (select count(*) from public.packing_run_sources where packing_run_id =
         (select id from public.packing_runs where fg_lot_id = test.fg_lot(1))) = 2
    and (select top_level_units from public.packing_runs where fg_lot_id = test.fg_lot(1)) = 10
    and (select batch_reference from public.lots where id = test.fg_lot(1)) like '%, %'
    and (select count(*) from public.stock_movements where movement_type = 'pack_out' and note =
         (select lot_number from public.lots where id = test.fg_lot(1))) = 2
    and test.order_status() = 'awaiting_packing',
  'แพ็ค 10 ลัง = 9,000 ซอง → Lot FG-ปีเดือน-เลข MO-01 "รอ QC FG" ในคลัง FG · ตัด WIP-FG 2 Batch (Batch 1 ก่อน) · ยังเหลือรอแพ็ค');
select test.assert(
  (select count(distinct batch_number) from public.v_fg_lot_trace where fg_lot_id = test.fg_lot(1)) = 2
    and exists (select 1 from public.v_fg_lot_trace where fg_lot_id = test.fg_lot(1) and usage_kind = 'formula'
                and material_lot_number is not null and material_code like 'M-%')
    and not exists (select 1 from information_schema.columns where table_name = 'v_fg_lot_trace' and column_name like '%name%'),
  'ย้อนรอย Lot FG → 2 Batch → Lot วัตถุดิบ (Code เท่านั้น)');
-- แพ็คที่เหลือพร้อมเศษ: 8 ลัง + 690 ซอง = 7,890 → ห้องรอแพ็คว่าง → ใบสั่งผลิต "แพ็คแล้ว"
select public.pack_wip_fg(test.the_order(), '{"3": 8, "1": 690}');
select test.assert(
  test.fg_quantity(test.fg_lot(2)) = 7890
    and (select lot_number from public.lots where id = test.fg_lot(2)) like 'FG-____-___-02'
    and not exists (select 1 from public.v_packing_queue where production_order_id = test.the_order())
    and test.order_status() = 'packed'
    and exists (select 1 from public.production_order_events where production_order_id = test.the_order()
                and to_status = 'packed' and note like 'แพ็คครบ%'),
  'แพ็คเศษได้ · ห้องรอแพ็คว่าง → ใบสั่งผลิต "แพ็คแล้ว" อัตโนมัติ');
select test.expect_error($$select public.receive_fg_lot(sku_id, 3::smallint, 1, null, null, null, array['general/lot/x.jpg'])
  from public.production_orders where id = test.the_order()$$, '23514', 'ปุ่มรับ FG ชั่วคราวปิดแล้ว');

-- ---------------------------------------------------------------------
-- ใบส่งของ
-- ---------------------------------------------------------------------
select test.expect_error(
  $$select public.create_delivery_note(test.customer(), jsonb_build_array(jsonb_build_object('lot_id', test.fg_lot(1), 'base_units', 900)))$$,
  '23514', 'Lot FG ยังไม่ผ่าน QC → ใส่ใบส่งของไม่ได้');
select test.as_user('05');
select public.record_qc_inspection(array[test.fg_lot(1), test.fg_lot(2)], true);
select test.as_user('08');
select test.expect_error(
  $$select public.create_delivery_note(test.customer(), jsonb_build_array(jsonb_build_object('lot_id', test.fg_lot(1), 'base_units', 9999)))$$,
  '23514', 'ส่งเกินยอดพร้อมส่งไม่ได้');
create temporary table first_note as
  select (public.create_delivery_note(test.customer(), jsonb_build_array(jsonb_build_object('lot_id', test.fg_lot(1), 'base_units', 5000)),
            test.customer_po(), current_date, 'Kerry', '1กข-1234', 'สมปอง', 'ปทุมธานี', 'ส่งรอบแรก')).id as id;
grant select on first_note to authenticated;
select test.assert(
  test.note_status((select id from first_note)) = 'pending_release'
    and (select document_number from public.delivery_notes where id = (select id from first_note)) like 'DN-____-____'
    and (select customer_po_item_id from public.delivery_note_items where delivery_note_id = (select id from first_note)) = test.po_item()
    and (select available_quantity from public.v_fg_available_lots where lot_id = test.fg_lot(1)) = 4000
    and test.fg_quantity(test.fg_lot(1)) = 9000,
  'ใบส่งของ DN รออนุมัติ · จับคู่รายการ PO อัตโนมัติ · จอง 5,000 (พร้อมส่งเหลือ 4,000) · ยังไม่ตัด FG');
select test.expect_error(
  $$select public.create_delivery_note(test.customer(), jsonb_build_array(jsonb_build_object('lot_id', test.fg_lot(1), 'base_units', 4500)))$$,
  '23514', 'ยอดที่จองในใบรออนุมัติ นับเป็นส่งไม่ได้แล้ว');
select test.expect_error($$select public.decide_delivery_release((select id from first_note), true)$$, '42501', 'แพ็คอนุมัติปล่อยเองไม่ได้');
select test.expect_error($$select public.record_delivery_dispatch((select id from first_note), array['general/x.jpg'])$$, '23514', 'ยังไม่อนุมัติ → ออกรถไม่ได้');
select test.as_user('0a');
select public.decide_delivery_release((select id from first_note), true, null, 'แท็บเล็ตผู้จัดการ');
select test.assert(
  test.note_status((select id from first_note)) = 'released'
    and (select released_by from public.delivery_notes where id = (select id from first_note)) = '00000000-0000-0000-0000-00000000000a'
    and (select release_device from public.delivery_notes where id = (select id from first_note)) = 'แท็บเล็ตผู้จัดการ'
    and test.fg_quantity(test.fg_lot(1)) = 4000
    and (select movement_type from public.stock_movements where id =
         (select stock_movement_id from public.delivery_note_items where delivery_note_id = (select id from first_note))) = 'fg_dispatch',
  'ผู้จัดการอนุมัติปล่อย (ชื่อ เวลา อุปกรณ์) → ตัด FG 5,000 เป็น fg_dispatch');
-- อนุมัติใบของตัวเองไม่ได้ · ไม่อนุมัติต้องมีเหตุผล
create temporary table own_note as
  select (public.create_delivery_note(test.customer(), jsonb_build_array(jsonb_build_object('lot_id', test.fg_lot(2), 'base_units', 900)))).id as id;
grant select on own_note to authenticated;
select test.expect_error($$select public.decide_delivery_release((select id from own_note), true)$$, '42501', 'อนุมัติใบของตัวเองไม่ได้');
select test.as_user('01');
select test.expect_error($$select public.decide_delivery_release((select id from own_note), false)$$, '23514', 'ไม่อนุมัติต้องมีเหตุผล');
select public.decide_delivery_release((select id from own_note), false, 'รอลูกค้ายืนยันวันส่ง');
select test.assert(test.note_status((select id from own_note)) = 'cancelled' and test.fg_quantity(test.fg_lot(2)) = 7890,
  'ไม่อนุมัติ → ยกเลิก ไม่ตัด FG');

select test.as_user('08');
select test.expect_error($$select public.record_delivery_dispatch((select id from first_note), null)$$, '23514', 'ออกรถต้องมีรูป');
select public.record_delivery_dispatch((select id from first_note), array['general/delivery_dispatch/2026-12/d1.jpg'], 'สมปอง');
select test.expect_error($$select public.record_delivery_arrival((select id from first_note), ' ', array['general/x.jpg'])$$, '23514', 'ถึงแล้วต้องมีชื่อผู้รับ');
select public.record_delivery_arrival((select id from first_note), 'คุณมานี', array['general/delivery_arrival/2026-12/a1.jpg'], 'รับครบ');
select test.assert(
  test.note_status((select id from first_note)) = 'delivered'
    and (select receiver_name from public.delivery_notes where id = (select id from first_note)) = 'คุณมานี'
    and (select count(*) from public.attachments where entity_id = (select id from first_note)) = 2
    and (select shipped_base_units from public.v_customer_po_item_progress where customer_po_item_id = test.po_item()) = 5000,
  'ออกรถ (รูป) → ถึงแล้ว (ผู้รับ + รูป) · PO ลูกค้า "ส่งแล้ว 5,000"');

-- ใบที่ 2 (ส่งบางส่วนจาก Lot 2) สำหรับเทสต์เกินกำหนด
create temporary table second_note as
  select (public.create_delivery_note(test.customer(), jsonb_build_array(jsonb_build_object('lot_id', test.fg_lot(2), 'base_units', 1000)), test.customer_po())).id as id;
grant select on second_note to authenticated;
select test.as_user('07');
select test.expect_error($$select public.cancel_delivery_note((select id from second_note), 'x')$$, '42501', 'คนอื่นยกเลิกใบส่งของไม่ได้');
select test.as_user('0a');
select public.decide_delivery_release((select id from second_note), true);

-- ---------------------------------------------------------------------
-- การเงิน
-- ---------------------------------------------------------------------
select test.as_user('08');
select test.assert(
  (select count(*) from public.customer_po_item_prices) = 0 and (select count(*) from public.v_billing_notes) = 0
    and (select count(*) from public.v_unbilled_delivery_notes) = 0
    and not exists (select 1 from information_schema.columns where table_name = 'v_delivery_notes' and column_name like '%price%'),
  'ฝ่ายแพ็คไม่เห็นราคา/ใบวางบิล · ใบส่งของไม่มีราคา');
select test.expect_error($$select public.set_customer_po_item_price(test.po_item(), 4.5)$$, '42501', 'แพ็คใส่ราคาไม่ได้');
select test.as_user('0a');
select test.expect_error($$select public.create_billing_note(test.customer(), array[(select id from first_note)])$$, '42501', 'ผู้จัดการโรงงานวางบิลไม่ได้');
select test.as_user('0c');
select test.assert((select count(*) from public.v_unbilled_delivery_notes where customer_id = test.customer()) = 2,
  'การเงินเห็นใบส่งของรอวางบิล 2 ใบ');
select test.expect_error($$select public.create_billing_note(test.customer(), array[(select id from first_note)])$$, '23514', 'ยังไม่มีราคา → วางบิลไม่ได้');
select test.expect_error($$select public.create_billing_note(test.customer(), array[(select id from first_note)], 10)$$, '23514', 'VAT ต้อง 7 หรือ 0');
select public.set_customer_po_item_price(test.po_item(), 4.5);
create temporary table first_bill as
  select (public.create_billing_note(test.customer(), array[(select id from first_note)], 7, current_date, '{}', 'วางบิลรอบแรก')).id as id;
grant select on first_bill to authenticated;
select test.assert(
  (select subtotal || '|' || vat_amount || '|' || total_amount from public.billing_notes where id = (select id from first_bill))
      = '22500.00|1575.00|24075.00'
    and (select due_date - billed_on from public.billing_notes where id = (select id from first_bill)) = 30
    and (select document_number from public.billing_notes where id = (select id from first_bill)) like 'BN-____-____'
    and (select payment_state from public.v_billing_notes where id = (select id from first_bill)) = 'billed'
    and (select is_billed from public.v_delivery_notes where id = (select id from first_note)),
  'ใบวางบิล: 5,000 × 4.50 = 22,500 + VAT 7% 1,575 = 24,075 · ครบกำหนด +30 วัน (เครดิตลูกค้า)');
select test.expect_error($$select public.create_billing_note(test.customer(), array[(select id from first_note)])$$, '23514', 'วางบิลใบส่งของซ้ำไม่ได้');
select test.expect_error($$select public.record_billing_payment((select id from first_bill), current_date, 30000, 'transfer')$$, '23514',
  'รับเงินเกินยอดคงเหลือไม่ได้ (ชุด 12 รับหลายงวด)');
select public.record_billing_payment((select id from first_bill), current_date, 24075, 'transfer');
select test.assert(
  (select status from public.billing_notes where id = (select id from first_bill)) = 'paid'
    and (select paid_recorded_by from public.billing_notes where id = (select id from first_bill)) = '00000000-0000-0000-0000-00000000000c',
  'รับเงินแล้ว (วันที่ ยอด วิธี ผู้บันทึก)');
select test.expect_error($$select public.cancel_billing_note((select id from first_bill), 'ผิด')$$, '23514', 'รับเงินแล้วยกเลิกไม่ได้');
-- ใบที่ 2 ไม่ผูกราคา PO? ผูก PO แล้ว → ราคา 4.50 · วางบิลย้อนหลัง 40 วัน → เกินกำหนด
create temporary table second_bill as
  select (public.create_billing_note(test.customer(), array[(select id from second_note)], 0, current_date - 40)).id as id;
grant select on second_bill to authenticated;
select test.assert(
  (select payment_state from public.v_billing_notes where id = (select id from second_bill)) = 'overdue'
    and (select total_amount from public.billing_notes where id = (select id from second_bill)) = 4500
    and (select days_until_due from public.v_billing_notes where id = (select id from second_bill)) = -10,
  'VAT 0% · วางบิล 40 วันก่อน เครดิต 30 → เกินกำหนด 10 วัน');
select public.cancel_billing_note((select id from second_bill), 'ออกใบผิดลูกค้าแจ้ง');
select test.assert(
  (select count(*) from public.v_unbilled_delivery_notes where delivery_note_id = (select id from second_note)) = 1,
  'ยกเลิกใบวางบิล → ใบส่งของกลับไปรอวางบิล');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.delivery_notes$$, '42501', 'anon อ่านใบส่งของไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
