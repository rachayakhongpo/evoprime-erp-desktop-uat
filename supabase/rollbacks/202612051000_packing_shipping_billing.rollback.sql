-- ถอย migration 24: แพ็ค/ส่ง + การเงินเบื้องต้น
-- คำเตือน: แพ็ค ใบส่งของ ใบวางบิล ราคาขายต่อ PO ข้อมูลบริษัท จะหาย
--          movement แพ็ค (pack_out + รับ FG จากแพ็ค) และ movement ปล่อยของตามใบส่งของถูกลบ → ยอด WIP-FG/FG กลับเป็นก่อนแพ็ค/ส่ง
--          Lot FG ที่เกิดจากแพ็คถูกลบ (รวมผล QC FG) · พนักงานตำแหน่ง "การเงิน" จะไม่มีตำแหน่ง · สถานะใบสั่งผลิตไม่ย้อนกลับ
begin;
drop view if exists public.v_unbilled_delivery_notes;
drop view if exists public.v_billing_note_items;
drop view if exists public.v_billing_notes;
drop view if exists public.v_delivery_note_items;
drop view if exists public.v_delivery_notes;
drop view if exists public.v_fg_available_lots;
drop view if exists public.v_fg_lot_trace;
drop view if exists public.v_packing_runs;
drop view if exists public.v_packing_queue;

-- PO ลูกค้า / ต้นทุนจริง: กลับเป็นแบบชุด 10
drop view if exists public.v_customer_po_item_progress;
create view public.v_customer_po_item_progress
with (security_invoker = true)
as
select
  item.id as customer_po_item_id,
  item.customer_po_id,
  item.sku_id,
  item.ordered_base_units,
  coalesce(sum(production_order.planned_batch_count * bom.output_base_units_per_batch)
    filter (where production_order.status <> 'cancelled'), 0) as planned_base_units,
  item.ordered_base_units - coalesce(sum(production_order.planned_batch_count * bom.output_base_units_per_batch)
    filter (where production_order.status <> 'cancelled'), 0) as remaining_base_units,
  coalesce((
    select sum(closure.produced_units)
    from public.batch_closures as closure
    join public.production_batches as batch on batch.id = closure.batch_id
    join public.production_orders as produced_order on produced_order.id = batch.production_order_id
    where produced_order.customer_po_item_id = item.id and produced_order.status <> 'cancelled'
  ), 0) as produced_base_units
from public.customer_po_items as item
left join public.production_orders as production_order on production_order.customer_po_item_id = item.id
left join public.boms as bom on bom.id = production_order.bom_id
group by item.id;
revoke all on public.v_customer_po_item_progress from anon, public;
grant select on public.v_customer_po_item_progress to authenticated;
drop view if exists public.v_batch_actual_costs;
create view public.v_batch_actual_costs
with (security_invoker = true)
as
with cost_lines as (
  select step.batch_id, 'material'::text as cost_kind, weighing.weighed_quantity as quantity, cost.unit_cost
  from public.batch_weighings as weighing
  join public.batch_steps as step on step.id = weighing.batch_step_id
  left join public.v_lot_unit_costs as cost on cost.lot_id = weighing.lot_id
  union all
  select step.batch_id, 'packaging', use_row.quantity, cost.unit_cost
  from public.batch_packaging_uses as use_row
  join public.batch_steps as step on step.id = use_row.batch_step_id
  left join public.v_lot_unit_costs as cost on cost.lot_id = use_row.lot_id
  union all
  select closure.batch_id, 'waste', waste.quantity, cost.unit_cost
  from public.batch_waste_items as waste
  join public.batch_closures as closure on closure.id = waste.batch_closure_id
  left join public.v_lot_unit_costs as cost on cost.lot_id = waste.lot_id
  where waste.lot_id is not null
),
totals as (
  select
    batch.id as batch_id,
    coalesce(sum(line.quantity * line.unit_cost) filter (where line.cost_kind = 'material'), 0) as material_cost,
    coalesce(sum(line.quantity * line.unit_cost) filter (where line.cost_kind = 'packaging'), 0) as packaging_cost,
    coalesce(sum(line.quantity * line.unit_cost) filter (where line.cost_kind = 'waste'), 0) as waste_cost,
    count(line.cost_kind) filter (where line.unit_cost is null) as missing_cost_count
  from public.production_batches as batch
  left join cost_lines as line on line.batch_id = batch.id
  where public.can_see_costs()
  group by batch.id
)
select
  totals.batch_id,
  batch.batch_number,
  batch.production_order_id,
  totals.material_cost,
  totals.packaging_cost,
  totals.waste_cost,
  totals.material_cost + totals.packaging_cost + totals.waste_cost as total_cost,
  totals.missing_cost_count,
  closure.produced_units,
  bom_cost.base_units_per_top_level,
  round((totals.material_cost + totals.packaging_cost + totals.waste_cost) / nullif(closure.produced_units, 0), 4) as cost_per_base_unit,
  round((totals.material_cost + totals.packaging_cost + totals.waste_cost) / nullif(closure.produced_units, 0)
    * bom_cost.base_units_per_top_level, 2) as cost_per_top_level_unit,
  bom_cost.standard_cost_per_batch,
  bom_cost.standard_cost_per_base_unit,
  bom_cost.standard_cost_per_top_level_unit,
  bom_cost.missing_standard_price_count,
  round(((totals.material_cost + totals.packaging_cost + totals.waste_cost) / nullif(closure.produced_units, 0)
    - bom_cost.standard_cost_per_base_unit) / nullif(bom_cost.standard_cost_per_base_unit, 0) * 100, 2) as difference_percent
