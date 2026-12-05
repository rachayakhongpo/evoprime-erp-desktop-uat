-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 10: ปิด Batch · Yield · ของเสีย · Lot WIP-FG · ต้นทุนจริง · รับทราบรายงาน · ใบสั่งผลิตผลิตครบ (mockup 08)
-- รันผ่าน: npm run test:db (ต่อจาก 80 — ใบสั่งผลิต "เทสต์ผลิต 3 ขั้น": Batch 1 รอปิด (บรรจุ 8,900 ซอง) · Batch 2 ยังไม่เริ่ม)
-- ผู้ใช้: ...01 ผู้บริหาร · ...04 คลัง · ...05 QC · ...06 วางแผน · ...07 ผลิต · ...0a ผู้จัดการ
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
create function test.template(checkpoint text) returns uuid language sql as $$
  select id from public.qc_form_templates where qc_form_templates.checkpoint = template.checkpoint and is_active
$$;
create function test.field(checkpoint_name text, field_label text) returns uuid language sql as $$
  select form_field.id from public.qc_form_fields as form_field
  where form_field.template_id = test.template(checkpoint_name) and form_field.label = field_label
$$;
create function test.order_status() returns text language sql as $$
  select status from public.production_orders where id = test.the_order()
$$;
create function test.wip() returns uuid language sql as $$
  select id from public.storage_locations where production_order_id = test.the_order() and location_type = 'wip'
$$;
-- Lot บรรจุภัณฑ์ (ต่อหน่วย) ตัวแรกของขั้นบรรจุ Batch 1
create function test.packaging_material() returns uuid language sql as $$
  select material_id from public.v_batch_packaging_targets where batch_step_id = test.step(1, 'filling') order by material_code limit 1
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---------------------------------------------------------------------
-- ปิด Batch 1: สิทธิ์ + เงื่อนไข
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('04');
select test.expect_error($$select public.close_production_batch(test.batch(1), 8900, true)$$, '42501', 'คลังปิด Batch ไม่ได้');
select test.as_user('07');
select test.expect_error($$select public.close_production_batch(test.batch(2), 0, true)$$, '23514', 'Batch ยังไม่ผ่านบรรจุ → ปิดไม่ได้');
select test.expect_error($$select public.close_production_batch(test.batch(1), 8800, true)$$, '23514', 'ได้จริงต่างจากรอบบรรจุรวม ต้องมีเหตุผล');
select test.expect_error(
  $$select public.close_production_batch(test.batch(1), 8900, true,
      jsonb_build_array(jsonb_build_object('waste_type', 'powder', 'quantity', 0.3, 'cause', 'ตกค้างในเครื่อง')))$$,
  '23514', 'เลือก "ไม่มีของเสีย" แล้วกรอกรายการไม่ได้');
select test.expect_error($$select public.close_production_batch(test.batch(1), 8900, false)$$, '23514', 'มีของเสียต้องมีอย่างน้อย 1 รายการ');
select test.expect_error(
  $$select public.close_production_batch(test.batch(1), 8900, false,
      jsonb_build_array(jsonb_build_object('waste_type', 'sachet', 'quantity', 5, 'cause', 'ซีลไม่สนิท')))$$,
  '23514', 'ซองเสียต้องเลือก Lot บรรจุภัณฑ์ใน WIP');
select test.expect_error(
  $$select public.close_production_batch(test.batch(1), 8900, false,
      jsonb_build_array(jsonb_build_object('waste_type', 'sachet', 'quantity', 99999999, 'cause', 'ซีลไม่สนิท',
        'lot_id', test.opening_lot(test.packaging_material()))))$$,
  '23514', 'ของเสียเกินยอดใน WIP ไม่ได้');

create temporary table wip_before as
  select public.lot_location_balance(test.opening_lot(test.packaging_material()),
    test.wip()) as quantity;
grant select on wip_before to authenticated;

