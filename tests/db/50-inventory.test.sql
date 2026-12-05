-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 5: รับของ → QC → คลัง/WIP → คืน/ปรับยอด → FG
-- รันผ่าน: npm run test:db (ต่อจาก 10-40 — ใช้ผู้ใช้/สาร/SKU/PO ที่อนุมัติและนัดของเข้าไว้แล้ว)
--   ผู้ใช้: ...01 ผู้บริหาร · ...03 จัดซื้อ · ...04 คลัง · ...05 QC · ...07 ผลิต · ...0a ผู้จัดการโรงงาน
--   PO-ปีพ.ศ.-0001 (อนุมัติแล้ว): M-0001 150 kg · M-0002 120 kg · มีนัดของเข้า 1 นัด
-- ตัวเลขหลัก: รับ M-0001 148.5 (ขาด 1.5 = −1.00%) → QC ผ่าน → ย้าย 50 เข้า WIP → คืนชั่งได้ 49.8 (สูญเสีย 0.2)
--            → ปรับยอด 148.3→148.0 (0.20% ≤ 2% บันทึกเอง) → 148.0→140 (5.41% ต้องอนุมัติ)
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
create function test.material(code text) returns uuid language sql as $$
  select id from public.materials where materials.code = material.code
$$;
create function test.location(code text) returns uuid language sql as $$
  select id from public.storage_locations where storage_locations.code = location.code
$$;
create function test.lot(material_code text) returns uuid language sql as $$
  select id from public.lots where material_id = test.material(material_code) order by created_at limit 1
$$;
create function test.balance(material_code text, location_code text) returns numeric language sql as $$
  select public.lot_location_balance(test.lot(material_code), test.location(location_code))
$$;
create function test.shortage(code text) returns numeric language sql as $$
  select shortage_quantity from public.v_material_shortages where material_code = code
$$;
create function test.order_item(code text) returns uuid language sql as $$
  select item.id from public.purchase_order_items as item
  join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
  where purchase_order.status = 'approved' and item.material_id = test.material(code)
$$;
create function test.receipt() returns uuid language sql as $$
  select id from public.goods_receipts limit 1
$$;
grant execute on all functions in schema test to authenticated, anon;
-- ชุด 11 ปิดปุ่ม FG ชั่วคราวเป็นค่าเริ่มต้น — เทสต์ชุดนี้ยังทดสอบปุ่มชั่วคราว จึงเปิดก่อน
update public.inventory_settings set manual_fg_enabled = true;

create temporary table baseline as select test.shortage('M-0001') as shortage;
grant select on baseline to authenticated;

-- ---------------------------------------------------------------------
-- รับของเข้า (คลัง)
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('07');  -- ผลิต
select test.expect_error(
  $$select public.start_goods_receipt(id) from public.purchase_order_deliveries where status = 'scheduled'$$,
  '42501', 'ฝ่ายผลิตรับของไม่ได้');

select test.as_user('04');  -- คลัง
select public.start_goods_receipt(id) from public.purchase_order_deliveries where status = 'scheduled';
select public.start_goods_receipt(id) from public.purchase_order_deliveries where status = 'scheduled';  -- กดซ้ำได้ใบเดิม
select test.assert(
  (select count(*) from public.goods_receipts) = 1
    and (select document_number from public.goods_receipts) like 'GR-%-0001',
  'ใบรับของ GR-ปีพ.ศ.-0001 (กดเริ่มซ้ำได้ใบเดิม)');

select test.expect_error(
  $$select public.receive_purchase_lot(test.receipt(), test.order_item('M-0001'), 148.5)$$,
  '23514', 'รับของต้องมีรูป');
select test.expect_error(
  $$select public.receive_purchase_lot(test.receipt(), test.order_item('M-0001'), 148.5, 6, null, null, null,
      array['general/lot/2026-11/a.jpg'])$$,
  '23514', 'รูปถุงวัตถุดิบต้องอยู่ restricted/ (อาจเห็นชื่อสาร)');
