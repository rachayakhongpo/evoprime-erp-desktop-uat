-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 8: ผลิต 3 ขั้น ชั่ง → ผสม → บรรจุ + QC ระหว่างผลิต + การชิม + รายงานปัญหา (mockup 07)
-- รันผ่าน: npm run test:db (ต่อจาก 10-70 — ใช้ SKU-TEST-01 + Lot ยกยอดตั้งต้นจาก 60 ที่ผ่าน QC แล้ว)
-- ผู้ใช้: ...04 คลัง · ...05 QC · ...06 วางแผน · ...07 ผลิต · ...0a ผู้จัดการ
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
-- Lot ยกยอดตั้งต้นของเทสต์นี้ (ใบที่หมายเหตุ "เทสต์ผลิต")
create function test.opening_lot(material uuid) returns uuid language sql as $$
  select line.lot_id from public.non_po_receipt_lines as line
  join public.non_po_receipts as receipt on receipt.id = line.receipt_id and receipt.notes = 'เทสต์ผลิต'
  where line.material_id = material
$$;
create function test.the_order() returns uuid language sql as $$
  select id from public.production_orders where notes = 'เทสต์ผลิต 3 ขั้น'
$$;
create function test.batch(batch_index integer) returns uuid language sql as $$
  select id from public.production_batches where production_order_id = test.the_order() and production_batches.batch_index = batch.batch_index
$$;
create function test.step(batch_index integer, step_type text) returns uuid language sql as $$
  select id from public.batch_steps where batch_id = test.batch(batch_index) and batch_steps.step_type = step.step_type
$$;
create function test.step_status(batch_index integer, step_type text) returns text language sql as $$
  select status from public.batch_steps where id = test.step(step_status.batch_index, step_status.step_type)
$$;
create function test.template(checkpoint text) returns uuid language sql as $$
  select id from public.qc_form_templates where qc_form_templates.checkpoint = template.checkpoint and is_active
$$;
create function test.field(checkpoint_name text, field_label text) returns uuid language sql as $$
  select form_field.id from public.qc_form_fields as form_field
  where form_field.template_id = test.template(checkpoint_name) and form_field.label = field_label
$$;
create function test.activity_status(activity_type text) returns text language sql as $$
  select status from public.plan_activities where production_order_id = test.the_order() and plan_activities.activity_type = activity_status.activity_type
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---------------------------------------------------------------------
-- เตรียม: ใบสั่งผลิต 2 Batch + การ์ดแผน 3 ขั้น + ใบเบิกส่งมอบแล้ว (ยังไม่กดรับ)
-- ---------------------------------------------------------------------
set role authenticated;
-- ของในคลังพอสำหรับเทสต์: ยกยอดตั้งต้นทุกสารใน BOM 1,000,000 → อนุมัติ → QC ผ่าน
select test.as_user('04');
select public.create_non_po_receipt('opening_balance', jsonb_agg(jsonb_build_object(
    'material_id', material_id, 'quantity', 1000000,
    'photo_paths', jsonb_build_array('restricted/lot/2026-12/prod-open-' || material_id::text || '.jpg'))),
  null, null, 'เทสต์ผลิต')
from (select distinct quantity.material_id from public.v_bom_item_quantities as quantity
      join public.boms as bom on bom.id = quantity.bom_id and bom.status = 'active'
      join public.skus as sku on sku.id = bom.sku_id and sku.code = 'SKU-TEST-01') as bom_material;
select test.as_user('0a');
select public.decide_non_po_receipt(id, true) from public.non_po_receipts where notes = 'เทสต์ผลิต';
select test.as_user('05');
select public.record_qc_inspection(array(select line.lot_id from public.non_po_receipt_lines as line
  join public.non_po_receipts as receipt on receipt.id = line.receipt_id and receipt.notes = 'เทสต์ผลิต'), true);
