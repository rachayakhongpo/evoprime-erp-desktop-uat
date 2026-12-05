-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 3: บันทึกสูตร BOM ทั้งชุด (แก้ทับ/เวอร์ชันใหม่ · Loss) · คำขอเลื่อนแผน
-- รันผ่าน: npm run test:db (ต่อจาก 10 และ 20 — ใช้ผู้ใช้/SKU/BOM/ใบสั่งผลิตที่สร้างไว้)
--   ผู้ใช้: ...01 ผู้บริหาร · ...03 จัดซื้อ · ...04 คลัง · ...06 วางแผน · ...07 ผลิต
--   SKU-TEST-01: BOM v2 active และถูกใช้แล้ว (ใบสั่งผลิต MO-0001..0004 ชี้ v2)
-- ตัวเลขตัวอย่าง: Batch 200 kg · ซองละ 10 g → 20,000 ซอง · M-0001 75% = 150 kg + Loss 2% → เบิก 153 kg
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

-- สูตรตัวอย่าง (jsonb) สำหรับ save_bom_formula
create function test.formula_items(raw_a_quantity numeric) returns jsonb language sql as $$
  select jsonb_build_array(
    jsonb_build_object('material_id', (select id from public.materials where code = 'M-0001'),
      'usage_basis', 'per_batch', 'quantity', raw_a_quantity, 'percentage', 75, 'sort_order', 10),
    jsonb_build_object('material_id', (select id from public.materials where code = 'M-0002'),
      'usage_basis', 'per_batch', 'quantity', 50, 'percentage', 25, 'sort_order', 20),
    jsonb_build_object('material_id', (select id from public.materials where code = 'M-0003'),
      'usage_basis', 'per_packaging_level', 'packaging_level', 1, 'quantity', 1, 'sort_order', 30)
  )
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---------------------------------------------------------------------
-- BOM ที่ถูกใช้แล้ว แก้ตรง ๆ ไม่ได้
-- ---------------------------------------------------------------------
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';  -- ผู้บริหาร

select test.assert(
  (select public.is_bom_in_use(id) from public.boms where version = 2), 'BOM v2 ถูกใช้แล้ว (มีใบสั่งผลิต)');
select test.expect_error(
  $$update public.bom_items set quantity = 99 where bom_id = (select id from public.boms where version = 2)$$,
  '23514', 'แก้รายการใน BOM ที่ถูกใช้แล้วไม่ได้');
select test.expect_error(
  $$update public.boms set batch_size = 99 where version = 2$$, '23514', 'แก้ขนาด Batch ของ BOM ที่ถูกใช้แล้วไม่ได้');

-- ---------------------------------------------------------------------
-- บันทึกสูตรทั้งชุด: แก้ v2 (ถูกใช้แล้ว) → สร้าง v3 และเปิดใช้อัตโนมัติ
-- ---------------------------------------------------------------------
select public.save_bom_formula(
  (select id from public.skus where code = 'SKU-TEST-01'),
  (select id from public.boms where version = 2),
  200, 10, 2, test.formula_items(150));

select test.assert(
  (select string_agg(version || ':' || status, ',' order by version) from public.boms
   where sku_id = (select id from public.skus where code = 'SKU-TEST-01')) = '1:archived,2:archived,3:active',
  'เคยใช้แล้ว → สร้าง v3 เปิดใช้ v2 ถูกเก็บ');
select test.assert(
  (select output_base_units_per_batch || '|' || loss_allowance_percent || '|' || unit_weight_grams
   from public.boms where version = 3) = '20000|2.00|10.0000',
  'ได้ต่อ Batch = 200 kg ÷ 10 g = 20,000 ซอง · Loss 2%');
select test.assert(
  (select count(*) from public.production_orders where bom_id = (select id from public.boms where version = 2)) = 4,
  'ใบสั่งผลิตเก่ายังชี้ v2 (ย้อนรอยได้)');
select test.assert(
  (select issue_quantity_per_batch from public.v_bom_item_quantities
   where bom_id = (select id from public.boms where version = 3) and material_code = 'M-0001') = 153,
  'เบิก M-0001 = 150 kg + 2% = 153 kg');
select test.assert(
  (select issue_quantity_per_batch from public.v_bom_item_quantities
   where bom_id = (select id from public.boms where version = 3) and material_code = 'M-0003') = 20000,
  'บรรจุภัณฑ์ไม่บวก Loss: ซองฟอยล์ 1 ใบ/ซอง × 20,000 ซอง');
select test.assert(
  (select count(*) from public.v_bom_items where bom_id = (select id from public.boms where version = 3)
     and formula_percentage is not null) = 2,
  'ผู้บริหารเห็น % สูตร 2 รายการ');