select public.receive_purchase_lot(test.receipt(), test.order_item('M-0001'), 148.5, 6, 'TB2611A', current_date + 300,
  null, array['restricted/lot/2026-11/m1-a.jpg', 'restricted/lot/2026-11/m1-b.jpg'], 'มือถือคลัง');
select test.assert(
  (select lot_number from public.lots where id = test.lot('M-0001'))
    = 'M-0001-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM') || '-001'
    and (select status from public.lots where id = test.lot('M-0001')) = 'hold'
    and test.balance('M-0001', 'QC-HOLD') = 148.5,
  'Lot M-0001-ปีเดือน-001 เข้ากักกัน QC สถานะรอ QC');
select test.assert(
  (select array[ordered_quantity, received_quantity, difference_quantity, difference_percent]
     from public.v_purchase_order_receipt_progress where purchase_order_item_id = test.order_item('M-0001')) = array[150, 148.5, -1.5, -1.00]::numeric[],
  'สั่ง 150 รับ 148.5 → ขาด 1.5 (−1.00%)');
select test.assert(
  (select available_quantity || '|' || quarantine_quantity from public.v_material_stock where material_code = 'M-0001') = '0|148.5000',
  'ของในกักกันยังไม่นับเป็นยอดใช้ได้');
select test.assert(
  test.shortage('M-0001') = (select shortage from baseline) + 148.5,
  'รับแล้ว PO ค้างรับเหลือ 1.5 แต่ยังใช้ไม่ได้ (รอ QC) → สารที่ขาดเพิ่ม 148.5');

select public.receive_purchase_lot(test.receipt(), test.order_item('M-0002'), 120, 5, null, null, null,
  array['restricted/lot/2026-11/m2.jpg']);
select public.close_goods_receipt(test.receipt(), 'ครบ');
select test.assert(
  (select status from public.goods_receipts) = 'closed'
    and (select status from public.purchase_order_deliveries order by created_at limit 1) = 'received'
    and exists (select 1 from public.purchase_order_events where event_type = 'delivery_received' and note like '%2 Lot%'),
  'ปิดการรับ → นัดของเข้า "รับแล้ว" + ประวัติ PO');
select test.expect_error(
  $$select public.receive_purchase_lot(test.receipt(), test.order_item('M-0002'), 1, null, null, null, null, array['restricted/lot/2026-11/x.jpg'])$$,
  '23514', 'ปิดการรับแล้วรับเพิ่มไม่ได้');
select test.expect_error(
  $$insert into public.stock_movements (lot_id, movement_type, to_location_id, quantity)
    values (test.lot('M-0001'), 'adjust_in', test.location('MAIN'), 1)$$,
  '42501', 'เขียน movement ตรงไม่ได้ (ต้องผ่านฟังก์ชัน)');

-- ---------------------------------------------------------------------
-- QC รับเข้า
-- ---------------------------------------------------------------------
select test.expect_error(
  $$select public.record_qc_inspection(array[test.lot('M-0001')], true)$$, '42501', 'คลังกดผ่าน QC ไม่ได้');

select test.as_user('05');  -- QC
select test.assert(
  (select count(*) from public.v_qc_queue) = 2
    and (select photo_count from public.v_qc_queue where material_code = 'M-0001') = 2
    and (select material_name from public.v_qc_queue where material_code = 'M-0001') is not null,
  'คิว QC 2 Lot · เห็นรูปตอนรับ 2 รูป · QC เห็นชื่อสารจริง');
select test.expect_error(
  $$select public.record_qc_inspection(array[test.lot('M-0001'), test.lot('M-0002')], false, null, '[]', '[]', 'เปียก')$$,
  '23514', 'ไม่ผ่านต้องทีละ Lot');
select test.expect_error(
  $$select public.record_qc_inspection(array[test.lot('M-0002')], false)$$, '23514', 'ไม่ผ่านต้องมีเหตุผล');

