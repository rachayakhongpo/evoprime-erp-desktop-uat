-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 6: เลขเอกสารปี ค.ศ. · รับเข้าไม่มี PO · ใบเบิกวัตถุดิบ (mockup 06)
-- รันผ่าน: npm run test:db (ต่อจาก 10-50) — ใช้ SKU-TEST-01 + BOM ที่ใช้งานอยู่ (ตัวเลขอ่านจาก view เพื่อไม่ผูกกับสูตร)
--   ผู้ใช้: ...01 ผู้บริหาร · ...03 จัดซื้อ · ...04 คลัง · ...05 QC · ...06 วางแผน · ...07 ผลิต · ...0a ผู้จัดการ
-- (ส่งออก FG ต้องอนุมัติ เทสต์อยู่ใน 50-inventory.test.sql)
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
create function test.year() returns text language sql as $$
  select extract(year from now() at time zone 'Asia/Bangkok')::integer::text
$$;
create function test.location(code text) returns uuid language sql as $$
  select id from public.storage_locations where storage_locations.code = location.code
$$;
-- สารใน BOM ที่ใช้งานของ SKU-TEST-01 (เรียงตาม Code)
create function test.bom_materials() returns setof uuid language sql as $$
  select distinct quantity.material_id
  from public.v_bom_item_quantities as quantity
  join public.boms as bom on bom.id = quantity.bom_id and bom.status = 'active'
  join public.skus as sku on sku.id = bom.sku_id and sku.code = 'SKU-TEST-01'
  where quantity.issue_quantity_per_batch > 0
$$;
create function test.opening_items(quantity numeric, photo text) returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_object('material_id', material_id, 'quantity', quantity, 'container_count', 40,
                                      'unit_cost', 99, 'photo_paths', jsonb_build_array(photo || material_id::text || '.jpg')))
  from test.bom_materials() as material_id
$$;
create function test.requisition(number_suffix text) returns uuid language sql as $$
  select id from public.material_requisitions where document_number = 'RQ-' || test.year() || '-' || number_suffix
$$;
create function test.first_line() returns uuid language sql as $$
  select id from public.material_requisition_lines where requisition_id = test.requisition('0001') order by sort_order limit 1
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ตัวนับเลขปี พ.ศ. เดิม (จำลองข้อมูลก่อนเปลี่ยน) ต้องอยู่ต่อแต่ไม่ถูกใช้
insert into public.document_number_counters (document_type_code, document_year, last_number) values ('purchase_request', 2569, 7);

-- ---------------------------------------------------------------------
-- เลขเอกสารปี ค.ศ.
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('06');  -- วางแผน
select public.create_purchase_request(jsonb_build_array(jsonb_build_object('material_id', (select min(id::text)::uuid from public.materials), 'quantity', 1)));
select test.assert(
  (select document_number from public.purchase_requests order by created_at desc limit 1) like 'PR-' || test.year() || '-%',
  'เลขเอกสารใหม่ใช้ปี ค.ศ. (PR-2026-…)');
reset role;
select test.assert(
  (select last_number from public.document_number_counters where document_type_code = 'purchase_request' and document_year = 2569) = 7,
  'ตัวนับปี 2569 เดิมไม่ถูกแตะ (เอกสารเลข 2569 คงเดิม)');
set role authenticated;

-- ---------------------------------------------------------------------
-- รับเข้าไม่มี PO
-- ---------------------------------------------------------------------
select test.as_user('07');  -- ผลิต
select test.expect_error(
  $$select public.create_non_po_receipt('opening_balance', test.opening_items(100000, 'restricted/lot/2026-11/a'))$$,
  '42501', 'ฝ่ายผลิตรับเข้าไม่ได้');
select test.as_user('04');  -- คลัง
select test.expect_error(
  $$select public.create_non_po_receipt('supplier_sample', test.opening_items(1, 'restricted/lot/2026-11/s'))$$,
  '23514', 'หลายรายการในใบเดียวได้เฉพาะยกยอดตั้งต้น');