-- แก้ v3 อีกครั้ง (ยังไม่เคยใช้) → แก้ทับ ไม่สร้างเวอร์ชันใหม่
select public.save_bom_formula(
  (select id from public.skus where code = 'SKU-TEST-01'),
  (select id from public.boms where version = 3),
  200, 10, 2, test.formula_items(140));
select test.assert(
  (select max(version) from public.boms) = 3
    and (select count(*) from public.bom_items where bom_id = (select id from public.boms where version = 3)) = 3
    and (select quantity from public.v_bom_items where bom_id = (select id from public.boms where version = 3)
         and material_code = 'M-0001') = 140,
  'ยังไม่เคยใช้ → แก้ทับ v3 (รายการถูกแทนที่ ไม่ซ้ำ)');

select test.expect_error(
  $$select public.save_bom_formula((select id from public.skus where code = 'SKU-TEST-01'), null, 200, 10, 2,
    '[{"material_id":"00000000-0000-0000-0000-000000000000","usage_basis":"per_packaging_level","packaging_level":1,"quantity":1}]'::jsonb)$$,
  '23514', 'สูตรต้องมีวัตถุดิบอย่างน้อย 1 รายการ');
select test.expect_error(
  $$select public.save_bom_formula((select id from public.skus where code = 'SKU-TEST-01'), null, 200, 0, 2, test.formula_items(150))$$,
  '23514', 'ต้องมีน้ำหนักต่อหน่วย');
-- % รวมต้อง = 100 (แบบระบบเดิม): 75 + 23 = 98 → บันทึกไม่ได้ · วัตถุดิบไม่มี % → บันทึกไม่ได้
select test.expect_error(
  $$select public.save_bom_formula((select id from public.skus where code = 'SKU-TEST-01'), null, 200, 10, 2,
    jsonb_set(test.formula_items(150), '{1,percentage}', '23'))$$,
  '23514', '% รวม 98 บันทึกไม่ได้');
