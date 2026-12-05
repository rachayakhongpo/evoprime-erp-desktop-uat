-- =====================================================================
-- เทสต์ฐานข้อมูลชุด 7: ใบเบิกส่งมอบหลายรอบ · ปิดยอดค้าง · สร้างล่วงหน้า N วันทำการ · ยกเลิกอัตโนมัติ · ราคาซื้อเงินสด
-- รันผ่าน: npm run test:db (ต่อจาก 10-60 — ใช้ SKU-TEST-01 + Lot ยกยอดตั้งต้นจาก 60 ที่ผ่าน QC แล้ว)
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
create function test.new_order(batches integer) returns uuid language sql as $$
  insert into public.production_orders (sku_id, bom_id, planned_batch_count)
  select sku_id, id, batches from public.boms
  where status = 'active' and sku_id = (select id from public.skus where code = 'SKU-TEST-01')
  returning id
$$;
create function test.planned_requisition(order_id uuid) returns uuid language sql as $$
  select id from public.material_requisitions
  where production_order_id = order_id and requisition_type = 'planned' and status <> 'cancelled'
$$;
-- Lot ยกยอดตั้งต้น (ชุด 60) ของสารในรายการ
create function test.opening_lot(material uuid) returns uuid language sql as $$
  select line.lot_id from public.non_po_receipt_lines as line
  join public.non_po_receipts as receipt on receipt.id = line.receipt_id and receipt.reason_code = 'opening_balance'
  where line.material_id = material
$$;
create function test.pick_line(line_id uuid) returns void language sql as $$
  select public.pick_requisition_line(line.id, test.opening_lot(line.material_id), test.location('MAIN'), line.required_quantity,
    'ทดสอบ', array['restricted/requisition_pick/2026-12/' || line.id::text || '.jpg'])
  from public.material_requisition_lines as line where line.id = pick_line.line_id;
  select null::void
$$;
create function test.req_status(requisition uuid) returns text language sql as $$
  select status from public.material_requisitions where id = requisition
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---------------------------------------------------------------------
-- ส่งมอบหลายรอบในใบเดียว
-- ---------------------------------------------------------------------
set role authenticated;
select test.as_user('06');  -- วางแผน
create temporary table rounds_order as select test.new_order(1) as id;
grant select on rounds_order to authenticated;
select public.create_requisition_from_order((select id from rounds_order));
create temporary table rounds_lines as
  select line.id, row_number() over (order by line.sort_order) as position_number
  from public.material_requisition_lines as line
  where line.requisition_id = test.planned_requisition((select id from rounds_order));
grant select on rounds_lines to authenticated;
select test.assert((select count(*) from rounds_lines) >= 2, 'ใบเบิกมีอย่างน้อย 2 รายการ (เทสต์ส่งมอบบางส่วน)');

select test.as_user('04');  -- คลัง: จ่ายรายการแรก → ส่งมอบรอบ 1
select test.pick_line(id) from rounds_lines where position_number = 1;
select public.deliver_requisition(test.planned_requisition((select id from rounds_order)), 'มือถือคลัง');
select test.assert(
  test.req_status(test.planned_requisition((select id from rounds_order))) = 'partially_delivered'
    and (select round_count || '|' || pending_receipt_round_count || '|' || delivered_line_count
         from public.v_material_requisitions where id = test.planned_requisition((select id from rounds_order))) = '1|1|1',
  'ส่งมอบรอบ 1 (1 รายการ) → "ส่งมอบบางส่วน" ใบยังเปิด');
select test.expect_error(
  $$select public.deliver_requisition(test.planned_requisition((select id from rounds_order)))$$,
  '23514', 'ไม่มีของที่จ่ายรอส่งมอบ → ส่งมอบรอบใหม่ไม่ได้');

select test.as_user('07');  -- ผลิตรับรอบ 1
select public.receive_requisition(test.planned_requisition((select id from rounds_order)), true, null, 'มือถือผลิต');
select test.assert(
  test.req_status(test.planned_requisition((select id from rounds_order))) = 'partially_delivered'
    and (select status from public.material_requisition_deliveries
         where requisition_id = test.planned_requisition((select id from rounds_order)) and round_number = 1) = 'received',
  'รับรอบ 1 แล้ว ใบยังรอจ่ายส่วนที่เหลือ');
select test.expect_error(
  $$select public.receive_requisition(test.planned_requisition((select id from rounds_order)), true)$$,
  '23514', 'ไม่มีรอบที่รอรับ');