select test.expect_error(
  $$select public.create_non_po_receipt('opening_balance', jsonb_build_array(jsonb_build_object('material_id', (select test.bom_materials() limit 1), 'quantity', 5)))$$,
  '23514', 'รับเข้าไม่มี PO ต้องมีรูป');
select test.expect_error(
  $$select public.create_non_po_receipt('other', jsonb_build_array(jsonb_build_object('material_id', (select test.bom_materials() limit 1),
      'quantity', 5, 'photo_paths', jsonb_build_array('restricted/lot/2026-11/o.jpg'))))$$,
  '23514', 'เหตุผล "อื่น ๆ" ต้องระบุ');
select public.create_non_po_receipt('opening_balance', test.opening_items(100000, 'restricted/lot/2026-11/a'), null, null, 'ยกยอดวันเริ่มใช้', 'แท็บเล็ตคลัง');
select test.assert(
  (select document_number || '|' || status from public.non_po_receipts) = 'NR-' || test.year() || '-0001|pending_approval'
    and (select count(*) from public.non_po_receipt_lines) = (select count(*) from test.bom_materials())
    and (select count(*) from public.v_non_po_receipt_lines where quantity = 100000 and lot_status = 'hold') = (select count(*) from test.bom_materials()),
  'ยกยอดตั้งต้นหลายรายการในใบเดียว NR-ปี-0001 · Lot เข้ากักกัน (รอ QC) 100,000 ต่อสาร');
select test.assert(
  (select count(*) from public.stock_movements where movement_type = 'receive_non_po') = (select count(*) from test.bom_materials()),
  'movement ชนิด "รับเข้าไม่มี PO"');
select test.expect_error(
  $$select public.decide_non_po_receipt(id, true) from public.non_po_receipts$$, '42501', 'คลังอนุมัติเองไม่ได้');

select test.as_user('05');  -- QC: ยังไม่อนุมัติ → ไม่เห็น ตรวจไม่ได้
select test.assert(
  not exists (select 1 from public.v_qc_queue as queue join public.non_po_receipt_lines as line on line.lot_id = queue.lot_id),
  'ยังไม่อนุมัติ → ไม่ขึ้นคิว QC');
select test.expect_error(
  $$select public.record_qc_inspection(array(select lot_id from public.non_po_receipt_lines), true)$$,
  '23514', 'QC ตรวจ Lot ที่ยังไม่อนุมัติไม่ได้');

select test.as_user('0a');  -- ผู้จัดการอนุมัติ
select public.decide_non_po_receipt(id, true, 'ตรงกับนับจริง', 'iPad ผู้จัดการ') from public.non_po_receipts;
select test.assert(
  (select status || '|' || decision_device from public.non_po_receipts) = 'approved|iPad ผู้จัดการ',
  'ผู้จัดการอนุมัติ → บันทึกชื่อ เวลา อุปกรณ์');
select test.as_user('05');
select test.assert(
  (select count(*) from public.v_qc_queue as queue join public.non_po_receipt_lines as line on line.lot_id = queue.lot_id)
    = (select count(*) from test.bom_materials()),
  'อนุมัติแล้ว → ขึ้นคิว QC');
select public.record_qc_inspection(array(select lot_id from public.non_po_receipt_lines), true);

-- ต้นทุนต่อหน่วยลับ: จัดซื้อเห็น · ผลิตไม่เห็น
select test.as_user('03');
select test.assert((select min(unit_cost) from public.v_non_po_receipt_lines) = 99, 'จัดซื้อเห็นต้นทุนต่อหน่วย');
select test.as_user('07');
select test.assert(
  (select count(*) from public.v_non_po_receipt_lines where unit_cost is not null) = 0
    and (select count(*) from public.v_non_po_receipt_lines where material_name is not null) = 0,
  'ฝ่ายผลิตไม่เห็นต้นทุนและชื่อสาร');

-- ไม่อนุมัติ → ยอดออกจากกักกัน Lot เป็นไม่ผ่าน
select test.as_user('04');
select public.create_non_po_receipt('cash_purchase', jsonb_build_array(jsonb_build_object('material_id', (select test.bom_materials() limit 1),
  'quantity', 7, 'photo_paths', jsonb_build_array('restricted/lot/2026-11/cash.jpg'))));