-- แม่แบบเวอร์ชันใหม่: ความชื้น ≤ 6 บังคับ + รูปบังคับ
select public.save_qc_form_template('receiving', 'QC รับเข้า', jsonb_build_array(
  jsonb_build_object('label', 'ความชื้น', 'field_type', 'number', 'unit', '%', 'max_value', 6, 'is_required', true),
  jsonb_build_object('label', 'สภาพถุง', 'field_type', 'choice', 'options', jsonb_build_array('ปกติ', 'ฉีกขาด')),
  jsonb_build_object('label', 'รูปถ่าย', 'field_type', 'photo', 'is_required', true)));
create temporary table qc_template as
  select id, (select id from public.qc_form_fields where template_id = t.id and label = 'ความชื้น') as moisture_id
  from public.qc_form_templates as t where checkpoint = 'receiving' and is_active;
grant select on qc_template to authenticated;
select test.assert(
  (select version from public.qc_form_templates where checkpoint = 'receiving' and is_active) = 2
    and (select count(*) from public.qc_form_templates where checkpoint = 'receiving') = 2,
  'แก้ฟอร์ม = เวอร์ชันใหม่ (v1 ยังอยู่ให้ผลตรวจเดิมอ้างอิง)');
select test.expect_error(
  $$select public.record_qc_inspection(array[test.lot('M-0002')], true, (select id from qc_template),
      jsonb_build_array(jsonb_build_object('field_id', (select moisture_id from qc_template), 'value_number', 6.4)),
      '[]', null, array['restricted/qc_inspection/2026-11/q1.jpg'])$$,
  '23514', 'ความชื้น 6.4 > 6 → กดผ่านไม่ได้');
select test.expect_error(
  $$select public.record_qc_inspection(array[test.lot('M-0002')], true, (select id from qc_template),
      jsonb_build_array(jsonb_build_object('field_id', (select moisture_id from qc_template), 'value_number', 5)))$$,
  '23514', 'ฟอร์มบังคับรูป');
select test.expect_error(
  $$select public.record_qc_inspection(array[test.lot('M-0002')], true, (select id from qc_template), '[]', '[]', null,
      array['restricted/qc_inspection/2026-11/q0.jpg'])$$,
  '23514', 'ช่องบังคับ (ความชื้น) ต้องกรอก');
select public.record_qc_inspection(array[test.lot('M-0002')], false, (select id from qc_template),
  jsonb_build_array(jsonb_build_object('field_id', (select moisture_id from qc_template), 'value_number', 6.4)),
  jsonb_build_array(jsonb_build_object('label', 'สีผง', 'value_text', 'เหลืองผิดปกติ')),
  'ความชื้นเกิน', array['restricted/qc_inspection/2026-11/q2.jpg'], 'แท็บเล็ต QC');
select test.assert(
  (select status from public.lots where id = test.lot('M-0002')) = 'rejected'
    and test.balance('M-0002', 'QC-HOLD') = 120
    and (select count(*) from public.qc_inspection_values where label = 'สีผง' and field_id is null) = 1
    and (select device from public.qc_inspections where result = 'failed') = 'แท็บเล็ต QC',
  'ไม่ผ่าน → ค้างกักกัน · เก็บช่องที่ QC เพิ่มเอง · บันทึกอุปกรณ์');

select public.record_qc_inspection(array[test.lot('M-0001')], true, null, '[]', '[]', null, null, 'มือถือ QC');
select test.assert(
  (select status from public.lots where id = test.lot('M-0001')) = 'released'
    and test.balance('M-0001', 'QC-HOLD') = 0 and test.balance('M-0001', 'MAIN') = 148.5
    and (select fifo_rank from public.v_stock_lots where lot_id = test.lot('M-0001') and location_code = 'MAIN') = 1,
  'ผ่าน → ย้ายกักกัน → คลังหลัก 148.5 · FIFO ลำดับ 1');
select test.assert(test.shortage('M-0001') = (select shortage from baseline), 'ผ่าน QC แล้วนับเป็นยอดใช้ได้ → สารที่ขาดกลับเท่าเดิม');
select test.expect_error(
  $$select public.record_qc_inspection(array[test.lot('M-0001')], true)$$, '23514', 'ตรวจซ้ำ Lot ที่ผ่านแล้วไม่ได้');
select test.expect_error(
  $$select public.return_lot_to_supplier(test.lot('M-0002'), 'คืน')$$, '42501', 'QC ส่งคืน Supplier เองไม่ได้');

