-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 4: ขอซื้อ → ใบสั่งซื้อ → อนุมัติ → นัดของเข้า
-- รันผ่าน: npm run test:db (ต่อจาก 10-30 — ใช้ผู้ใช้/สาร/Supplier/แผนจองที่สร้างไว้)
--   ผู้ใช้: ...01 ผู้บริหาร · ...03 จัดซื้อ · ...04 คลัง · ...06 วางแผน · ...07 ผลิต
-- ตัวเลข (mockup 04): M-0001 150 kg × 180 = 27,000 · M-0002 120 kg × 42 = 5,040 · รวม 32,040 · VAT 7% 2,242.80 · 34,282.80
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

create function test.document_number(prefix text, running_number integer) returns text language sql as $$
  select prefix || '-' || (extract(year from now() at time zone 'Asia/Bangkok')::integer)
    || '-' || lpad(running_number::text, 4, '0')
$$;

create function test.material(code text) returns uuid language sql as $$
  select id from public.materials where materials.code = material.code
$$;

create function test.shortage(code text) returns numeric language sql as $$
  select shortage_quantity from public.v_material_shortages where material_code = code
$$;

create function test.order_items(first_price numeric) returns jsonb language sql as $$
  select jsonb_build_array(
    jsonb_build_object('material_id', test.material('M-0001'), 'quantity', 150, 'unit_price', first_price),
    jsonb_build_object('material_id', test.material('M-0002'), 'quantity', 120, 'unit_price', 42)
  )
$$;
grant execute on all functions in schema test to authenticated, anon;

create temporary table baseline as select test.shortage('M-0001') as shortage;
grant select on baseline to authenticated;

-- ---------------------------------------------------------------------
-- ใบขอซื้อ
-- ---------------------------------------------------------------------
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';  -- วางแผน
select test.assert((select shortage from baseline) > 100, 'มีสารขาดจากแผนจอง/ใบสั่งผลิต (> 100 kg)');

select public.create_purchase_request(
  jsonb_build_array(jsonb_build_object('material_id', test.material('M-0001'), 'quantity', 100)),
  current_date + 7, 'reservation_shortage');
select test.assert(
  (select document_number || '|' || status || '|' || source from public.purchase_requests)
    = test.document_number('PR', 1) || '|open|reservation_shortage',
  'ใบขอซื้อ PR-ปีพ.ศ.-0001 สร้างจากสารที่ขาด');
select test.assert(
  test.shortage('M-0001') = (select shortage from baseline) - 100, 'ขอซื้อแล้ว 100 → สารขาดลดลง 100');

set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';  -- ผลิต
select test.expect_error(
  $$select public.create_purchase_request(jsonb_build_array(jsonb_build_object('material_id', test.material('M-0001'), 'quantity', 1)))$$,
  '42501', 'ฝ่ายผลิตขอซื้อไม่ได้');
select test.expect_error(
  $$insert into public.purchase_requests (source) values ('manual')$$, '42501', 'เขียนตารางตรงไม่ได้ (ต้องผ่านฟังก์ชัน)');

-- ---------------------------------------------------------------------
-- ใบสั่งซื้อ (จัดซื้อ)
-- ---------------------------------------------------------------------
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';  -- จัดซื้อ
select public.save_purchase_order(
  null, (select id from public.suppliers limit 1), test.order_items(180), current_date + 5, 7,
  (select id from public.purchase_requests));
select test.assert(
  (select document_number || '|' || status from public.purchase_orders) = test.document_number('PO', 1) || '|draft'
    and (select status from public.purchase_requests) = 'ordered',
  'PO-ปีพ.ศ.-0001 เป็นร่าง · ใบขอซื้อเปลี่ยนเป็น "ทำ PO แล้ว"');
select test.assert(
  (select array[subtotal, vat_amount, total_amount] from public.v_purchase_orders) = array[32040, 2242.80, 34282.80]::numeric[],
  'ยอด 32,040 + VAT 2,242.80 = 34,282.80');
select test.assert(
  test.shortage('M-0001') = (select shortage from baseline) - 150, 'สั่งซื้อ 150 (ใบขอซื้อทำ PO แล้วไม่นับซ้ำ) → ขาดลด 150');

-- วางแผนเห็น PO แต่ไม่เห็นราคา · ฝ่ายผลิตไม่เห็นชื่อ Supplier
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';  -- วางแผน
select test.assert(
  (select count(*) from public.purchase_order_item_prices) = 0
    and (select subtotal from public.v_purchase_orders) is null
    and (select count(*) from public.purchase_order_items) = 2,
  'วางแผนเห็นรายการ (Code/จำนวน) แต่ไม่เห็นราคา');
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';  -- ผลิต
select test.assert(
  (select supplier_name from public.v_purchase_orders) is null and (select count(*) from public.v_purchase_orders) = 1,
  'ฝ่ายผลิตไม่เห็นชื่อ Supplier');
select test.expect_error(
  $$select public.save_purchase_order(null, (select id from public.purchase_orders limit 1), '[]'::jsonb)$$,
  '42501', 'ฝ่ายผลิตทำ PO ไม่ได้');