select test.as_user('01');
select test.expect_error(
  $$select public.decide_non_po_receipt(id, false) from public.non_po_receipts where status = 'pending_approval'$$,
  '23514', 'ไม่อนุมัติต้องมีเหตุผล');
select public.decide_non_po_receipt(id, false, 'ไม่มีใบเสร็จ') from public.non_po_receipts where status = 'pending_approval';
select test.assert(
  (select lot_status from public.v_non_po_receipt_lines where quantity = 7) = 'rejected'
    and public.lot_location_balance((select lot_id from public.v_non_po_receipt_lines where quantity = 7), test.location('QC-HOLD')) = 0
    and exists (select 1 from public.stock_movements where movement_type = 'non_po_rejected' and quantity = 7),
  'ไม่อนุมัติ → ออกจากกักกัน + Lot ไม่ผ่าน');

-- ---------------------------------------------------------------------
-- ใบเบิกจากใบสั่งผลิต (BOM × 2 Batch + Loss)
-- ---------------------------------------------------------------------
select test.as_user('06');  -- วางแผน
insert into public.production_orders (sku_id, bom_id, planned_batch_count)
select sku_id, id, 2 from public.boms where status = 'active' and sku_id = (select id from public.skus where code = 'SKU-TEST-01');
create temporary table test_order as
  select id, bom_id, document_number from public.production_orders order by created_at desc limit 1;
grant select on test_order to authenticated, anon;

select test.as_user('07');
select test.expect_error($$select public.create_requisition_from_order((select id from test_order))$$, '42501', 'ฝ่ายผลิตสร้างใบเบิกตามแผนไม่ได้');
select test.as_user('06');
select public.create_requisition_from_order((select id from test_order));
select test.assert(
  (select count(*) from public.v_requisition_lines where requisition_id = test.requisition('0001')) = (select count(*) from test.bom_materials())
    and not exists (
      select 1 from public.v_requisition_lines as line
      join (select material_id, sum(issue_quantity_per_batch) * 2 as expected
            from public.v_bom_item_quantities where bom_id = (select bom_id from test_order) group by material_id) as bom
        on bom.material_id = line.material_id
      where line.requisition_id = test.requisition('0001') and round(bom.expected, 4) <> line.required_quantity),
  'RQ-ปี-0001: รายการ = BOM × 2 Batch (รวม Loss %)');
select test.expect_error($$select public.create_requisition_from_order((select id from test_order))$$, '23505', 'ใบเบิกตามแผนซ้ำไม่ได้');

-- ---------------------------------------------------------------------
-- คลังจ่ายทีละรายการ → ส่งมอบ
-- ---------------------------------------------------------------------
select test.as_user('04');
-- Lot ใหม่กว่าของสารรายการแรก (FIFO ไม่แนะนำ) — ผ่านอนุมัติ + QC
select public.create_non_po_receipt('supplier_sample', jsonb_build_array(jsonb_build_object(
  'material_id', (select material_id from public.material_requisition_lines where id = test.first_line()),
  'quantity', 50, 'photo_paths', jsonb_build_array('restricted/lot/2026-11/newer.jpg'))));
select test.as_user('0a');
select public.decide_non_po_receipt(id, true) from public.non_po_receipts where status = 'pending_approval';
select test.as_user('05');
select public.record_qc_inspection(array(select lot_id from public.v_non_po_receipt_lines where quantity = 50), true);
create temporary table newer_lot as select lot_id from public.v_non_po_receipt_lines where quantity = 50;
grant select on newer_lot to authenticated;

select test.as_user('04');
select test.assert(
  (select suggested_lot_id from public.v_requisition_lines where id = test.first_line()) <> (select lot_id from newer_lot),
  'FIFO แนะนำ Lot ที่รับก่อน (ไม่ใช่ Lot ใหม่)');
select test.expect_error(
  $$select public.pick_requisition_line(test.first_line(), (select lot_id from newer_lot), test.location('MAIN'), 1, null,
      array['restricted/requisition_pick/2026-11/n.jpg'])$$,
  '23514', 'จ่ายไม่ตรง Lot FIFO ต้องมีเหตุผล');