select test.as_user('03');  -- จัดซื้อ
select test.expect_error(
  $$select public.return_lot_to_supplier(test.lot('M-0002'), ' ')$$, '23514', 'ส่งคืนต้องมีหมายเหตุ');
select public.return_lot_to_supplier(test.lot('M-0002'), 'ใบคืน RT-01', 'มือถือจัดซื้อ');
select test.assert(
  test.balance('M-0002', 'QC-HOLD') = 0
    and exists (select 1 from public.stock_movements where movement_type = 'return_to_supplier' and quantity = 120),
  'ส่งคืน Supplier = movement ออกจากกักกัน');

-- ---------------------------------------------------------------------
-- ความลับ: ชื่อสาร + รูป restricted/
-- ---------------------------------------------------------------------
select test.as_user('07');  -- ผลิต
select test.assert(
  (select material_name from public.v_stock_lots where lot_id = test.lot('M-0001')) is null
    and (select material_code from public.v_stock_lots where lot_id = test.lot('M-0001')) = 'M-0001'
    and (select count(*) from public.attachments) = 0,
  'ฝ่ายผลิตเห็นแค่ Code · ไม่เห็นรูปถุง/QC (restricted)');
select test.as_user('04');  -- คลัง
select test.assert(
  (select material_name from public.v_stock_lots where lot_id = test.lot('M-0001')) = 'วิตามินซี'
    and (select count(*) from public.attachments) >= 4,
  'คลังเห็นชื่อสารจริงและรูป');
reset role;
insert into storage.objects (bucket_id, name) values
  ('erp-attachments', 'restricted/lot/2026-11/m1-a.jpg'), ('erp-attachments', 'general/fg_lot/2026-11/b.jpg');
set role authenticated;
select test.as_user('07');
select test.assert((select count(*) from storage.objects) = 1, 'ไฟล์ restricted/ ฝ่ายผลิตเปิดไม่ได้ (เห็นเฉพาะ general/)');
select test.as_user('04');
select test.assert((select count(*) from storage.objects) = 2, 'คลังเปิดไฟล์ได้ทั้งหมด');

-- ---------------------------------------------------------------------
-- ย้ายห้อง · คืนจาก WIP
-- ---------------------------------------------------------------------
insert into public.storage_locations (code, name, location_type) values ('WIP-T1', 'WIP ทดสอบ 1', 'wip'), ('WIP-T2', 'WIP ทดสอบ 2', 'wip');
select public.transfer_stock(test.lot('M-0001'), test.location('MAIN'), test.location('WIP-T1'), 50, 'เบิกทดสอบ');
select test.assert(test.balance('M-0001', 'MAIN') = 98.5 and test.balance('M-0001', 'WIP-T1') = 50, 'ย้าย 50 คลังหลัก → WIP');
select test.expect_error(
  $$select public.transfer_stock(test.lot('M-0001'), test.location('WIP-T1'), test.location('MAIN'), 51, 'เกิน')$$,
  '23514', 'ยอดต้นทางไม่พอ');
select test.expect_error(
  $$select public.transfer_stock(test.lot('M-0001'), test.location('WIP-T1'), test.location('WIP-T2'), 1, 'ย้าย WIP')$$,
  '42501', 'คลังย้าย WIP → WIP เองไม่ได้ (ผู้จัดการ)');
select test.expect_error(
  $$select public.return_from_wip(test.lot('M-0001'), test.location('WIP-T1'), test.location('MAIN'), 49.8, 'เหลือจากปิด Batch')$$,
  '23514', 'คืนของต้องมีรูป');
select test.expect_error(
  $$select public.return_from_wip(test.lot('M-0001'), test.location('WIP-T1'), test.location('MAIN'), 50.1, 'เหลือ',
      null, array['restricted/stock_movement/2026-11/r0.jpg'])$$,
  '23514', 'ชั่งได้มากกว่าระบบ → ใช้ปรับยอด');