select test.as_user('06');  -- วางแผน
insert into public.production_orders (sku_id, bom_id, planned_batch_count, notes)
select sku_id, id, 2, 'เทสต์ผลิต 3 ขั้น' from public.boms
where status = 'active' and sku_id = (select id from public.skus where code = 'SKU-TEST-01');
insert into public.plan_activities (production_order_id, activity_type, planned_start, planned_end)
select test.the_order(), activity_type, now() + interval '2 days', now() + interval '2 days 1 hour'
from unnest(array['dispense_weigh', 'mixing', 'filling']) as activity_type;
select public.create_requisition_from_order(test.the_order());
select test.as_user('04');  -- คลังจ่าย + ส่งมอบเต็มตามใบเบิก (รวม Loss)
select public.pick_requisition_line(line.id, test.opening_lot(line.material_id), test.location('MAIN'), line.required_quantity,
  'ทดสอบ', array['restricted/requisition_pick/2026-12/prod-' || line.id::text || '.jpg'])
from public.material_requisition_lines as line
join public.material_requisitions as requisition on requisition.id = line.requisition_id
where requisition.production_order_id = test.the_order();
select public.deliver_requisition(id) from public.material_requisitions where production_order_id = test.the_order();

-- ---------------------------------------------------------------------
-- Batch
-- ---------------------------------------------------------------------
select test.expect_error($$select public.create_production_batches(test.the_order())$$, '42501', 'คลังสร้าง Batch ไม่ได้');
select test.as_user('07');  -- ผลิต
select test.assert(public.create_production_batches(test.the_order()) = 2, 'สร้าง 2 Batch ตามใบสั่งผลิต');
select test.assert(public.create_production_batches(test.the_order()) = 0, 'เรียกซ้ำไม่สร้างซ้ำ');
select test.assert(
  (select batch_number from public.production_batches where id = test.batch(1))
    = 'B-' || (select to_char(created_at at time zone 'Asia/Bangkok', 'YYMM') from public.production_orders where id = test.the_order())
      || '-' || lpad(substring((select document_number from public.production_orders where id = test.the_order()) from '([0-9]+)$')::integer::text, 3, '0')
      || '-1'
    and (select count(*) from public.batch_steps where batch_id = test.batch(1)) = 3
    and (select status from public.production_batches where id = test.batch(1)) = 'waiting',
  'Batch B-ปีเดือน-เลขใบสั่งผลิต 3 หลัก-1 (แบบ mockup B-2611-004-1) · 3 ขั้น · รอเริ่ม');
select test.expect_error($$select public.start_batch_step(test.step(1, 'weighing'))$$, '23514', 'ยังไม่ได้กดรับของจากใบเบิก → เริ่มไม่ได้');
select public.receive_requisition(id, true) from public.material_requisitions where production_order_id = test.the_order();
select test.expect_error($$select public.start_batch_step(test.step(1, 'mixing'))$$, '23514', 'ขั้นผสมเริ่มก่อนชั่งผ่าน QC ไม่ได้');
select public.start_batch_step(test.step(1, 'weighing'), null, null, 'มือถือผลิต');
select test.assert(
  test.step_status(1, 'weighing') = 'in_progress' and (select status from public.production_batches where id = test.batch(1)) = 'weighing',
  'เริ่มชั่ง → ขั้นชั่งกำลังทำ · Batch "ชั่ง"');
select test.assert(
  (select status from public.production_orders where id = test.the_order()) = 'in_production'
    and exists (select 1 from public.production_order_events where production_order_id = test.the_order() and to_status = 'in_production'),
  'เริ่มผลิตครั้งแรก → ใบสั่งผลิต "กำลังผลิต" + ไทม์ไลน์');
select test.assert(test.activity_status('dispense_weigh') = 'in_progress', 'การ์ดเบิก-ชั่งในตารางงาน "กำลังทำ"');

-- ---------------------------------------------------------------------
-- ขั้นชั่ง (เป้า = สูตร × 1 Batch · เกณฑ์ ±1%)
-- ---------------------------------------------------------------------
create temporary table targets as
  select material_id, target_quantity, row_number() over (order by material_code) as position_number
  from public.v_batch_weighing_targets where batch_step_id = test.step(1, 'weighing');