select public.pick_requisition_line(test.first_line(), (select lot_id from newer_lot), test.location('MAIN'), 1, 'ถุงเปิดแล้วใช้ก่อน',
  array['restricted/requisition_pick/2026-11/n.jpg'], 'มือถือคลัง');
select test.assert(
  public.lot_free_for_picking((select lot_id from newer_lot), test.location('MAIN')) = 49
    and public.lot_location_balance((select lot_id from newer_lot), test.location('MAIN')) = 50,
  'จ่ายแล้วยังไม่ส่งมอบ: ยอดจริงยังไม่ลด แต่หยิบซ้ำได้แค่ 49');
select test.expect_error(
  $$select public.pick_requisition_line(test.first_line(), (select lot_id from newer_lot), test.location('MAIN'), 49.5, 'เกิน',
      array['restricted/requisition_pick/2026-11/x.jpg'])$$,
  '23514', 'หยิบเกินยอดที่หยิบได้ไม่ได้');
select test.expect_error(
  $$select public.pick_requisition_line(test.first_line(), (select lot_id from newer_lot), test.location('MAIN'), 1, 'ไม่มีรูป')$$,
  '23514', 'จ่ายต้องมีรูป');
select public.remove_requisition_pick(id) from public.material_requisition_picks;
select test.assert((select count(*) from public.material_requisition_picks) = 0, 'ลบรายการจ่ายที่ผิดก่อนส่งมอบได้');

-- จ่ายทุกรายการ: เต็มถุงเกินความต้องการ 1 หน่วย จาก Lot ยกยอดตั้งต้น (ระบุเหตุผลไว้เผื่อไม่ใช่ Lot ที่ FIFO แนะนำ)
select public.pick_requisition_line(line.id, receipt_line.lot_id, test.location('MAIN'), line.required_quantity + 1, 'เต็มถุง',
  array['restricted/requisition_pick/2026-11/p' || line.sort_order || '.jpg'])
from public.material_requisition_lines as line
join public.non_po_receipt_lines as receipt_line on receipt_line.material_id = line.material_id
join public.non_po_receipts as receipt on receipt.id = receipt_line.receipt_id and receipt.reason_code = 'opening_balance'
where line.requisition_id = test.requisition('0001');
select test.assert(
  (select picked_line_count = line_count from public.v_material_requisitions where id = test.requisition('0001')),
  'จ่ายครบทุกรายการ');
create temporary table committed_before as
  select production_order_quantity as quantity from public.v_material_planning_requirements
  where material_id = (select material_id from public.material_requisition_lines where id = test.first_line());
grant select on committed_before to authenticated;
select test.assert((select quantity from committed_before) > 0, 'ก่อนส่งมอบ: ใบสั่งผลิตยังนับเป็นยอดกันไว้');

select test.as_user('07');
select test.expect_error($$select public.deliver_requisition(test.requisition('0001'))$$, '42501', 'ฝ่ายผลิตส่งมอบไม่ได้');
select test.as_user('04');
select public.deliver_requisition(test.requisition('0001'), 'มือถือคลัง');
select test.assert(
  (select status || '|' || wip_location_code from public.v_material_requisitions where id = test.requisition('0001'))
    = 'delivered|WIP-' || (select document_number from test_order)
    and (select count(*) from public.stock_movements where movement_type = 'issue' and production_order_id = (select id from test_order))
      = (select count(*) from test.bom_materials())
    and (select issue_status from public.v_production_order_issue_status where production_order_id = (select id from test_order)) = 'complete',
  'ส่งมอบ = movement คลังหลัก → WIP-MO ของใบสั่งผลิต · สถานะเบิก "ครบ"');
select test.assert(
  public.lot_location_balance(
    (select receipt_line.lot_id from public.non_po_receipt_lines as receipt_line
     join public.material_requisition_lines as line on line.material_id = receipt_line.material_id and line.id = test.first_line()
     join public.non_po_receipts as receipt on receipt.id = receipt_line.receipt_id and receipt.reason_code = 'opening_balance'),
    test.location('WIP-' || (select document_number from test_order)))
    = (select required_quantity + 1 from public.material_requisition_lines where id = test.first_line()),
  'ส่วนเกิน (เต็มถุง) อยู่ใน WIP ของใบสั่งผลิตนั้น');