create temporary table close_result as
select public.close_production_batch(test.batch(1), 8900, false,
  jsonb_build_array(
    jsonb_build_object('waste_type', 'sachet', 'quantity', 5, 'cause', 'ซีลไม่สนิท',
      'lot_id', test.opening_lot(test.packaging_material()), 'photo_paths', jsonb_build_array('general/batch_waste/2026-12/s1.jpg')),
    jsonb_build_object('waste_type', 'powder', 'quantity', 0.3, 'cause', 'ตกค้างในเครื่อง')),
  null, 'เครื่อง L1-M2 ปกติ', 'มือถือผลิต') as result;
grant select on close_result to authenticated;

select test.assert(
  (select target_units from public.batch_closures where batch_id = test.batch(1))
      = (select bom.output_base_units_per_batch from public.boms as bom
         join public.production_orders as production_order on production_order.bom_id = bom.id where production_order.id = test.the_order())
    and (select (result ->> 'yield_percent')::numeric from close_result)
      = (select round(8900::numeric / target_units * 100, 2) from public.batch_closures where batch_id = test.batch(1))
    and (select waste_status from public.batch_closures where batch_id = test.batch(1)) = 'recorded'
    and (select status from public.production_batches where id = test.batch(1)) = 'closed'
    and (select closed_by from public.batch_closures where batch_id = test.batch(1)) = '00000000-0000-0000-0000-000000000007'
    and (select close_device from public.batch_closures where batch_id = test.batch(1)) = 'มือถือผลิต',
  'ปิด Batch 1: Yield = ได้จริง 8,900 ÷ เป้า (ซองต่อ Batch ของ BOM) · บันทึกผู้ปิด/อุปกรณ์ · Batch "ปิดแล้ว"');
select test.assert(
  (select lot.lot_kind || '|' || lot.status || '|' || lot.lot_number from public.lots as lot
    join public.batch_closures as closure on closure.output_lot_id = lot.id where closure.batch_id = test.batch(1))
    = 'wip_fg|released|WF-' || regexp_replace((select batch_number from public.production_batches where id = test.batch(1)), '^B-', '')
    and public.lot_location_balance((select output_lot_id from public.batch_closures where batch_id = test.batch(1)), test.location('PACK-WAIT')) = 8900
    and (select movement_type from public.stock_movements
         where lot_id = (select output_lot_id from public.batch_closures where batch_id = test.batch(1))) = 'production_output',
  'ผลผลิต → Lot WIP-FG (WF-ตามเลข Batch) 8,900 ซอง ในห้องรอแพ็ค');
select test.assert(
  not exists (select 1 from public.v_fg_stock_summary where current_quantity > 0
              and sku_id = (select sku_id from public.production_orders where id = test.the_order())
              and in_today = 8900),
  'Lot WIP-FG ไม่นับเป็นสต็อก FG');
select test.assert(
  (select wip_before.quantity from wip_before)
      - public.lot_location_balance(test.opening_lot(test.packaging_material()), test.wip()) = 5
    and public.lot_location_balance(test.opening_lot(test.packaging_material()), test.location('SCRAP')) >= 5
    and (select count(*) from public.batch_waste_items) = 2
    and (select stock_movement_id from public.batch_waste_items where waste_type = 'powder') is null
    and (select unit from public.batch_waste_items where waste_type = 'powder') = 'kg'
    and (select count(*) from public.attachments where entity_type = 'batch_waste') = 1,
  'ซองเสีย 5 → movement ของเสีย WIP → SCRAP + รูป · ผงผสมแล้ว 0.3 kg บันทึกอย่างเดียว (ตัดสต็อกไปตอนชั่ง)');
select test.assert(test.order_status() = 'in_production'
    and (select (result ->> 'production_order_completed')::boolean from close_result) = false,
  'ยังมี Batch 2 → ใบสั่งผลิตยัง "กำลังผลิต"');
select test.expect_error($$select public.close_production_batch(test.batch(1), 8900, true)$$, '23514', 'ปิดซ้ำไม่ได้');