select test.as_user('04');  -- จ่ายรายการที่เหลือ → รอบ 2
select test.pick_line(id) from rounds_lines where position_number > 1;
select public.deliver_requisition(test.planned_requisition((select id from rounds_order)));
select test.assert(
  test.req_status(test.planned_requisition((select id from rounds_order))) = 'delivered'
    and (select max(round_number) from public.material_requisition_deliveries
         where requisition_id = test.planned_requisition((select id from rounds_order))) = 2
    and (select count(distinct round_number) from public.v_requisition_picks as pick
         join rounds_lines on rounds_lines.id = pick.line_id) = 2,
  'จ่ายครบ → ส่งมอบรอบ 2 → "ส่งมอบแล้ว รอรับ"');
select test.as_user('07');
select public.receive_requisition(test.planned_requisition((select id from rounds_order)), false, 'รอบ 2 ขาด 1 ถุง');
select test.assert(test.req_status(test.planned_requisition((select id from rounds_order))) = 'disputed', 'รับรอบ 2 ไม่ตรง → รอผู้จัดการ');
select test.as_user('0a');
select public.resolve_requisition_dispute(test.planned_requisition((select id from rounds_order)), 'ชั่งซ้ำแล้วตรง');
select test.assert(test.req_status(test.planned_requisition((select id from rounds_order))) = 'received', 'ปิดเรื่อง → รับครบ');

-- ---------------------------------------------------------------------
-- ปิดยอดค้าง (ของไม่มา)
-- ---------------------------------------------------------------------
select test.as_user('06');
create temporary table short_order as select test.new_order(1) as id;
grant select on short_order to authenticated;
select public.create_requisition_from_order((select id from short_order));
select test.expect_error(
  $$select public.close_requisition_remaining(test.planned_requisition((select id from short_order)), 'ของไม่มา')$$,
  '23514', 'ยังไม่ส่งมอบเลย → ปิดยอดค้างไม่ได้ (ใช้ยกเลิก)');
select test.as_user('04');
select test.pick_line(line.id) from public.material_requisition_lines as line
where line.requisition_id = test.planned_requisition((select id from short_order)) and line.sort_order = 1;
select public.deliver_requisition(test.planned_requisition((select id from short_order)));
-- จ่ายค้างอีกรายการแต่ยังไม่ส่งมอบ
select test.pick_line(line.id) from public.material_requisition_lines as line
where line.requisition_id = test.planned_requisition((select id from short_order)) and line.sort_order = 2;
select test.expect_error(
  $$select public.close_requisition_remaining(test.planned_requisition((select id from short_order)), 'ของไม่มา')$$,
  '42501', 'คลังปิดยอดค้างเองไม่ได้');
select test.as_user('06');
select public.close_requisition_remaining(test.planned_requisition((select id from short_order)), 'PK ไม่มา ใช้ของใน WIP แทน');
select test.assert(
  test.req_status(test.planned_requisition((select id from short_order))) = 'delivered'
    and (select staged_pick_count from public.v_material_requisitions
         where id = test.planned_requisition((select id from short_order))) = 0,
  'ปิดยอดค้าง → ถือว่าครบ (รอผลิตรับรอบที่ส่งแล้ว) · ของที่จ่ายค้างยังไม่ส่งมอบถูกปล่อยคืน');

-- ---------------------------------------------------------------------
-- สร้างล่วงหน้า N วันทำการ + ยกเลิกอัตโนมัติ
-- ---------------------------------------------------------------------
create temporary table lead_order as select test.new_order(1) as id;
grant select on lead_order to authenticated;
-- งานเบิก-ชั่งอีก 4 วัน (เกินช่วงล่วงหน้า 1-3 วันทำการเสมอ ถ้าไม่ข้ามวันอาทิตย์หลายครั้ง)
insert into public.plan_activities (production_order_id, activity_type, planned_start, planned_end)
select id, 'dispense_weigh', now() + interval '5 days', now() + interval '5 days 1 hour' from lead_order;
select public.create_due_requisitions();
select test.assert(test.planned_requisition((select id from lead_order)) is null, 'งานอีก 5 วัน (ตั้ง 1 วัน) → ยังไม่สร้าง');
reset role;
update public.inventory_settings set requisition_lead_days = 0;
update public.plan_activities set planned_start = public.requisition_due_cutoff() - interval '1 minute',
  planned_end = public.requisition_due_cutoff() + interval '1 hour'
where production_order_id = (select id from lead_order);
set role authenticated;
select test.as_user('04');
select public.create_due_requisitions();
select test.assert(
  (select auto_created from public.material_requisitions where id = test.planned_requisition((select id from lead_order))),
  'งานเริ่มก่อนเส้นตาย → สร้างใบเบิกอัตโนมัติ');