create temporary table returned as
  select public.return_from_wip(test.lot('M-0001'), test.location('WIP-T1'), test.location('MAIN'), 49.8, 'เหลือจากปิด Batch',
    null, array['restricted/stock_movement/2026-11/r1.jpg'], 'มือถือคลัง') as loss;
grant select on returned to authenticated;
select test.assert(
  (select loss from returned) = 0.2
    and test.balance('M-0001', 'MAIN') = 148.3 and test.balance('M-0001', 'WIP-T1') = 0
    and exists (select 1 from public.stock_movements where movement_type = 'production_loss' and quantity = 0.2),
  'คืน 49.8 เข้า Lot เดิม · ส่วนต่าง 0.2 = สูญเสียระหว่างผลิต');

-- ---------------------------------------------------------------------
-- ปรับยอด (เกณฑ์ 2%)
-- ---------------------------------------------------------------------
select public.request_stock_adjustment(test.lot('M-0001'), test.location('MAIN'), 148.0, 'weighing_error', null,
  array['restricted/stock_adjustment/2026-11/a1.jpg']);
select test.assert(
  (select status || '|' || difference_percent from public.stock_adjustments order by created_at desc limit 1) = 'applied|0.20'
    and test.balance('M-0001', 'MAIN') = 148.0,
  'ต่าง 0.3 (0.20%) ≤ 2% → คลังบันทึกเองทันที');
select public.request_stock_adjustment(test.lot('M-0001'), test.location('MAIN'), 140, 'other', 'นับใหม่ทั้งชั้น',
  array['restricted/stock_adjustment/2026-11/a2.jpg'], 'มือถือคลัง');
select test.assert(
  (select status || '|' || difference_percent from public.stock_adjustments order by created_at desc limit 1) = 'pending_approval|5.41'
    and test.balance('M-0001', 'MAIN') = 148.0,
  'ต่าง 8 (5.41%) > 2% → รออนุมัติ ยอดยังไม่เปลี่ยน');
select test.expect_error(
  $$select public.decide_stock_adjustment(id, true) from public.stock_adjustments where status = 'pending_approval'$$,
  '42501', 'คลังอนุมัติปรับยอดเองไม่ได้');
select test.expect_error(
  $$select public.request_stock_adjustment(test.lot('M-0001'), test.location('MAIN'), 1, 'other', null,
      array['restricted/stock_adjustment/2026-11/a3.jpg'])$$,
  '23514', 'สาเหตุ "อื่น ๆ" ต้องระบุ');

select test.as_user('0a');  -- ผู้จัดการโรงงาน
select public.decide_stock_adjustment(id, true, 'ตรวจแล้ว', 'iPad ผู้จัดการ') from public.stock_adjustments where status = 'pending_approval';
select test.assert(
  test.balance('M-0001', 'MAIN') = 140
    and (select decision_device from public.stock_adjustments where decided_by is not null) = 'iPad ผู้จัดการ',
  'ผู้จัดการอนุมัติ → ปรับเป็น 140 · บันทึกชื่อ เวลา อุปกรณ์');
select public.request_stock_adjustment(test.lot('M-0001'), test.location('MAIN'), 100, 'other', 'ผู้จัดการนับเอง',
  array['restricted/stock_adjustment/2026-11/a4.jpg']);
select test.expect_error(
  $$select public.decide_stock_adjustment(id, true) from public.stock_adjustments where status = 'pending_approval'$$,
  '42501', 'อนุมัติคำขอของตัวเองไม่ได้');
select test.as_user('01');  -- ผู้บริหาร
select test.expect_error(
  $$select public.decide_stock_adjustment(id, false) from public.stock_adjustments where status = 'pending_approval'$$,
  '23514', 'ไม่อนุมัติต้องมีเหตุผล');
select public.decide_stock_adjustment(id, false, 'นับใหม่อีกรอบ') from public.stock_adjustments where status = 'pending_approval';
select test.assert(test.balance('M-0001', 'MAIN') = 140, 'ไม่อนุมัติ → ยอดไม่เปลี่ยน');