grant select on targets to authenticated;
select test.assert((select count(*) from targets) >= 1, 'ใบชั่งมีรายการจาก BOM (per_batch)');
select test.assert(
  not exists (select 1 from information_schema.columns where table_name = 'v_batch_weighing_targets' and column_name like '%name%')
    and not exists (select 1 from information_schema.columns where table_name = 'v_batch_weighing_targets' and column_name like '%percent%'),
  'ใบชั่งไม่มีชื่อสาร/% สูตร (Code + ปริมาณเท่านั้น)');
select test.expect_error(
  $$select public.record_batch_weighing(test.step(1, 'weighing'), material_id, test.opening_lot(material_id), target_quantity)
    from targets where position_number = 1$$,
  '23514', 'ชั่งต้องมีรูปตาชั่ง');
select test.expect_error(
  $$select public.record_batch_weighing(test.step(1, 'weighing'), material_id, test.opening_lot(material_id), target_quantity * 1.05,
      null, array['general/batch_weighing/2026-12/w0.jpg']) from targets where position_number = 1$$,
  '23514', 'ชั่งเกินเป้า 5% (> 1%) ต้องมีเหตุผล');
select test.expect_error(
  $$select public.record_batch_weighing(test.step(1, 'weighing'), material_id, test.opening_lot(material_id), 999999,
      'เกิน', array['general/batch_weighing/2026-12/w9.jpg']) from targets where position_number = 1$$,
  '23514', 'ชั่งเกินยอดใน WIP ไม่ได้ (ต้องขอเบิกเสริม)');
select public.record_batch_weighing(test.step(1, 'weighing'), material_id, test.opening_lot(material_id),
  round(target_quantity * 1.03, 4), 'ถุงสุดท้ายเทหมด', array['general/batch_weighing/2026-12/w1.jpg'], 'มือถือผลิต')
from targets where position_number = 1;
select public.record_batch_weighing(test.step(1, 'weighing'), material_id, test.opening_lot(material_id), target_quantity,
  null, array['general/batch_weighing/2026-12/w' || position_number || '.jpg'])
from targets where position_number > 1;
select test.assert(
  (select count(*) from public.stock_movements as movement where movement.movement_type = 'consume'
     and movement.production_order_id = test.the_order() and movement.from_location_id is not null and movement.to_location_id is null)
    = (select count(*) from targets),
  'ชั่งแต่ละครั้ง = movement "ใช้ในการผลิต" ตัดจาก WIP');
select public.finish_batch_step(test.step(1, 'weighing'));
select test.assert(
  test.step_status(1, 'weighing') = 'passed'
    and (select reason from public.batch_weighing_deviations where batch_step_id = test.step(1, 'weighing')) = 'ถุงสุดท้ายเทหมด'
    and (select deviation_percent from public.batch_weighing_deviations where batch_step_id = test.step(1, 'weighing')) = 3.00
    and (select status from public.production_batches where id = test.batch(1)) = 'mixing'
    and test.activity_status('dispense_weigh') = 'in_progress',
  'จบชั่ง → ผ่านทันที (ไม่ต้องรอ QC) · เก็บส่วนต่าง +3% พร้อมเหตุผล · Batch ไปขั้นผสม');

-- ---------------------------------------------------------------------
-- ขั้นผสม + การชิม + QC ไม่ผ่าน → ผู้จัดการเปิดทำใหม่
-- ---------------------------------------------------------------------
select test.as_user('07');
select test.expect_error($$select public.record_batch_tasting(test.batch(1), 'normal', true)$$, '23514', 'ชิมได้เมื่อเริ่มผสมแล้ว');
select public.start_batch_step(test.step(1, 'mixing'), 'L1-M2');
select public.save_batch_step_parameters(test.step(1, 'mixing'), jsonb_build_array(
  jsonb_build_object('label', 'เวลาผสม', 'value_number', 45, 'unit', 'นาที'),
  jsonb_build_object('label', 'รอบ/นาที', 'value_number', 30)));
select test.assert(
  (select machine from public.batch_steps where id = test.step(1, 'mixing')) = 'L1-M2'
    and (select count(*) from public.batch_step_parameters where batch_step_id = test.step(1, 'mixing')) = 2,
  'บันทึกเครื่อง + พารามิเตอร์ที่ตั้งเอง');