reset role;
select test.assert(
  public.requisition_due_cutoff() = ((now() at time zone 'Asia/Bangkok')::date + 1)::timestamp at time zone 'Asia/Bangkok',
  'ตั้ง 0 วัน → เส้นตาย = สิ้นวันนี้ (เวลาไทย)');
update public.inventory_settings set requisition_lead_days = 1;
select test.assert(
  public.requisition_due_cutoff() >= ((now() at time zone 'Asia/Bangkok')::date + 2)::timestamp at time zone 'Asia/Bangkok',
  'ตั้ง 1 วันทำการ → เส้นตายอย่างน้อยสิ้นวันพรุ่งนี้ (ข้ามวันอาทิตย์)');
-- วางแผนเลื่อนงานออกไป → ระบบยกเลิกใบเบิกอัตโนมัติที่ยังไม่ได้จ่าย
update public.plan_activities set planned_start = now() + interval '10 days', planned_end = now() + interval '10 days 1 hour'
where production_order_id = (select id from lead_order);
set role authenticated;
select test.as_user('04');
create temporary table moved_requisition as
  select id from public.material_requisitions where production_order_id = (select id from lead_order);
grant select on moved_requisition to authenticated;
select public.create_due_requisitions();
select test.assert(
  (select status || '|' || cancel_reason from public.material_requisitions where id = (select id from moved_requisition))
    like 'cancelled|แผน "เบิก-ชั่ง" ถูกเลื่อน%',
  'แผนเบิก-ชั่งเลื่อน → ระบบยกเลิกใบเบิกอัตโนมัติ');

-- ใบสั่งผลิตยกเลิก → ใบเบิกที่รอจ่าย (แม้สร้างเอง) ถูกยกเลิก
select test.as_user('06');
create temporary table cancel_order as select test.new_order(1) as id;
grant select on cancel_order to authenticated;
select public.create_requisition_from_order((select id from cancel_order));
create temporary table cancel_requisition_row as select test.planned_requisition((select id from cancel_order)) as id;
grant select on cancel_requisition_row to authenticated;
reset role;  -- ยกเลิกใบสั่งผลิต (หน้าใบสั่งผลิตทำผ่านฟังก์ชันเปลี่ยนสถานะ — ที่นี่จำลองผลลัพธ์)
update public.production_orders set status = 'cancelled', cancel_reason = 'ลูกค้ายกเลิก' where id = (select id from cancel_order);
set role authenticated;
select test.as_user('0a');
select public.create_due_requisitions();
select test.assert(
  (select status from public.material_requisitions where id = (select id from cancel_requisition_row)) = 'cancelled',
  'ใบสั่งผลิตยกเลิก → ใบเบิกที่รอจ่ายถูกยกเลิก');

-- ---------------------------------------------------------------------
-- ซื้อเงินสดด่วน → ราคาซื้อล่าสุด
-- ---------------------------------------------------------------------
select test.as_user('04');
create temporary table cash_material as
  select (select material_id from public.non_po_receipt_lines limit 1) as id;
grant select on cash_material to authenticated;
select public.create_non_po_receipt('cash_purchase', jsonb_build_array(jsonb_build_object(
  'material_id', (select id from cash_material), 'quantity', 25, 'unit_cost', 48.5,
  'photo_paths', jsonb_build_array('restricted/lot/2026-12/cash48.jpg'))));
select public.create_non_po_receipt('supplier_sample', jsonb_build_array(jsonb_build_object(
  'material_id', (select id from cash_material), 'quantity', 1, 'unit_cost', 1,
  'photo_paths', jsonb_build_array('restricted/lot/2026-12/sample1.jpg'))));
select test.as_user('0a');
select public.decide_non_po_receipt(id, true) from public.non_po_receipts where status = 'pending_approval';
select test.as_user('03');  -- จัดซื้อเห็นราคา
select test.assert(
  (select unit_price from public.v_material_latest_prices
   where material_id = (select id from cash_material) and price_type = 'last_purchase') = 48.5,
  'ซื้อเงินสดอนุมัติแล้ว → ราคาซื้อล่าสุด 48.5 (ตัวอย่างจาก Supplier ไม่อัปเดต)');
reset role;

set role anon;
select test.expect_error($$select count(*) from public.material_requisition_deliveries$$, '42501', 'anon อ่านรอบส่งมอบไม่ได้');
reset role;

set client_min_messages = warning;
drop schema test cascade;
\echo '  ✓ ผ่านทั้งหมด'
