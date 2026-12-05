-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 2: เลขเอกสาร · PO ลูกค้า · ใบสั่งผลิต · ตารางงานรวม · แผนจองสาร
-- รันผ่าน: npm run test:db (ต่อจาก 10-formula-secrecy.test.sql — ใช้ผู้ใช้/SKU/BOM ที่ไฟล์นั้นสร้างไว้)
--   ผู้ใช้: ...01 ผู้บริหาร · ...06 วางแผน · ...07 ผลิต · ...0a ผู้จัดการโรงงาน
--   SKU-TEST-01: 1 ลัง = 30 กล่อง × 30 ซอง = 900 ซอง · BOM v1 archived · BOM v2 active (M-0001 30 kg/Batch, 9,000 ซอง/Batch)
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

-- คำสั่งที่ "ต้องล้ม" ด้วยรหัส error ที่กำหนด (รันด้วยสิทธิ์ของผู้เรียก)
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

-- เลขเอกสารที่คาด เช่น test.document_number('MO', 1) → 'MO-2569-0001' (ปี พ.ศ. ตามเวลาไทย)
create function test.document_number(prefix text, running_number integer) returns text language sql as $$
  select prefix || '-' || (extract(year from now() at time zone 'Asia/Bangkok')::integer)
    || '-' || lpad(running_number::text, 4, '0')
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---------------------------------------------------------------------
-- PO ลูกค้า (วางแผน)
-- ---------------------------------------------------------------------
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';  -- วางแผน

insert into public.customer_purchase_orders (document_number, customer_id, customer_reference, requested_delivery_date)
select 'CPO-ปลอม', id, 'PO-ลูกค้า-778', current_date + 30 from public.customers;

select test.assert(
  (select document_number from public.customer_purchase_orders) = test.document_number('CPO', 1),
  'เลข PO ลูกค้าภายในออกให้อัตโนมัติ CPO-ปีพ.ศ.-0001 (ไม่ใช้ค่าที่ส่งมา)');
select test.expect_error(
  $$update public.customer_purchase_orders set document_number = 'CPO-0000-0001'$$,
  '23514', 'ห้ามแก้เลขเอกสาร');

-- 50 ลัง × 900 ซอง = 45,000 ซอง · ส่ง ordered_base_units ปลอมมา ระบบคำนวณใหม่
insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units)
select po.id, sku.id, 50, 3, 1
from public.customer_purchase_orders as po, public.skus as sku where sku.code = 'SKU-TEST-01';
select test.assert(
  (select ordered_base_units from public.customer_po_items) = 45000,
  '50 ลัง = 45,000 ซอง (คำนวณจากหน่วยบรรจุ)');

-- SKU ที่ยังไม่ตั้งหน่วยบรรจุ → สั่งเป็นลังไม่ได้
insert into public.skus (code, name) values ('SKU-TEST-02', 'สินค้าทดสอบ ยังไม่ตั้งหน่วยบรรจุ');
select test.expect_error(
  $$insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units)
    select po.id, sku.id, 1, 3, 1 from public.customer_purchase_orders po, public.skus sku where sku.code = 'SKU-TEST-02'$$,
  '23514', 'SKU ไม่มีหน่วยบรรจุชั้น 3');

-- ---------------------------------------------------------------------
-- ใบสั่งผลิต
-- ---------------------------------------------------------------------
-- ผูก PO: ลูกค้ามาจาก PO เอง · ส่งสถานะมาเป็น ready ก็เริ่มที่ร่าง
insert into public.production_orders (customer_po_item_id, sku_id, bom_id, planned_batch_count, due_date, status)
select item.id, item.sku_id, bom.id, 3, current_date + 20, 'ready_to_produce'
from public.customer_po_items as item
join public.boms as bom on bom.sku_id = item.sku_id and bom.status = 'active';

select test.assert(
  (select document_number from public.production_orders) = test.document_number('MO', 1),
  'เลขใบสั่งผลิต MO-ปีพ.ศ.-0001');
select test.assert(
  (select status from public.production_orders) = 'draft', 'ใบสั่งผลิตใหม่เริ่มที่ร่างเสมอ');
select test.assert(
  (select customer_id from public.production_orders) = (select id from public.customers),
  'ลูกค้าเติมจาก PO อัตโนมัติ');