select test.assert(
  coalesce((select production_order_quantity from public.v_material_planning_requirements
   where material_id = (select material_id from public.material_requisition_lines where id = test.first_line())), 0)
    = (select quantity from committed_before) - (select required_quantity from public.material_requisition_lines where id = test.first_line()),
  'เบิกแล้ว → ใบสั่งผลิตไม่นับเป็นยอดกันไว้ซ้ำ (แผนจองถูกใช้)');

-- ฝ่ายผลิตรับของ: ไม่ตรง → การ์ดผู้จัดการ → ปิดเรื่อง
select test.as_user('07');
select test.expect_error($$select public.receive_requisition(test.requisition('0001'), false)$$, '23514', 'รับไม่ตรงต้องระบุ');
select public.receive_requisition(test.requisition('0001'), false, 'ถุงแรกขาด 0.5 kg', 'มือถือผลิต');
select test.assert((select status from public.material_requisitions where id = test.requisition('0001')) = 'disputed', 'รับไม่ตรง → รอผู้จัดการ');
select test.expect_error($$select public.resolve_requisition_dispute(test.requisition('0001'), 'ok')$$, '42501', 'ฝ่ายผลิตปิดเรื่องเองไม่ได้');
select test.as_user('0a');
select public.resolve_requisition_dispute(test.requisition('0001'), 'ชั่งซ้ำแล้วตรง');
select test.assert(
  (select status from public.material_requisitions where id = test.requisition('0001')) = 'received'
    and (select dispute_resolved_by from public.material_requisitions where id = test.requisition('0001')) is not null,
  'ผู้จัดการปิดเรื่อง → รับแล้ว');

-- ใบเบิกเสริม (ผลิตขอ) + ยกเลิก
select test.as_user('07');
select test.expect_error(
  $$select public.create_supplementary_requisition((select id from test_order),
      jsonb_build_array(jsonb_build_object('material_id', (select test.bom_materials() limit 1), 'quantity', 5)), ' ')$$,
  '23514', 'เบิกเสริมต้องมีเหตุผล');
select public.create_supplementary_requisition((select id from test_order),
  jsonb_build_array(jsonb_build_object('material_id', (select test.bom_materials() limit 1), 'quantity', 5)), 'หกระหว่างผสม');
select test.assert(
  (select requisition_type || '|' || status from public.material_requisitions where id = test.requisition('0002')) = 'supplementary|requested',
  'ใบเบิกเสริม RQ-ปี-0002 รอจ่าย');
select test.as_user('06');
select public.cancel_requisition(test.requisition('0002'), 'ใช้ของใน WIP แทน');

-- สร้างอัตโนมัติเมื่อกิจกรรม "เบิก-ชั่ง" ถึงกำหนด (วันนี้)
insert into public.production_orders (sku_id, bom_id, planned_batch_count)
select sku_id, id, 1 from public.boms where status = 'active' and sku_id = (select id from public.skus where code = 'SKU-TEST-01');
insert into public.plan_activities (production_order_id, activity_type, planned_start, planned_end)
select id, 'dispense_weigh', now(), now() + interval '1 hour' from public.production_orders order by created_at desc limit 1;
select test.as_user('04');
select test.assert(public.create_due_requisitions() >= 1, 'กิจกรรมเบิก-ชั่งถึงกำหนด → สร้างใบเบิกอัตโนมัติ');
select test.assert(public.create_due_requisitions() = 0, 'เรียกซ้ำไม่สร้างซ้ำ');
select test.assert(
  exists (select 1 from public.material_requisitions where auto_created
          and production_order_id = (select id from public.production_orders order by created_at desc limit 1)),
  'ใบเบิกอัตโนมัติผูกใบสั่งผลิตที่ถึงกำหนด');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.material_requisitions$$, '42501', 'anon อ่านใบเบิกไม่ได้');
select test.expect_error($$select count(*) from public.non_po_receipts$$, '42501', 'anon อ่านรับเข้าไม่มี PO ไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