select test.expect_error($$select public.record_batch_tasting(test.batch(1), 'other', true)$$, '23514', 'ผลชิม "อื่น ๆ" ต้องระบุ');
select public.record_batch_tasting(test.batch(1), 'too_sweet', true, 'หวานไปเล็กน้อย');
select test.as_user('05');
select public.record_batch_tasting(test.batch(1), 'normal', true, 'รสปกติ');
select test.as_user('04');
select test.expect_error($$select public.record_batch_tasting(test.batch(1), 'normal', true)$$, '42501', 'คลังบันทึกการชิมไม่ได้');
select test.assert((select count(*) from public.v_batch_tastings where batch_id = test.batch(1)) = 2, 'ชิม 2 คนต่อ Batch');

select test.as_user('07');
select public.finish_batch_step(test.step(1, 'mixing'));
select test.expect_error(
  $$select public.record_step_qc(test.step(1, 'mixing'), true, test.template('mixing'))$$, '42501', 'ฝ่ายผลิต QC เองไม่ได้');
select test.as_user('05');
select test.expect_error(
  $$select public.record_step_qc(test.step(1, 'mixing'), true, test.template('filling'))$$, '23514', 'ใช้แบบฟอร์มผิดขั้นไม่ได้');
select test.expect_error(
  $$select public.record_step_qc(test.step(1, 'mixing'), false, test.template('mixing'))$$, '23514', 'ไม่ผ่านต้องมีเหตุผล');
select public.record_step_qc(test.step(1, 'mixing'), false, test.template('mixing'),
  jsonb_build_array(
    jsonb_build_object('field_id', test.field('mixing', 'ความชื้น'), 'value_number', 7.2),
    jsonb_build_object('field_id', test.field('mixing', 'สี'), 'value_text', 'คล้ำ'),
    jsonb_build_object('field_id', test.field('mixing', 'กลิ่น'), 'value_text', 'ปกติ')),
  jsonb_build_array(jsonb_build_object('label', 'อุณหภูมิห้อง', 'value_number', 31)), 'ความชื้นสูง สีคล้ำ');
select test.assert(
  test.step_status(1, 'mixing') = 'failed' and (select failure_note from public.batch_steps where id = test.step(1, 'mixing')) = 'ความชื้นสูง สีคล้ำ'
    and exists (select 1 from public.qc_inspection_values where label = 'อุณหภูมิห้อง' and field_id is null),
  'QC ผสมไม่ผ่าน → หยุดงาน · เก็บช่องหน้างาน');
select test.as_user('07');
select test.expect_error($$select public.start_batch_step(test.step(1, 'filling'))$$, '23514', 'ผสมไม่ผ่าน → บรรจุไม่ได้');
select test.expect_error($$select public.reopen_batch_step(test.step(1, 'mixing'), 'ผสมใหม่')$$, '42501', 'ฝ่ายผลิตเปิดทำใหม่เองไม่ได้');
select test.as_user('0a');
select public.reopen_batch_step(test.step(1, 'mixing'), 'อบไล่ความชื้นแล้วผสมใหม่');
select test.as_user('07');
select public.finish_batch_step(test.step(1, 'mixing'));
select test.as_user('05');
select public.record_step_qc(test.step(1, 'mixing'), true, test.template('mixing'),
  jsonb_build_array(
    jsonb_build_object('field_id', test.field('mixing', 'ความชื้น'), 'value_number', 5.1),
    jsonb_build_object('field_id', test.field('mixing', 'สี'), 'value_text', 'ปกติ'),
    jsonb_build_object('field_id', test.field('mixing', 'กลิ่น'), 'value_text', 'ปกติ')));
select test.assert(test.step_status(1, 'mixing') = 'passed', 'ผสมใหม่ → QC ผ่าน');