select test.assert(
  (select planned_base_units from public.v_production_orders) = 27000
    and (select customer_po_number from public.v_production_orders) = test.document_number('CPO', 1),
  'จำนวนตามทฤษฎี 3 Batch × 9,000 = 27,000 ซอง');
select test.assert(
  (select remaining_base_units from public.v_customer_po_item_progress) = 18000,
  'PO 45,000 − วางแผนแล้ว 27,000 = เหลือ 18,000 ซอง');
select test.assert(
  (select string_agg(event_type || ':' || to_status, ',') from public.production_order_events) = 'created:draft',
  'ไทม์ไลน์บันทึกการสร้าง');

-- BOM ที่ archived แล้ว / BOM ของ SKU อื่น → ไม่ได้
select test.expect_error(
  $$insert into public.production_orders (sku_id, bom_id, planned_batch_count)
    select bom.sku_id, bom.id, 1 from public.boms bom where bom.status = 'archived'$$,
  '23514', 'ใช้ BOM archived ไม่ได้');
select test.expect_error(
  $$insert into public.production_orders (sku_id, bom_id, planned_batch_count)
    select sku.id, bom.id, 1 from public.skus sku, public.boms bom
    where sku.code = 'SKU-TEST-02' and bom.status = 'active'$$,
  '23514', 'BOM ต้องเป็นของ SKU เดียวกัน');

-- แก้สถานะตรง ๆ ไม่ได้ (ถอนสิทธิ์ระดับคอลัมน์) ต้องผ่านฟังก์ชัน
select test.expect_error(
  $$update public.production_orders set status = 'packed'$$, '42501', 'แก้ status ตรงไม่ได้');

-- เปลี่ยนสถานะตามลำดับ
select public.change_production_order_status(id, 'ready_to_produce') from public.production_orders;
select test.expect_error(
  $$select public.change_production_order_status(id, 'packed') from public.production_orders$$,
  '23514', 'ข้ามจากพร้อมผลิตไปแพ็คแล้วไม่ได้');
select public.change_production_order_status(id, 'in_production', 'เริ่มผสมห้อง L1') from public.production_orders;
select test.assert(
  (select string_agg(coalesce(from_status, '-') || '>' || to_status, ',' order by created_at)
   from public.production_order_events) = '->draft,draft>ready_to_produce,ready_to_produce>in_production',
  'ไทม์ไลน์บันทึกสถานะก่อน/หลังทุกครั้ง');
select test.expect_error(
  $$update public.production_orders set planned_batch_count = 5$$,
  '23514', 'กำลังผลิตแล้วแก้จำนวน Batch ไม่ได้');

-- ใบที่ 2 (ผลิตเก็บ ไม่ผูกลูกค้า) สำหรับทดสอบยกเลิก
insert into public.production_orders (sku_id, bom_id, planned_batch_count)
select sku_id, id, 1 from public.boms where status = 'active';
select test.assert(
  (select is_make_to_stock from public.v_production_orders where document_number = test.document_number('MO', 2)),
  'ไม่ผูกลูกค้า = ผลิตเก็บ');

-- วางแผนยกเลิกไม่ได้
select test.expect_error(
  format($$select public.change_production_order_status(id, 'cancelled', 'ลองยกเลิก') from public.production_orders where document_number = %L$$,
         test.document_number('MO', 2)),
  '42501', 'วางแผนยกเลิกใบสั่งผลิตไม่ได้');

-- ฝ่ายผลิตเปลี่ยนสถานะไม่ได้ (เฟส 1) แต่เพิ่มหมายเหตุในไทม์ไลน์ได้
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';  -- ผลิต
select test.expect_error(
  $$select public.change_production_order_status(id, 'awaiting_packing') from public.production_orders where status = 'in_production'$$,
  '42501', 'ฝ่ายผลิตเปลี่ยนสถานะไม่ได้ในเฟส 1');
insert into public.production_order_events (production_order_id, event_type, note)
select id, 'note', 'เครื่องผสมเสียง ดังผิดปกติ' from public.production_orders where status = 'in_production';
select test.expect_error(
  $$insert into public.production_order_events (production_order_id, event_type, to_status, note)
    select id, 'note', 'packed', 'ปลอม' from public.production_orders where status = 'in_production'$$,
  '23514', 'หมายเหตุใส่สถานะปลอมไม่ได้');