-- ใช้สารจริง vs สูตร (Code เท่านั้น)
select test.assert(
  not exists (select 1 from information_schema.columns where table_name = 'v_batch_material_usage'
              and (column_name like '%name%' or column_name like '%formula_percent%'))
    and (select count(*) from public.v_batch_material_usage where batch_id = test.batch(1) and usage_kind = 'formula')
      = (select count(*) from public.v_batch_weighing_targets where batch_id = test.batch(1))
    and exists (select 1 from public.v_batch_material_usage where batch_id = test.batch(1) and usage_kind = 'formula' and difference_percent = 3.00)
    and (select waste_quantity from public.v_batch_material_usage
         where batch_id = test.batch(1) and usage_kind = 'packaging' and material_id = test.packaging_material()) = 5,
  'ใช้สารจริง vs สูตร: ครบทุกสารในใบชั่ง · สารที่ชั่งเกิน +3% · บรรจุภัณฑ์รวมของเสีย 5 · ไม่มีชื่อสาร');

-- ต้นทุนจริง: เห็นเฉพาะผู้เห็นต้นทุน
select test.assert(
  (select count(*) from public.v_batch_actual_costs) = 0 and (select count(*) from public.v_lot_unit_costs) = 0,
  'ฝ่ายผลิตไม่เห็นต้นทุนจริง/ต้นทุน Lot');
select test.as_user('01');
select test.assert(
  (select total_cost from public.v_batch_actual_costs where batch_id = test.batch(1)) > 0
    and (select total_cost = material_cost + packaging_cost + waste_cost from public.v_batch_actual_costs where batch_id = test.batch(1))
    and (select cost_per_base_unit = round(total_cost / 8900, 4) from public.v_batch_actual_costs where batch_id = test.batch(1))
    and (select cost_per_top_level_unit = round(total_cost / 8900 * base_units_per_top_level, 2) and base_units_per_top_level = 900
         from public.v_batch_actual_costs where batch_id = test.batch(1))
    and (select standard_cost_per_base_unit is not null from public.v_batch_actual_costs where batch_id = test.batch(1)),
  'ผู้บริหารเห็นต้นทุนจริง = สาร + บรรจุภัณฑ์ + ของเสีย · บาท/ซอง · บาท/ลัง (900 ซอง) · เทียบมาตรฐาน BOM');

-- รับทราบรายงาน
select test.as_user('07');
select test.expect_error($$select public.acknowledge_batch_report(test.batch(1))$$, '42501', 'ฝ่ายผลิตรับทราบรายงานไม่ได้');
select test.as_user('0a');
select public.acknowledge_batch_report(test.batch(1), 'รับทราบ ซองเสียน้อย', 'แท็บเล็ตผู้จัดการ');
select test.assert(
  (select acknowledged_by from public.batch_closures where batch_id = test.batch(1)) = '00000000-0000-0000-0000-00000000000a'
    and (select acknowledge_device from public.batch_closures where batch_id = test.batch(1)) = 'แท็บเล็ตผู้จัดการ'
    and (select acknowledged_at is not null from public.batch_closures where batch_id = test.batch(1)),
  'ผู้จัดการรับทราบรายงาน (ชื่อ เวลา อุปกรณ์)');
select test.expect_error($$select public.acknowledge_batch_report(test.batch(1))$$, '23514', 'รับทราบซ้ำไม่ได้');
reset role;

-- ---------------------------------------------------------------------
-- Batch 2: ผลิตเร็ว ๆ (เติม WIP ด้วยมือเพื่อเทสต์) → ปิดโดยผู้บริหาร · Yield ต่ำกว่าเกณฑ์
-- ---------------------------------------------------------------------
select public.record_stock_movement(test.opening_lot(material_id), 'issue', test.location('MAIN'),
  test.wip(), 20000, 'เติม WIP เทสต์')
from (select distinct quantity.material_id from public.v_bom_item_quantities as quantity
      join public.production_orders as production_order on production_order.bom_id = quantity.bom_id
      where production_order.id = test.the_order()) as bom_material;

set role authenticated;
select test.as_user('07');
select public.start_batch_step(test.step(2, 'weighing'));
select public.record_batch_weighing(test.step(2, 'weighing'), material_id, test.opening_lot(material_id), target_quantity,
  null, array['general/batch_weighing/2026-12/b2-' || material_code || '.jpg'])