select test.as_user('04');  -- คลัง: หกเสียหาย 0.5 → ห้องของเสีย
select public.request_stock_adjustment(test.lot('M-0001'), test.location('MAIN'), 139.5, 'damaged', null,
  array['restricted/stock_adjustment/2026-11/a5.jpg']);
select test.assert(
  test.balance('M-0001', 'MAIN') = 139.5 and test.balance('M-0001', 'SCRAP') = 0.5,
  'เสียหาย/หก → ย้ายเข้าห้องของเสีย/ทำลาย (ไม่หายเฉย ๆ)');
select test.assert(
  (select available_quantity from public.v_material_stock where material_code = 'M-0001') = 139.5
    and (select free_quantity from public.v_material_stock where material_code = 'M-0001')
      = 139.5 - (select committed_quantity from public.v_material_stock where material_code = 'M-0001'),
  'ว่าง = ใช้ได้ − กันไว้');

-- movement แก้/ลบไม่ได้แม้เป็นผู้ดูแล
reset role;
select test.expect_error($$update public.stock_movements set quantity = 1$$, '23514', 'movement แก้ไม่ได้');
select test.expect_error($$delete from public.stock_movements$$, '23514', 'movement ลบไม่ได้');
set role authenticated;

select test.as_user('01');
update public.materials set reorder_point = 200 where code = 'M-0001';
select test.assert(
  (select is_below_reorder from public.v_material_stock where material_code = 'M-0001'),
  'ใช้ได้ 139.5 < จุดสั่ง 200 → เตือนต่ำกว่าจุดสั่ง');

-- ---------------------------------------------------------------------
-- FG ชั่วคราว: รับ → QC FG → ส่งออก → นับสิ้นวัน
-- ---------------------------------------------------------------------
select test.as_user('07');
select test.expect_error(
  $$select public.receive_fg_lot((select id from public.skus where code = 'SKU-TEST-01'), 3::smallint, 2, null, null, null,
      array['general/fg_lot/2026-11/f.jpg'])$$,
  '42501', 'ฝ่ายผลิตรับ FG เข้าคลังไม่ได้');
select test.as_user('04');
select public.receive_fg_lot((select id from public.skus where code = 'SKU-TEST-01'), 3::smallint, 2, null, 'B-001-1',
  'แพ็คเสร็จ', array['general/fg_lot/2026-11/f1.jpg'], 'มือถือคลัง');
select test.assert(
  (select lot_number || '|' || status from public.lots where lot_kind = 'fg')
    = 'FG-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM') || '-000-01|hold'
    and (select array[current_quantity, in_today, hold_quantity] from public.v_fg_stock_summary) = array[1800, 1800, 1800]::numeric[],
  '2 ลัง (ลังละ 900 ซอง) = 1,800 ซอง · Lot FG-ปีเดือน-000-01 รอ QC FG');
select test.expect_error(
  $$select public.request_fg_dispatch(id, 900, 'customer') from public.lots where lot_kind = 'fg'$$, '23514', 'ยังไม่ผ่าน QC FG ขอส่งไม่ได้');

select test.as_user('05');  -- QC FG ด้วยฟอร์มตัวเดียวกัน
select public.record_qc_inspection(array[lot.id], true, template.id,
  jsonb_build_array(jsonb_build_object('field_id', field.id, 'value_text', 'ปกติ')), '[]', null,
  array['general/qc_inspection/2026-11/fg.jpg'])
from public.lots as lot, public.qc_form_templates as template
join public.qc_form_fields as field on field.template_id = template.id and field.field_type = 'choice'
where lot.lot_kind = 'fg' and template.checkpoint = 'fg_release' and template.is_active;
select test.assert(
  (select status from public.lots where lot_kind = 'fg') = 'released'
    and (select ready_quantity from public.v_fg_stock_summary) = 1800
    and not exists (select 1 from public.stock_movements as movement join public.lots as lot on lot.id = movement.lot_id
                    where lot.lot_kind = 'fg' and movement.movement_type = 'qc_release'),
  'QC FG ผ่าน → "พร้อมส่ง" (อยู่คลัง FG เดิม ไม่ย้ายห้อง)');