select test.expect_error(
  $$insert into public.production_order_events (production_order_id, event_type, to_status)
    select id, 'status_changed', 'packed' from public.production_orders where status = 'in_production'$$,
  '42501', 'พนักงานเพิ่มเหตุการณ์เปลี่ยนสถานะเองไม่ได้');
select test.expect_error(
  $$insert into public.production_orders (sku_id, bom_id, planned_batch_count)
    select sku_id, id, 1 from public.boms where status = 'active'$$,
  '42501', 'ฝ่ายผลิตสร้างใบสั่งผลิตไม่ได้');

-- ผู้จัดการโรงงานยกเลิกได้ (ต้องมีเหตุผล) · ใบที่เริ่มผลิตแล้วยกเลิกไม่ได้
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';  -- ผู้จัดการโรงงาน
select test.expect_error(
  format($$select public.change_production_order_status(id, 'cancelled', '  ') from public.production_orders where document_number = %L$$,
         test.document_number('MO', 2)),
  '23514', 'ยกเลิกต้องมีเหตุผล');
select public.change_production_order_status(id, 'cancelled', 'ลูกค้าเลื่อนออเดอร์')
from public.production_orders where document_number = test.document_number('MO', 2);
select test.assert(
  (select status || '|' || cancel_reason from public.production_orders where document_number = test.document_number('MO', 2))
    = 'cancelled|ลูกค้าเลื่อนออเดอร์',
  'ยกเลิกแล้วพร้อมเหตุผล');
select test.expect_error(
  $$select public.change_production_order_status(id, 'cancelled', 'สาย') from public.production_orders where status = 'in_production'$$,
  '23514', 'เริ่มผลิตแล้วยกเลิกไม่ได้');
select test.expect_error(
  format($$select public.change_production_order_status(id, 'draft') from public.production_orders where document_number = %L$$,
         test.document_number('MO', 2)),
  '23514', 'ยกเลิกแล้วเปลี่ยนสถานะอีกไม่ได้');

-- เลขเอกสาร: หน้าเว็บเรียกออกเลขเองไม่ได้ (กันกดเลขทิ้ง)
select test.expect_error(
  $$select public.next_document_number('production_order')$$, '42501', 'เรียก next_document_number ตรงไม่ได้');

-- ---------------------------------------------------------------------
-- ตารางงานรวม (วางแผน)
-- ---------------------------------------------------------------------
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';  -- วางแผน

-- ใบที่ 3: ร่าง 1 Batch (ใช้ทดสอบเลื่อนแผน + แผนจอง)
insert into public.production_orders (sku_id, bom_id, planned_batch_count, due_date)
select sku_id, id, 1, current_date + 10 from public.boms where status = 'active';

-- L1: MO-0001 08:00-12:00 · MO-0003 11:00-15:00 (ชน) · MO-0003 ห้อง L1 15:00-17:00 (ต่อกันพอดี ไม่ชนกับ 11-15 ของตัวเอง)
insert into public.plan_activities (production_order_id, activity_type, production_room_id, planned_start, planned_end)
select production_order.id, activity.activity_type, room.id,
       date_trunc('day', now()) + activity.start_hour * interval '1 hour',
       date_trunc('day', now()) + activity.end_hour * interval '1 hour'
from (values
  (1, 'mixing', 8, 12),
  (3, 'dispense_weigh', 11, 15),
  (3, 'mixing', 15, 17),
  (3, 'filling', 24 + 8, 24 + 12)
) as activity (order_number, activity_type, start_hour, end_hour)
join public.production_orders as production_order
  on production_order.document_number = test.document_number('MO', activity.order_number)
join public.production_rooms as room on room.code = 'L1';

select test.assert(
  (select count(*) from public.v_room_schedule_conflicts) = 1
    and (select first_production_order_number || '×' || second_production_order_number
         from public.v_room_schedule_conflicts) in (
      test.document_number('MO', 1) || '×' || test.document_number('MO', 3),
      test.document_number('MO', 3) || '×' || test.document_number('MO', 1)),
  'ห้อง L1 ชนกัน 1 คู่ (08-12 กับ 11-15) · 15-17 ต่อกันพอดีไม่นับ');