-- ---------------------------------------------------------------------
-- ขั้นบรรจุ (นับเป็นรอบ + ตัดบรรจุภัณฑ์) → รอปิด Batch
-- ---------------------------------------------------------------------
select test.as_user('07');
select public.start_batch_step(test.step(1, 'filling'));
select test.expect_error($$select public.finish_batch_step(test.step(1, 'filling'))$$, '23514', 'ยังไม่บันทึกรอบบรรจุ → จบไม่ได้');
select public.record_fill_round(test.step(1, 'filling'), 5000, 12, 0.3, 'รอบเช้า');
select public.record_fill_round(test.step(1, 'filling'), 3900, 5, 0, null);
select test.assert(
  (select filled_units from public.v_production_batches where id = test.batch(1)) = 8900
    and (select max(round_number) from public.batch_fill_rounds where batch_step_id = test.step(1, 'filling')) = 2
    and not exists (
      select 1 from public.v_batch_packaging_targets as target
      where target.batch_step_id = test.step(1, 'filling')
        and abs(target.used_quantity - round(target.quantity_per_unit * 5000, 4) - round(target.quantity_per_unit * 3900, 4)) > 0.0001),
  'บรรจุ 2 รอบ = 8,900 ซอง · ตัดบรรจุภัณฑ์อัตโนมัติตามจำนวนที่บรรจุได้ทุกรอบ');
-- Loss/ซองเสีย: ฝ่ายผลิตตัดเพิ่มเอง
select public.record_packaging_use(test.step(1, 'filling'), target.material_id, test.opening_lot(target.material_id), 17, 'ซองเสีย 17')
from public.v_batch_packaging_targets as target where target.batch_step_id = test.step(1, 'filling') limit 1;
select test.assert(
  exists (select 1 from public.batch_packaging_uses where batch_step_id = test.step(1, 'filling') and note = 'ซองเสีย 17'),
  'ตัดบรรจุภัณฑ์เพิ่ม (loss) เองได้');
select test.expect_error(
  $$select public.record_fill_round(test.step(1, 'filling'), 99999999)$$, '23514', 'บรรจุภัณฑ์ใน WIP ไม่พอตัด → บันทึกรอบไม่ได้ (ขอเบิกเสริม)');
select public.finish_batch_step(test.step(1, 'filling'));
select test.as_user('05');
select public.record_step_qc(test.step(1, 'filling'), true, test.template('filling'),
  jsonb_build_array(
    jsonb_build_object('field_id', test.field('filling', 'จำนวนซองที่สุ่ม'), 'value_number', 10),
    jsonb_build_object('field_id', test.field('filling', 'น้ำหนักซองสุ่มเฉลี่ย'), 'value_number', 10.05),
    jsonb_build_object('field_id', test.field('filling', 'ซีล'), 'value_text', 'ปกติ'),
    jsonb_build_object('field_id', test.field('filling', 'ฉลาก/วันผลิต'), 'value_text', 'ถูกต้อง')));
select test.assert(
  (select status from public.production_batches where id = test.batch(1)) = 'awaiting_close'
    and test.activity_status('filling') = 'in_progress',
  'ครบ 3 ขั้น → Batch "รอปิด" · การ์ดบรรจุยัง "กำลังทำ" (Batch 2 ยังไม่ทำ)');

-- ---------------------------------------------------------------------
-- รายงานปัญหา → ผู้จัดการปิดเรื่อง
-- ---------------------------------------------------------------------
select test.as_user('07');
select public.report_production_issue(test.the_order(), 'machine_down', 'เครื่องผสม L1-M2 มีเสียงดัง', test.batch(2),
  array['general/production_issue/2026-12/i1.jpg'], 'มือถือผลิต');
select test.assert(
  (select open_issue_count from public.v_production_batches where id = test.batch(2)) = 1,
  'รายงานปัญหา → ค้างที่ Batch (การ์ดผู้จัดการ)');
select test.expect_error($$select public.resolve_production_issue(id, 'ok') from public.production_issues$$, '42501', 'ฝ่ายผลิตปิดเรื่องเองไม่ได้');
select test.as_user('0a');
select public.resolve_production_issue(id, 'ช่างเปลี่ยนสายพานแล้ว') from public.production_issues;
select test.assert((select status from public.production_issues) = 'resolved', 'ผู้จัดการปิดเรื่องปัญหา');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.production_batches$$, '42501', 'anon อ่าน Batch ไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