select test.as_user('04');
-- ชุด 6: ส่งออก FG ด้วยมือ = ขอ → ผู้จัดการ/ผู้บริหารอนุมัติ (คำตอบ PR #9 ข้อ 3)
select test.expect_error(
  $$select public.dispatch_fg(id, 900, 'customer') from public.lots where lot_kind = 'fg'$$, '42501', 'ส่งออก FG ตรงไม่ได้ ต้องขออนุมัติ');
select public.request_fg_dispatch(id, 900, 'customer', 'ส่งลูกค้าทดสอบ', array['general/fg_dispatch_request/2026-11/d.jpg'], 'มือถือคลัง')
from public.lots where lot_kind = 'fg';
select test.expect_error(
  $$select public.request_fg_dispatch(id, 901, 'customer') from public.lots where lot_kind = 'fg'$$, '23514', 'ขอซ้อนเกินยอด (1,800 − รอ 900) ไม่ได้');
select test.assert((select current_quantity from public.v_fg_stock_summary) = 1800, 'ยังไม่อนุมัติ → ยอด FG ไม่เปลี่ยน');
select test.expect_error(
  $$select public.decide_fg_dispatch(id, true) from public.fg_dispatch_requests$$, '42501', 'คลังอนุมัติส่งออก FG เองไม่ได้');
select test.as_user('0a');  -- ผู้จัดการอนุมัติ
select public.decide_fg_dispatch(id, true, 'ตรวจแล้ว', 'iPad ผู้จัดการ') from public.fg_dispatch_requests;
select test.assert(
  (select status || '|' || decision_device from public.fg_dispatch_requests) = 'approved|iPad ผู้จัดการ'
    and (select stock_movement_id from public.fg_dispatch_requests) is not null,
  'ผู้จัดการอนุมัติ → ตัด FG + บันทึกชื่อ เวลา อุปกรณ์');
select test.as_user('04');
select test.assert(
  (select array[opening_quantity, in_today, out_today, current_quantity] from public.v_fg_stock_summary)
    = array[0, 1800, 900, 900]::numeric[],
  'สรุป FG วันนี้: ยกมา 0 · เข้า 1,800 · ออก 900 · คงเหลือ 900');
select test.expect_error(
  $$select public.confirm_fg_count(jsonb_build_array(jsonb_build_object('sku_id', (select id from public.skus where code = 'SKU-TEST-01'), 'counted_base_units', 800)))$$,
  '23514', 'นับไม่ตรง → ยืนยันไม่ได้ (ต้องปรับยอดก่อน)');
select public.confirm_fg_count(
  jsonb_build_array(jsonb_build_object('sku_id', (select id from public.skus where code = 'SKU-TEST-01'), 'counted_base_units', 900)),
  'สิ้นวัน', 'มือถือคลัง');
select test.assert(
  (select count(*) from public.v_fg_stock_confirmations where counted_base_units = 900 and confirmed_by_name is not null) = 1
    and (select last_confirmed_at from public.v_fg_stock_summary) is not null,
  'ยืนยันยอดสิ้นวัน: บันทึกผู้ยืนยัน + เวลา (ไม่สร้าง movement)');

-- ตั้งค่า: ผู้บริหารปิดปุ่ม FG ชั่วคราว · คลังแก้ตั้งค่าไม่ได้
update public.inventory_settings set manual_fg_enabled = false;
select test.assert((select manual_fg_enabled from public.inventory_settings), 'คลังแก้ตั้งค่าคลังไม่ได้ (RLS)');
select test.as_user('01');
update public.inventory_settings set manual_fg_enabled = false;
select test.as_user('04');
select test.expect_error(
  $$select public.receive_fg_lot((select id from public.skus where code = 'SKU-TEST-01'), 1::smallint, 10, null, null, null,
      array['general/fg_lot/2026-11/f2.jpg'])$$,
  '23514', 'ปิดปุ่ม FG ชั่วคราวแล้ว → รับ FG ด้วยมือไม่ได้');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.lots$$, '42501', 'anon อ่าน Lot ไม่ได้');
select test.expect_error($$select count(*) from public.v_material_stock$$, '42501', 'anon อ่านยอดสต็อกไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