select test.assert(
  (select count(*) from public.v_master_schedule where planned_start < date_trunc('day', now()) + interval '1 day') = 3,
  'ตารางงานวันนี้มี 3 การ์ด');

-- ขั้นล่าช้า: เลื่อนการ์ดของ MO-0003 ทั้งชุด +1 วัน (การ์ดที่เสร็จแล้วไม่ขยับ)
update public.plan_activities set status = 'done'
where activity_type = 'dispense_weigh';
select test.assert(
  (select public.shift_production_order_activities(id, interval '1 day')
   from public.production_orders where document_number = test.document_number('MO', 3)) = 2,
  'เลื่อนการ์ดที่ยังไม่เสร็จ 2 ใบ');
select test.assert(
  (select planned_start from public.plan_activities where activity_type = 'dispense_weigh')
    = date_trunc('day', now()) + interval '11 hour',
  'การ์ดที่เสร็จแล้วไม่ถูกเลื่อน');
select test.assert(
  (select planned_start from public.plan_activities where activity_type = 'filling')
    = date_trunc('day', now()) + interval '2 day 8 hour',
  'การ์ดบรรจุเลื่อนไป +1 วัน');

select test.expect_error(
  format($$insert into public.plan_activities (production_order_id, activity_type, planned_start, planned_end)
           select id, 'mixing', now(), now() + interval '1 hour' from public.production_orders where document_number = %L$$,
         test.document_number('MO', 2)),
  '23514', 'ใบสั่งผลิตที่ยกเลิกแล้ว ลงแผนไม่ได้');
select test.expect_error(
  $$insert into public.plan_activities (production_order_id, activity_type, planned_start, planned_end)
    select id, 'mixing', now(), now() - interval '1 hour' from public.production_orders limit 1$$,
  '23514', 'เวลาจบต้องหลังเวลาเริ่ม');

-- ห้องที่ปิดใช้งาน
reset role;
update public.production_rooms set is_active = false where code = 'S4';
set role authenticated;
select test.expect_error(
  $$insert into public.plan_activities (production_order_id, activity_type, production_room_id, planned_start, planned_end)
    select po.id, 'mixing', room.id, now(), now() + interval '1 hour'
    from public.production_orders po, public.production_rooms room where room.code = 'S4' limit 1$$,
  '23514', 'ห้องที่ปิดใช้งานลงแผนไม่ได้');

-- ฝ่ายผลิตเห็นตาราง แต่ลง/เลื่อนแผนไม่ได้ (วางแผนเป็นเจ้าของวันที่)
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';  -- ผลิต
select test.assert((select count(*) from public.v_master_schedule) = 4, 'ฝ่ายผลิตเห็นตารางงานรวม');
select test.expect_error(
  $$insert into public.plan_activities (production_order_id, activity_type, planned_start, planned_end)
    select id, 'mixing', now(), now() + interval '1 hour' from public.production_orders limit 1$$,
  '42501', 'ฝ่ายผลิตลงแผนไม่ได้');
select test.assert(
  (select public.shift_production_order_activities(id, interval '1 day')
   from public.production_orders where document_number = test.document_number('MO', 3)) = 0,
  'ฝ่ายผลิตเลื่อนแผนไม่ได้ (RLS กรองเหลือ 0 ใบ)');

-- ---------------------------------------------------------------------
-- แผนจองสาร (วางแผน)
-- BOM v2: M-0001 30 kg/Batch
-- ---------------------------------------------------------------------
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';  -- วางแผน

insert into public.material_reservations (reservation_round, sku_id, bom_id, planned_batch_count, needed_by, status)
select 1, sku_id, id, 2, current_date + 5, 'converted' from public.boms where status = 'active';
select test.assert(
  (select status from public.material_reservations) = 'reserved', 'การจองใหม่เริ่มที่ reserved เสมอ');
select test.assert(
  (select required_quantity from public.v_reservation_material_requirements where material_code = 'M-0001') = 60,
  'จอง 2 Batch × 30 kg = 60 kg');