from totals
join public.production_batches as batch on batch.id = totals.batch_id
join public.production_orders as production_order on production_order.id = batch.production_order_id
left join public.batch_closures as closure on closure.batch_id = batch.id
left join public.v_bom_costs as bom_cost on bom_cost.bom_id = production_order.bom_id;
comment on view public.v_batch_actual_costs is 'ต้นทุนจริงต่อ Batch (สาร + บรรจุภัณฑ์ + ของเสีย × ต้นทุน Lot) vs มาตรฐาน BOM — ไม่รวมค่าแรง/โสหุ้ย · เฉพาะผู้เห็นต้นทุน';
revoke all on public.v_batch_actual_costs from anon, public;
grant select on public.v_batch_actual_costs to authenticated;

drop function if exists public.cancel_billing_note(uuid, text);
drop function if exists public.record_billing_payment(uuid, date, numeric, text, text);
drop function if exists public.create_billing_note(uuid, uuid[], numeric, date, jsonb, text);
drop function if exists public.delivery_note_billed(uuid);
drop function if exists public.set_customer_po_item_price(uuid, numeric);
drop function if exists public.require_billing_position();
drop function if exists public.cancel_delivery_note(uuid, text);
drop function if exists public.record_delivery_arrival(uuid, text, text[], text, text);
drop function if exists public.record_delivery_dispatch(uuid, text[], text, text, text);
drop function if exists public.decide_delivery_release(uuid, boolean, text, text);
drop function if exists public.create_delivery_note(uuid, jsonb, uuid, date, text, text, text, text, text);
drop function if exists public.fg_lot_available(uuid, uuid);
drop function if exists public.pack_wip_fg(uuid, jsonb, text, text[], text);
drop trigger if exists production_orders_try_complete_packing on public.production_orders;
drop function if exists public.production_orders_try_complete_packing();
create or replace function public.stock_movements_try_complete_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id uuid;
begin
  select production_order_id into order_id from public.storage_locations
  where id = new.from_location_id and location_type = 'wip';
  if order_id is not null then
    perform public.try_complete_production_order(order_id);
  end if;
  return null;