from public.v_batch_weighing_targets where batch_step_id = test.step(2, 'weighing');
select public.finish_batch_step(test.step(2, 'weighing'));
select public.start_batch_step(test.step(2, 'mixing'));
select public.finish_batch_step(test.step(2, 'mixing'));
select test.as_user('05');
select public.record_step_qc(test.step(2, 'mixing'), true, test.template('mixing'),
  jsonb_build_array(
    jsonb_build_object('field_id', test.field('mixing', 'ความชื้น'), 'value_number', 5),
    jsonb_build_object('field_id', test.field('mixing', 'สี'), 'value_text', 'ปกติ'),
    jsonb_build_object('field_id', test.field('mixing', 'กลิ่น'), 'value_text', 'ปกติ')));
select test.as_user('07');
select public.start_batch_step(test.step(2, 'filling'));
select public.record_fill_round(test.step(2, 'filling'), 8000);
select public.finish_batch_step(test.step(2, 'filling'));
select test.as_user('05');
select public.record_step_qc(test.step(2, 'filling'), true, test.template('filling'),
  jsonb_build_array(
    jsonb_build_object('field_id', test.field('filling', 'จำนวนซองที่สุ่ม'), 'value_number', 10),
    jsonb_build_object('field_id', test.field('filling', 'น้ำหนักซองสุ่มเฉลี่ย'), 'value_number', 10),
    jsonb_build_object('field_id', test.field('filling', 'ซีล'), 'value_text', 'ปกติ'),
    jsonb_build_object('field_id', test.field('filling', 'ฉลาก/วันผลิต'), 'value_text', 'ถูกต้อง')));