-- ส่งขออนุมัติ → แก้ไม่ได้
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';  -- จัดซื้อ
select public.submit_purchase_order(id) from public.purchase_orders;
select test.expect_error(
  $$select public.save_purchase_order((select id from public.purchase_orders), (select id from public.suppliers limit 1), test.order_items(1))$$,
  '23514', 'รออนุมัติแล้วแก้ไม่ได้');
select test.expect_error(
  $$select public.decide_purchase_order(id, true) from public.purchase_orders$$, '42501', 'จัดซื้ออนุมัติเองไม่ได้');

-- ---------------------------------------------------------------------
-- อนุมัติ (ผู้บริหาร)
-- ---------------------------------------------------------------------
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';  -- ผู้บริหาร
select test.expect_error(
  $$select public.decide_purchase_order(id, false, '  ') from public.purchase_orders$$, '23514', 'ตีกลับต้องมีเหตุผล');
select public.decide_purchase_order(id, false, 'ต่อรองราคา M-0001 อีกครั้ง', 'iPhone ทดสอบ') from public.purchase_orders;
select test.assert(
  (select status || '|' || returned_reason from public.purchase_orders) = 'draft|ต่อรองราคา M-0001 อีกครั้ง'
    and exists (select 1 from public.purchase_order_events where event_type = 'returned' and device = 'iPhone ทดสอบ'),
  'ตีกลับ → กลับเป็นร่าง พร้อมเหตุผลและอุปกรณ์');

set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';  -- จัดซื้อ แก้ราคาแล้วส่งใหม่
select public.save_purchase_order(id, supplier_id, test.order_items(175), required_by, 7, purchase_request_id)
from public.purchase_orders;
select public.submit_purchase_order(id) from public.purchase_orders;

set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';  -- ผู้บริหาร อนุมัติ
select public.decide_purchase_order(id, true, 'โอเค', 'iPad สำนักงาน') from public.purchase_orders;
select test.assert(
  (select status || '|' || approval_device from public.purchase_orders) = 'approved|iPad สำนักงาน'
    and (select approved_by from public.purchase_orders) = '00000000-0000-0000-0000-000000000001',
  'อนุมัติ: บันทึกผู้อนุมัติ เวลา อุปกรณ์');
select test.assert(
  (select unit_price from public.v_material_latest_prices where material_id = test.material('M-0001') and price_type = 'last_purchase') = 175,
  'ราคาซื้อล่าสุด M-0001 = 175 จาก PO ที่อนุมัติ');
select test.expect_error(
  $$select public.decide_purchase_order(id, true) from public.purchase_orders$$, '23514', 'อนุมัติซ้ำไม่ได้');

-- ---------------------------------------------------------------------
-- นัดของเข้า
-- ---------------------------------------------------------------------
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';  -- วางแผน
select test.expect_error(
  $$select public.schedule_purchase_delivery(id, current_date + 3) from public.purchase_orders$$, '42501', 'วางแผนนัดของเข้าไม่ได้');
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000003';  -- จัดซื้อ
select public.schedule_purchase_delivery(id, current_date + 3, time '10:00', 'คลังรับ') from public.purchase_orders;
select test.assert(
  (select material_codes || '|' || purchase_order_number from public.v_material_arrivals)
    = 'M-0001, M-0002|' || test.document_number('PO', 1)
    and (select expected_at from public.v_material_arrivals) = ((current_date + 3) + time '10:00') at time zone 'Asia/Bangkok',
  'การ์ดของเข้า: Code สาร · เลข PO · นัด 10:00 (เวลาไทย)');
select public.schedule_purchase_delivery(purchase_order_id, current_date + 5, time '09:00', 'Supplier เลื่อน', id)
from public.purchase_order_deliveries;
select test.assert(
  (select expected_date from public.purchase_order_deliveries) = current_date + 5
    and exists (select 1 from public.purchase_order_events where event_type = 'delivery_rescheduled' and note like 'เลื่อนนัด % → %Supplier เลื่อน'),
  'เลื่อนนัด → บันทึกวันเดิม → วันใหม่');

-- PO ร่างนัดของเข้าไม่ได้ · ยกเลิกต้องมีเหตุผล
select public.save_purchase_order(null, (select id from public.suppliers limit 1), test.order_items(10));
select test.expect_error(
  format($$select public.schedule_purchase_delivery(id, current_date) from public.purchase_orders where document_number = %L$$, test.document_number('PO', 2)),
  '23514', 'PO ที่ยังไม่อนุมัติ นัดของเข้าไม่ได้');
select test.expect_error(
  format($$select public.cancel_purchase_order(id, '') from public.purchase_orders where document_number = %L$$, test.document_number('PO', 2)),
  '23514', 'ยกเลิก PO ต้องมีเหตุผล');
select public.cancel_purchase_order(id, 'สั่งซ้ำ') from public.purchase_orders where document_number = test.document_number('PO', 2);
select test.assert(
  test.shortage('M-0001') = (select shortage from baseline) - 150, 'PO ที่ยกเลิกไม่นับเป็นยอดสั่งซื้อ');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.purchase_orders$$, '42501', 'anon อ่าน PO ไม่ได้');
select test.expect_error($$select count(*) from public.v_material_arrivals$$, '42501', 'anon อ่านนัดของเข้าไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