end;
$$;
drop function if exists public.try_complete_packing(uuid);
create or replace function public.close_production_batch(
  target_batch_id uuid,
  produced_units integer,
  no_waste boolean,
  waste_items jsonb default '[]'::jsonb,
  difference_note text default null,
  notes text default null,
  device text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  batch public.production_batches;
  production_order public.production_orders;
  target integer;
  recorded integer;
  closure public.batch_closures;
  wip_id uuid;
  scrap_id uuid := public.default_location('scrap');
  packing_id uuid := public.default_location('awaiting_packing');
  item jsonb;
  item_lot public.lots;
  item_unit text;
  item_quantity numeric;
  waste_row public.batch_waste_items;
  movement public.stock_movements;
  output_lot public.lots;
  clean_device text := left(nullif(btrim(device), ''), 300);
  order_completed boolean;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'ปิด Batch ได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into batch from public.production_batches where id = target_batch_id for update;
  if batch.id is null then
    raise exception 'ไม่พบ Batch' using errcode = 'no_data_found';
  end if;
  if batch.status <> 'awaiting_close' then
    raise exception 'ปิด Batch ได้เมื่อขั้นบรรจุผ่าน QC แล้ว (สถานะ "รอปิด")' using errcode = 'check_violation';
  end if;
  if produced_units is null or produced_units < 0 then
    raise exception 'กรอกจำนวนที่ผลิตได้' using errcode = 'check_violation';
  end if;
  if no_waste is null then
    raise exception 'เลือก "ไม่มีของเสีย" หรือ "มีของเสีย"' using errcode = 'check_violation';
  end if;
  waste_items := coalesce(waste_items, '[]'::jsonb);
  if no_waste and jsonb_array_length(waste_items) > 0 then
    raise exception 'เลือก "ไม่มีของเสีย" แล้ว ไม่ต้องกรอกรายการ' using errcode = 'check_violation';
  end if;
  if not no_waste and jsonb_array_length(waste_items) = 0 then
    raise exception 'มีของเสีย — กรอกอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;

  select * into production_order from public.production_orders where id = batch.production_order_id;
  select output_base_units_per_batch into target from public.boms where id = production_order.bom_id;
  select coalesce(sum(fill.filled_units), 0) into recorded
  from public.batch_fill_rounds as fill
  join public.batch_steps as step on step.id = fill.batch_step_id and step.batch_id = target_batch_id;
  if produced_units <> recorded and nullif(btrim(difference_note), '') is null then
    raise exception using errcode = 'check_violation',
      message = 'จำนวนที่ได้ต่างจากรอบบรรจุรวม (' || recorded || ') — ใส่เหตุผล';
  end if;

  insert into public.batch_closures (
    batch_id, target_units, filled_units_recorded, produced_units, yield_percent, difference_note, waste_status,
    notes, closed_by, close_device, created_by
  ) values (
    target_batch_id, target, recorded, close_production_batch.produced_units,
    round(close_production_batch.produced_units::numeric / target * 100, 2),
    case when close_production_batch.produced_units <> recorded then btrim(difference_note) end,
    case when no_waste then 'none' else 'recorded' end,
    nullif(btrim(notes), ''), auth.uid(), clean_device, auth.uid()
  )
  returning * into closure;

  -- ของเสีย: มี Lot = ตัดจาก WIP ของใบสั่งผลิตนี้เข้าห้องของเสีย · ซอง/กล่องต้องเลือก Lot บรรจุภัณฑ์
  wip_id := public.ensure_wip_location(batch.production_order_id);
  for item in select * from jsonb_array_elements(waste_items) loop
    item_quantity := (item ->> 'quantity')::numeric;
    if item_quantity is null or item_quantity <= 0 then
      raise exception 'ของเสีย: กรอกจำนวนมากกว่า 0' using errcode = 'check_violation';
    end if;
    if nullif(btrim(item ->> 'cause'), '') is null then
      raise exception 'ของเสีย: เลือกสาเหตุ' using errcode = 'check_violation';
    end if;
    if coalesce(item ->> 'waste_type', '') not in ('powder', 'sachet', 'box', 'other') then
      raise exception 'ของเสีย: ชนิดไม่ถูกต้อง' using errcode = 'check_violation';
    end if;
    item_lot := null;
    if nullif(item ->> 'lot_id', '') is not null then
      select * into item_lot from public.lots where id = (item ->> 'lot_id')::uuid;
      if item_lot.id is null or item_lot.lot_kind <> 'material' then
        raise exception 'ของเสีย: ไม่พบ Lot' using errcode = 'no_data_found';
      end if;
    elsif item ->> 'waste_type' in ('sachet', 'box') then
      raise exception 'ของเสียซอง/กล่อง: เลือก Lot บรรจุภัณฑ์ใน WIP' using errcode = 'check_violation';
    end if;
    item_unit := case
      when item_lot.id is not null then (select stock_unit from public.materials where id = item_lot.material_id)
      when item ->> 'waste_type' = 'powder' then 'kg'
      else coalesce(nullif(btrim(item ->> 'unit'), ''), 'หน่วย')
    end;
    insert into public.batch_waste_items (batch_closure_id, waste_type, quantity, unit, cause, material_id, lot_id, note, created_by)
    values (closure.id, item ->> 'waste_type', item_quantity, item_unit, btrim(item ->> 'cause'),
            item_lot.material_id, item_lot.id, nullif(btrim(item ->> 'note'), ''), auth.uid())
    returning * into waste_row;
    if item_lot.id is not null then
      if public.lot_location_balance(item_lot.id, wip_id) < item_quantity then
        raise exception using errcode = 'check_violation',
          message = 'ของเสีย: ' || item_lot.lot_number || ' ใน WIP มีไม่พอ (มี '
            || trim(to_char(public.lot_location_balance(item_lot.id, wip_id), 'FM999999990.####')) || ')';
      end if;
      movement := public.record_stock_movement(item_lot.id, 'scrap', wip_id, scrap_id, item_quantity,
        'ของเสียจากการผลิต', batch.batch_number || ' · ' || btrim(item ->> 'cause'), clean_device, batch.production_order_id);
      update public.batch_waste_items set stock_movement_id = movement.id where id = waste_row.id;
    end if;
    if jsonb_typeof(item -> 'photo_paths') = 'array' then
      perform public.attach_files('batch_waste', waste_row.id,
        array(select jsonb_array_elements_text(item -> 'photo_paths')), false, 'รูปของเสีย ' || batch.batch_number);
    end if;
  end loop;

  -- ผลผลิต → Lot WIP-FG ในห้องรอแพ็ค (ยังไม่ใช่ Lot FG — ชุด C แพ็คเป็นลัง)
  if close_production_batch.produced_units > 0 then
    if packing_id is null then
      raise exception 'ยังไม่มีห้อง "รอแพ็ค"' using errcode = 'check_violation';
    end if;
    insert into public.lots (lot_number, lot_kind, sku_id, status, production_order_id, production_batch_id, batch_reference, created_by)
    values ('WF-' || regexp_replace(batch.batch_number, '^B-', ''), 'wip_fg', production_order.sku_id, 'released',
            batch.production_order_id, target_batch_id, batch.batch_number, auth.uid())
    returning * into output_lot;
    perform public.record_stock_movement(output_lot.id, 'production_output', null, packing_id,
      close_production_batch.produced_units, 'ผลผลิตจาก Batch', batch.batch_number, clean_device, batch.production_order_id);
    update public.batch_closures set output_lot_id = output_lot.id where id = closure.id returning * into closure;
  end if;

  update public.production_batches set status = 'closed' where id = target_batch_id;
  order_completed := public.try_complete_production_order(batch.production_order_id);
  return jsonb_build_object(
    'closure_id', closure.id,
    'batch_number', batch.batch_number,
    'yield_percent', closure.yield_percent,
    'yield_below_alert', closure.yield_percent < coalesce((select yield_alert_percent from public.inventory_settings limit 1), 95),
    'output_lot_number', output_lot.lot_number,
    'production_order_id', batch.production_order_id,
    'production_order_number', production_order.document_number,
    'production_order_completed', order_completed,
    'all_batches_closed', public.all_batches_closed(batch.production_order_id),
    'wip_balance', public.production_order_wip_balance(batch.production_order_id)
  );
end;
$$;

-- ข้อมูล
delete from public.attachments where entity_type in ('delivery_dispatch', 'delivery_arrival')
  or (entity_type = 'lot' and entity_id in (select fg_lot_id from public.packing_runs));
create temporary table rollback_movements on commit drop as
  select stock_movement_id as id from public.packing_run_sources
  union select movement.id from public.stock_movements as movement
        where movement.lot_id in (select fg_lot_id from public.packing_runs)
  union select movement.id from public.stock_movements as movement
        join public.delivery_notes as note on note.document_number = movement.note
        where movement.movement_type = 'fg_dispatch' and movement.reason = 'ส่งลูกค้า';
create temporary table rollback_lots on commit drop as select fg_lot_id as id from public.packing_runs;
drop table if exists public.billing_note_items;
drop table if exists public.billing_notes;
drop table if exists public.customer_po_item_prices;
drop table if exists public.delivery_note_items;
drop table if exists public.delivery_notes;
drop table if exists public.packing_run_sources;
drop table if exists public.packing_runs;
drop table if exists public.company_profile;
alter table public.stock_movements disable trigger stock_movements_protect;
delete from public.stock_movements where id in (select id from rollback_movements);
alter table public.stock_movements enable trigger stock_movements_protect;
delete from public.attachments where entity_type = 'qc_inspection'
  and entity_id in (select id from public.qc_inspections where lot_id in (select id from rollback_lots));
delete from public.qc_inspection_values where inspection_id in (select id from public.qc_inspections where lot_id in (select id from rollback_lots));
delete from public.qc_inspections where lot_id in (select id from rollback_lots);
delete from public.lots where id in (select id from rollback_lots);

alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check check (movement_type in (
  'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
  'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch', 'receive_non_po', 'non_po_rejected', 'consume',
  'production_output'
));
alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue', 'batch_waste'
));
delete from public.document_number_counters where document_type_code in ('delivery_note', 'billing_note');
delete from public.document_types where code in ('delivery_note', 'billing_note');
drop function if exists public.can_see_billing();
update public.profiles set position_code = null where position_code = 'finance';
delete from public.positions where code = 'finance';
alter table public.batch_closures drop column if exists waste_percent;
alter table public.inventory_settings alter column manual_fg_enabled set default true;
alter table public.inventory_settings drop column if exists fg_label_mode;
alter table public.inventory_settings drop column if exists waste_photo_threshold_percent;
delete from supabase_migrations.schema_migrations where version = '202612051000';
commit;