select test.as_user('01');
update public.inventory_settings set yield_alert_percent = 40;  -- ผู้บริหารตั้งเกณฑ์ได้ (ค่าเริ่มต้น 95%)
-- ชุด 11 (คำตอบ PR #14 ข้อ 2): ของเสียรวมเกินเกณฑ์ 1% → ต้องมีรูปทุกรายการ
select test.expect_error(
  $$select public.close_production_batch(test.batch(2), 7990, false,
      jsonb_build_array(jsonb_build_object('waste_type', 'sachet', 'quantity', 300, 'cause', 'ซีลไม่สนิท',
        'lot_id', test.opening_lot(test.packaging_material()))), 'นับซ้ำได้ 7,990')$$,
  '23514', 'ของเสียรวมเกิน 1% ไม่มีรูป → ปิดไม่ได้');
create temporary table close_result_2 as
select public.close_production_batch(test.batch(2), 7990, true, '[]'::jsonb, 'นับซ้ำได้ 7,990', null, 'มือถือผู้บริหาร') as result;
grant select on close_result_2 to authenticated;
select test.assert(
  (select (result ->> 'yield_below_alert')::boolean from close_result_2)
    and (select yield_below_alert from public.v_batch_closures where batch_id = test.batch(2))
    and (select difference_note from public.batch_closures where batch_id = test.batch(2)) = 'นับซ้ำได้ 7,990'
    and (select waste_status from public.batch_closures where batch_id = test.batch(2)) = 'none'
    and not (select yield_below_alert from public.v_batch_closures where batch_id = test.batch(1)),
  'เกณฑ์ 40%: Batch 2 ไม่มีของเสีย · ได้ 7,990 (ต่างจากรอบบรรจุพร้อมเหตุผล) Yield 39.95% ต่ำกว่าเกณฑ์ · Batch 1 (44.5%) ไม่ต่ำ');
select test.expect_error($$select public.acknowledge_batch_report(test.batch(2))$$, '42501', 'ผู้ปิดรับทราบรายงานของตัวเองไม่ได้');

-- ---------------------------------------------------------------------
-- ใบสั่งผลิตผลิตครบ: ทุก Batch ปิดแล้ว แต่ WIP ยังมีของค้าง
-- ---------------------------------------------------------------------
select test.assert(
  test.order_status() = 'in_production'
    and (select (result ->> 'all_batches_closed')::boolean from close_result_2)
    and (select (result ->> 'wip_balance')::numeric from close_result_2) > 0
    and (select produced_base_units from public.v_production_order_output where production_order_id = test.the_order()) = 8900 + 7990
    and (select closed_batch_count from public.v_production_order_output where production_order_id = test.the_order()) = 2,
  'ปิดครบ 2 Batch (ผลิตแล้ว 16,890) แต่ WIP ค้าง → ยัง "กำลังผลิต"');
select test.as_user('06');
select test.expect_error($$select public.change_production_order_status(test.the_order(), 'awaiting_packing')$$, '23514',
  'วางแผนเปลี่ยนเป็นรอแพ็คไม่ได้ถ้า WIP ยังมีของค้าง');
select test.as_user('07');
select test.expect_error($$select public.complete_production_order(test.the_order(), 'รีบแพ็ค')$$, '42501', 'ฝ่ายผลิตปิดแบบยกเว้นไม่ได้');
select test.as_user('0a');
select test.expect_error($$select public.complete_production_order(test.the_order(), ' ')$$, '23514', 'ผู้จัดการปิดแบบยกเว้นต้องมีเหตุผล');
-- ผู้จัดการปิดพร้อมเหตุผลได้ (ลองแล้วย้อนกลับ เพื่อเทสต์ทางอัตโนมัติต่อ)
do $$
begin
  perform public.complete_production_order(test.the_order(), 'คลังรับคืนพรุ่งนี้', 'แท็บเล็ตผู้จัดการ');
  perform test.assert(
    test.order_status() = 'awaiting_packing'
      and exists (select 1 from public.production_order_events where production_order_id = test.the_order()
                  and to_status = 'awaiting_packing' and note like 'ผู้จัดการปิดการผลิต (WIP ค้าง %เหตุผล: คลังรับคืนพรุ่งนี้%'),
    'ผู้จัดการปิดการผลิตทั้งที่ WIP ค้าง → รอแพ็ค + ไทม์ไลน์มีเหตุผล');
  raise exception 'rollback_ok';
exception when raise_exception then
  if sqlerrm <> 'rollback_ok' then
    raise;
  end if;
end;
$$;
select test.assert(test.order_status() = 'in_production', 'ย้อนการปิดแบบยกเว้นแล้ว');

-- คลังคืนของเหลือทั้งหมด (หน้า 12 เดิม) → WIP ว่าง → ใบสั่งผลิตปิดอัตโนมัติ
select test.as_user('04');
create temporary table wip_leftovers as
  select balance.lot_id, balance.location_id, balance.quantity
  from public.v_lot_location_balances as balance
  where balance.location_id = test.wip() and balance.quantity > 0;
grant select on wip_leftovers to authenticated;
select test.assert((select count(*) from wip_leftovers) > 0, 'มี Lot ค้างใน WIP ให้คืน');
select public.return_from_wip(lot_id, location_id, test.location('MAIN'), greatest(quantity - 0.01, 0), 'ของเหลือจากการผลิต',
  null, array['restricted/stock_movement/2026-12/return-' || lot_id::text || '.jpg'])
from wip_leftovers;
select test.assert(
  public.production_order_wip_balance(test.the_order()) = 0
    and test.order_status() = 'awaiting_packing'
    and exists (select 1 from public.production_order_events where production_order_id = test.the_order()
                and to_status = 'awaiting_packing' and note = 'ผลิตครบทุก Batch + WIP ว่าง (อัตโนมัติ)'),
  'คืนของเหลือครบ (ส่วนต่าง = สูญเสียระหว่างผลิต) → WIP ว่าง → ใบสั่งผลิต "รอแพ็ค" อัตโนมัติ + ไทม์ไลน์');
select test.assert(
  exists (select 1 from information_schema.columns where table_name = 'v_customer_po_item_progress' and column_name = 'produced_base_units'),
  'PO ลูกค้ามีคอลัมน์ "ผลิตแล้ว"');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.batch_closures$$, '42501', 'anon อ่านบันทึกปิด Batch ไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