-- กันไว้แล้ว: จอง 60 + MO-0003 (ร่าง 1 Batch) 30 = 90 kg
-- (MO-0001 กำลังผลิต = เบิกแล้วในเฟส 2 ไม่นับ · MO-0002 ยกเลิก ไม่นับ)
select test.assert(
  (select array[reserved_quantity, production_order_quantity, total_committed_quantity]
   from public.v_material_planning_requirements where material_code = 'M-0001') = array[60, 30, 90]::numeric[],
  'ยอดกันไว้ M-0001 = จอง 60 + ใบสั่งผลิต 30 = 90 kg');
select test.assert(
  (select earliest_needed_by from public.v_material_planning_requirements where material_code = 'M-0001')
    = current_date + 5,
  'วันที่ต้องใช้เร็วที่สุด = วันที่จองต้องใช้');

-- แปลงเป็นใบสั่งผลิต → ยอดย้ายจาก "จอง" ไป "ใบสั่งผลิต" รวมเท่าเดิม
select public.convert_reservation_to_production_order(id) from public.material_reservations;
select test.assert(
  (select status from public.material_reservations) = 'converted'
    and (select planned_batch_count from public.production_orders
         where id = (select converted_production_order_id from public.material_reservations)) = 2
    and (select document_number from public.production_orders
         where id = (select converted_production_order_id from public.material_reservations))
        = test.document_number('MO', 4),
  'แปลงการจองเป็น MO-0004 (2 Batch)');
select test.assert(
  (select array[reserved_quantity, production_order_quantity, total_committed_quantity]
   from public.v_material_planning_requirements where material_code = 'M-0001') = array[0, 90, 90]::numeric[],
  'หลังแปลง: จอง 0 + ใบสั่งผลิต 90 = 90 kg');
select test.expect_error(
  $$update public.material_reservations set planned_batch_count = 9$$,
  '23514', 'การจองที่แปลงแล้วแก้ไม่ได้');
select test.expect_error(
  $$select public.convert_reservation_to_production_order(id) from public.material_reservations$$,
  'P0002', 'แปลงซ้ำไม่ได้');

-- ยกเลิกการจองต้องมีเหตุผล
insert into public.material_reservations (reservation_round, sku_id, bom_id, planned_batch_count)
select 2, sku_id, id, 1 from public.boms where status = 'active';
select test.expect_error(
  $$update public.material_reservations set status = 'cancelled' where reservation_round = 2$$,
  '23514', 'ยกเลิกการจองต้องมีเหตุผล');
update public.material_reservations set status = 'cancelled', cancel_reason = 'ลูกค้ายังไม่ยืนยัน'
where reservation_round = 2;
select test.assert(
  (select reserved_quantity from public.v_material_planning_requirements where material_code = 'M-0001') = 0,
  'การจองที่ยกเลิกไม่นับเป็นยอดกันไว้');

-- ฝ่ายผลิตเห็นยอดสาร (Code + จำนวน) แต่จองไม่ได้
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';  -- ผลิต
select test.assert(
  (select count(*) from public.v_material_planning_requirements) > 0, 'ฝ่ายผลิตเห็นยอดสารที่ถูกกันไว้');
select test.expect_error(
  $$insert into public.material_reservations (reservation_round, sku_id, bom_id, planned_batch_count)
    select 3, sku_id, id, 1 from public.boms where status = 'active'$$,
  '42501', 'ฝ่ายผลิตจองสารไม่ได้');

-- ---------------------------------------------------------------------
-- ไม่ได้ login → ไม่เห็นอะไรเลย
-- ---------------------------------------------------------------------
reset role;
set role anon;
select test.expect_error($$select count(*) from public.production_orders$$, '42501', 'anon อ่านใบสั่งผลิตไม่ได้');
select test.expect_error($$select count(*) from public.v_master_schedule$$, '42501', 'anon อ่านตารางงานไม่ได้');
select test.expect_error($$select count(*) from public.customer_purchase_orders$$, '42501', 'anon อ่าน PO ลูกค้าไม่ได้');
reset role;

-- audit: ผู้ทำถูกบันทึกจาก login จริง
select test.assert(
  (select created_by from public.production_orders where document_number = test.document_number('MO', 1))
    = '00000000-0000-0000-0000-000000000006',
  'created_by ของใบสั่งผลิต = วางแผนที่สร้าง');

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