select test.expect_error(
  $$select public.save_bom_formula((select id from public.skus where code = 'SKU-TEST-01'), null, 200, 10, 2,
    test.formula_items(150) #- '{1,percentage}')$$,
  '23514', 'วัตถุดิบต้องมี %');

-- ความลับสูตรยังเหมือนเดิม: ฝ่ายผลิตไม่เห็น % ของ v3 · วางแผนบันทึกสูตรไม่ได้
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';  -- ผลิต
select test.assert(
  (select count(*) from public.v_bom_items where bom_id = (select id from public.boms where version = 3)
     and formula_percentage is not null) = 0
    and (select count(*) from public.v_bom_items where bom_id = (select id from public.boms where version = 3)) = 3,
  'ฝ่ายผลิตเห็นรายการ (Code+ปริมาณ) แต่ไม่เห็น %');
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';  -- วางแผน
select test.expect_error(
  $$select public.save_bom_formula((select id from public.skus where code = 'SKU-TEST-01'), null, 200, 10, 2, test.formula_items(150))$$,
  '42501', 'วางแผนแก้สูตรไม่ได้');

-- จองด้วย v3 → ยอดกันไว้รวม Loss · v3 กลายเป็น "ถูกใช้แล้ว"
insert into public.material_reservations (reservation_round, sku_id, bom_id, planned_batch_count)
select 9, sku_id, id, 2 from public.boms where version = 3;
select test.assert(
  (select required_quantity from public.v_reservation_material_requirements
   where reservation_round = 9 and material_code = 'M-0001') = 285.6,
  'จอง 2 Batch × (140 kg + 2%) = 285.6 kg');
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';  -- ผู้บริหาร
select public.save_bom_formula(
  (select id from public.skus where code = 'SKU-TEST-01'),
  (select id from public.boms where version = 3),
  200, 10, 2, test.formula_items(150));
select test.assert(
  (select string_agg(version || ':' || status, ',' order by version) from public.boms) = '1:archived,2:archived,3:archived,4:active',
  'v3 ถูกจองแล้ว → บันทึกได้ v4');

-- ---------------------------------------------------------------------
-- คำขอเลื่อนแผน (MO-0003: เบิก-ชั่ง done · ผสม · บรรจุ)
-- ---------------------------------------------------------------------
create temporary table original_plan as
select activity.id, activity.activity_type, activity.planned_start
from public.plan_activities as activity
join public.production_orders as production_order on production_order.id = activity.production_order_id
where production_order.document_number = test.document_number('MO', 3);
grant select on original_plan to authenticated;

set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000007';  -- ผลิต ขอเลื่อน
insert into public.plan_reschedule_requests (production_order_id, from_activity_id, shift_days, reason, status)
select production_order_id, id, 2, 'เครื่องผสม L1 ซ่อม', 'approved'
from public.plan_activities
where activity_type = 'mixing'
  and production_order_id = (select id from public.production_orders where document_number = test.document_number('MO', 3));
select test.assert(
  (select status from public.plan_reschedule_requests) = 'pending', 'คำขอใหม่เริ่มที่ "รอตัดสิน" เสมอ');
select test.assert(
  (select requester_name || '|' || sku_name || '|' || from_activity_type from public.v_reschedule_requests)
    = 'ทดสอบ production|คอลลาเจนผสมวิตามินซี ซอง 3.33 g|mixing',
  'view มีชื่อผู้ขอ สินค้า และขั้นที่ขอ');
select test.expect_error(
  $$select public.decide_reschedule_request(id, true) from public.plan_reschedule_requests$$,
  '42501', 'ฝ่ายผลิตอนุมัติเองไม่ได้');
select test.expect_error(
  $$insert into public.plan_reschedule_requests (production_order_id, shift_days, reason)
    select id, 0, 'ทดสอบ' from public.production_orders limit 1$$,
  '23514', 'เลื่อน 0 วันไม่ได้');
select test.expect_error(
  format($$insert into public.plan_reschedule_requests (production_order_id, from_activity_id, shift_days, reason)
           select (select id from public.production_orders where document_number = %L), id, 1, 'ผิดใบ'
           from public.plan_activities where production_order_id = (select id from public.production_orders where document_number = %L) limit 1$$,
         test.document_number('MO', 3), test.document_number('MO', 1)),
  '23514', 'ขั้นต้องเป็นของใบสั่งผลิตเดียวกัน');

set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000006';  -- วางแผน
select test.expect_error(
  $$insert into public.plan_reschedule_requests (production_order_id, shift_days, reason)
    select id, 1, 'วางแผนขอเอง' from public.production_orders limit 1$$,
  '42501', 'วางแผนไม่ต้องขอ (เลื่อนเองได้) — insert ไม่ได้');

select public.decide_reschedule_request(id, true, 'โอเค', 'Mozilla/5.0 (iPad) ทดสอบ') from public.plan_reschedule_requests;
select test.assert(
  (select status || '|' || shifted_activity_count || '|' || decision_device from public.plan_reschedule_requests)
    = 'approved|2|Mozilla/5.0 (iPad) ทดสอบ'
    and (select decided_by from public.plan_reschedule_requests) = '00000000-0000-0000-0000-000000000006',
  'อนุมัติ: บันทึกผู้ตัดสิน อุปกรณ์ และเลื่อน 2 การ์ด');
select test.assert(
  (select bool_and(case when original.activity_type = 'dispense_weigh'
                        then activity.planned_start = original.planned_start
                        else activity.planned_start = original.planned_start + interval '2 days' end)
   from original_plan as original join public.plan_activities as activity on activity.id = original.id),
  'ผสม+บรรจุ เลื่อน +2 วัน · เบิก-ชั่งที่เสร็จแล้วไม่ขยับ');
select test.assert(
  exists (select 1 from public.production_order_events where note like 'อนุมัติขอเลื่อนแผน 2 วัน (เลื่อน 2 การ์ด)%'),
  'ลงไทม์ไลน์ใบสั่งผลิต');
select test.expect_error(
  $$select public.decide_reschedule_request(id, false) from public.plan_reschedule_requests$$,
  '23514', 'ตัดสินซ้ำไม่ได้');

-- ไม่อนุมัติ: ไม่เลื่อนอะไร
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000004';  -- คลัง ขอ
insert into public.plan_reschedule_requests (production_order_id, shift_days, reason)
select id, 3, 'ของเข้าช้า' from public.production_orders where document_number = test.document_number('MO', 3);
set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';  -- ผู้บริหาร
create temporary table before_reject as select id, planned_start from public.plan_activities;
select public.decide_reschedule_request(id, false, 'ใช้แผนเดิม') from public.plan_reschedule_requests where status = 'pending';
select test.assert(
  (select status from public.plan_reschedule_requests where reason = 'ของเข้าช้า') = 'rejected'
    and not exists (select 1 from before_reject as before_row join public.plan_activities as activity using (id)
                    where activity.planned_start <> before_row.planned_start),
  'ไม่อนุมัติ: การ์ดไม่ขยับ');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.plan_reschedule_requests$$, '42501', 'anon อ่านคำขอไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
