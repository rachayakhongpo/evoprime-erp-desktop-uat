-- =====================================================================
-- MIGRATIONS-11 — ชุดที่ 11: แพ็ค WIP-FG → Lot FG · ใบส่งของ + อนุมัติปล่อย · ใบวางบิล/รับเงิน · ตำแหน่งการเงิน (เฟส 3 ชุด C)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ตั้งค่า → ข้อมูลบริษัท (หัวเอกสาร A4) · กำหนดตำแหน่ง "การเงิน/บัญชี" ให้พนักงานการเงิน
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612051000_packing_shipping_billing.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000')) <> 23 then
    raise exception 'ต้องรัน MIGRATIONS-10-batch-close.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612051000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612051000_packing_shipping_billing.sql
-- #####################################################################

-- =====================================================================
-- Migration 24: แพ็ค/ส่ง + การเงินเบื้องต้น (เฟส 3 ชุด C · mockup 09 · ระบบเดิม v1.11 shipping/billing)
-- ทำอะไร:
--   0) คำตอบ PR #14: รูปของเสียบังคับเมื่อของเสียรวมเกินเกณฑ์ (ตั้งค่าได้ ค่าเริ่มต้น 1%)
--      · สูญเสียตอนคืนของ (production_loss) เฉลี่ยเข้าทุก Batch ของใบสั่งผลิตตามสัดส่วนผลผลิต → ต้นทุนจริงอัปเดตย้อนหลัง
--        พร้อมเวลาที่ปรับล่าสุด · ปุ่ม FG ชั่วคราวปิดเป็นค่าเริ่มต้น
--   1) ตำแหน่งใหม่ "การเงิน" (finance) + can_see_billing() = ผู้บริหาร การเงิน
--   2) บริษัท (company_profile) หัวเอกสาร A4: ชื่อ ที่อยู่ เลขผู้เสียภาษี โทร โลโก้
--   3) แพ็ค: Lot WIP-FG ห้องรอแพ็ค → แพ็คเป็นลัง (นับเศษได้) → Lot FG FG-2611-004-01 "รอ QC FG" ในคลัง FG
--      ป้าย QR ต่อลังหรือต่อ Lot (ตั้งค่าได้) · ย้อนรอย Lot FG → Batch → Lot วัตถุดิบ (v_fg_lot_trace)
--      แพ็คหมดห้องรอแพ็คของใบสั่งผลิตที่ผลิตครบแล้ว → ใบสั่งผลิต "แพ็คแล้ว" อัตโนมัติ
--   4) ใบส่งของ DN-2026-0001: ลูกค้า/PO ลูกค้า → Lot FG พร้อมส่ง → ผู้จัดการ/ผู้บริหารอนุมัติปล่อย (ตัด FG ออก)
--      → ออกรถ (รูป) → ถึงแล้ว (ผู้รับ + รูป/ลายเซ็น) · ส่งบางส่วนได้ · PO ลูกค้า "ส่งแล้ว X จาก Y"
--   5) การเงินเบื้องต้น: ราคาต่อหน่วยต่อรายการ PO ลูกค้า (ลับ) · ใบวางบิล BN-2026-0001 รวมหลายใบส่งของ · VAT 7%/0%
--      · ครบกำหนด = วันวางบิล + เครดิต (วัน) ของลูกค้า · รอวางบิล/วางบิลแล้ว/รับเงินแล้ว · ยังไม่ใช่เอกสารภาษี
-- กติกาสำคัญ:
--   - แพ็ค/ส่งเห็นเฉพาะ SKU ลูกค้า จำนวน — ราคา/ยอดเงินอยู่ตารางแยก เห็นเฉพาะผู้บริหาร/การเงิน (RLS)
--   - ยอด FG ทุกตัวมาจาก stock_movements (แพ็ค = pack_out ออกจากรอแพ็ค + fg_receive เข้าคลัง FG · ปล่อยของ = fg_dispatch)
--   - อนุมัติปล่อยใบส่งของของตัวเองไม่ได้ · บันทึกชื่อ เวลา อุปกรณ์
-- Rollback: supabase/rollbacks/202612051000_packing_shipping_billing.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0) คำตอบ PR #14
-- ---------------------------------------------------------------------
alter table public.inventory_settings
  add column waste_photo_threshold_percent numeric(5, 2) not null default 1 check (waste_photo_threshold_percent between 0 and 100),
  add column fg_label_mode text not null default 'per_carton' check (fg_label_mode in ('per_carton', 'per_lot'));
comment on column public.inventory_settings.waste_photo_threshold_percent is 'ปิด Batch: ของเสียรวมเกิน % นี้ → ต้องมีรูปทุกรายการ (ค่าเริ่มต้น 1%)';
comment on column public.inventory_settings.fg_label_mode is 'ป้าย QR FG: per_carton = 1 ป้ายต่อลัง · per_lot = 1 ป้ายต่อ Lot';
-- ชุด C มีหน้าแพ็คแล้ว → ปุ่ม "รับ FG จากแพ็ค / ส่งออก FG" ชั่วคราวปิดเป็นค่าเริ่มต้น (ผู้บริหารเปิดคืนได้ในตั้งค่าคลัง)
alter table public.inventory_settings alter column manual_fg_enabled set default false;
update public.inventory_settings set manual_fg_enabled = false where manual_fg_enabled;

alter table public.batch_closures add column waste_percent numeric(7, 2) not null default 0;
comment on column public.batch_closures.waste_percent is 'ของเสียรวม % ของ Batch (ใช้ตัดสินว่ารูปบังคับไหม)';

-- ปิด Batch (ชุด 10) + รูปของเสียบังคับเมื่อของเสียรวมเกินเกณฑ์ (คำตอบ PR #14 ข้อ 2) · เก็บ waste_percent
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
  formula_quantity numeric;
  packaging_per_batch numeric;
  waste_percent numeric := 0;
  photo_threshold numeric;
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

  -- ของเสียรวม % ของ Batch (คำตอบ PR #14 ข้อ 2) = ผง ÷ น้ำหนักสูตรต่อ Batch + ซอง/กล่อง ÷ บรรจุภัณฑ์ต่อ Batch + อื่น ๆ ÷ เป้า
  -- ตัวอย่าง: ซองเสีย 120 จากซองฟอยล์ 20,000 (0.6%) + ผง 0.3 จากสูตร 204 kg (0.15%) = 0.75% → ไม่เกิน 1% ไม่บังคับรูป
  --          ซองเสีย 300 (1.5%) → เกิน 1% → ทุกรายการต้องมีรูป
  if not no_waste then
    select coalesce(sum(target_quantity), 0) into formula_quantity
    from public.v_batch_weighing_targets where batch_id = target_batch_id;
    for item in select * from jsonb_array_elements(waste_items) loop
      item_quantity := coalesce((item ->> 'quantity')::numeric, 0);
      packaging_per_batch := null;
      if nullif(item ->> 'lot_id', '') is not null then
        select sum(packaging.quantity_per_unit) * target into packaging_per_batch
        from public.v_batch_packaging_targets as packaging
        join public.lots as lot on lot.material_id = packaging.material_id and lot.id = (item ->> 'lot_id')::uuid
        where packaging.batch_id = target_batch_id;
      end if;
      waste_percent := waste_percent + case
        when item ->> 'waste_type' = 'powder' and coalesce(packaging_per_batch, 0) = 0 then
          case when formula_quantity > 0 then item_quantity / formula_quantity * 100 else 0 end
        when packaging_per_batch > 0 then item_quantity / packaging_per_batch * 100
        else item_quantity / target * 100
      end;
    end loop;
    waste_percent := round(waste_percent, 2);
    select waste_photo_threshold_percent into photo_threshold from public.inventory_settings limit 1;
    if waste_percent > coalesce(photo_threshold, 1) and exists (
      select 1 from jsonb_array_elements(waste_items) as row_item (value)
      where jsonb_typeof(row_item.value -> 'photo_paths') is distinct from 'array'
         or jsonb_array_length(row_item.value -> 'photo_paths') = 0
    ) then
      raise exception using errcode = 'check_violation',
        message = 'ของเสียรวม ' || trim(to_char(waste_percent, 'FM9999990.##')) || '% เกินเกณฑ์ '
          || trim(to_char(coalesce(photo_threshold, 1), 'FM990.##')) || '% — ถ่ายรูปของเสียทุกรายการ';
    end if;
  end if;

  insert into public.batch_closures (
    batch_id, target_units, filled_units_recorded, produced_units, yield_percent, difference_note, waste_status,
    notes, closed_by, close_device, created_by, waste_percent
  ) values (
    target_batch_id, target, recorded, close_production_batch.produced_units,
    round(close_production_batch.produced_units::numeric / target * 100, 2),
    case when close_production_batch.produced_units <> recorded then btrim(difference_note) end,
    case when no_waste then 'none' else 'recorded' end,
    nullif(btrim(notes), ''), auth.uid(), clean_device, auth.uid(), waste_percent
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
    'waste_percent', closure.waste_percent,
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

-- สูญเสียตอนคืนของ → เฉลี่ยเข้าทุก Batch ที่ปิดแล้วของใบสั่งผลิตนั้นตามสัดส่วนผลผลิต (คำตอบ PR #14 ข้อ 5)
-- ตัวอย่าง: คืน M-0017 ขาด 0.2 kg × 180 บาท = 36 บาท · Batch 1 ได้ 8,900 · Batch 2 ได้ 7,990 (รวม 16,890)
--          → Batch 1 รับ 36 × 8,900/16,890 = 18.97 · Batch 2 รับ 17.03 · loss_adjusted_at = เวลาคืนของครั้งล่าสุด
-- คำนวณสดจาก movements ทุกครั้ง → คืนของภายหลัง ต้นทุนจริงอัปเดตย้อนหลังเอง (ไม่เก็บยอดตายตัว)
create or replace view public.v_batch_actual_costs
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
),
order_losses as (
  select
    movement.production_order_id,
    coalesce(sum(movement.quantity * cost.unit_cost), 0) as loss_cost,
    count(*) filter (where cost.unit_cost is null) as missing_count,
    max(movement.created_at) as last_loss_at
  from public.stock_movements as movement
  left join public.v_lot_unit_costs as cost on cost.lot_id = movement.lot_id
  where movement.movement_type = 'production_loss' and movement.production_order_id is not null
    and public.can_see_costs()
  group by movement.production_order_id
),
order_outputs as (
  select batch.production_order_id, sum(closure.produced_units) as produced_units
  from public.batch_closures as closure
  join public.production_batches as batch on batch.id = closure.batch_id
  group by batch.production_order_id
),
allocated as (
  select
    totals.*,
    case when closure.produced_units > 0 and order_outputs.produced_units > 0 then
      round(coalesce(order_losses.loss_cost, 0) * closure.produced_units / order_outputs.produced_units, 4)
    else 0 end as loss_cost,
    case when closure.produced_units > 0 then order_losses.last_loss_at end as loss_adjusted_at,
    case when closure.produced_units > 0 then coalesce(order_losses.missing_count, 0) else 0 end as loss_missing_count
  from totals
  join public.production_batches as batch on batch.id = totals.batch_id
  left join public.batch_closures as closure on closure.batch_id = batch.id
  left join order_losses on order_losses.production_order_id = batch.production_order_id
  left join order_outputs on order_outputs.production_order_id = batch.production_order_id
)
select
  allocated.batch_id,
  batch.batch_number,
  batch.production_order_id,
  allocated.material_cost,
  allocated.packaging_cost,
  allocated.waste_cost,
  allocated.material_cost + allocated.packaging_cost + allocated.waste_cost + allocated.loss_cost as total_cost,
  allocated.missing_cost_count + allocated.loss_missing_count as missing_cost_count,
  closure.produced_units,
  bom_cost.base_units_per_top_level,
  round((allocated.material_cost + allocated.packaging_cost + allocated.waste_cost + allocated.loss_cost)
    / nullif(closure.produced_units, 0), 4) as cost_per_base_unit,
  round((allocated.material_cost + allocated.packaging_cost + allocated.waste_cost + allocated.loss_cost)
    / nullif(closure.produced_units, 0) * bom_cost.base_units_per_top_level, 2) as cost_per_top_level_unit,
  bom_cost.standard_cost_per_batch,
  bom_cost.standard_cost_per_base_unit,
  bom_cost.standard_cost_per_top_level_unit,
  bom_cost.missing_standard_price_count,
  round(((allocated.material_cost + allocated.packaging_cost + allocated.waste_cost + allocated.loss_cost)
    / nullif(closure.produced_units, 0) - bom_cost.standard_cost_per_base_unit)
    / nullif(bom_cost.standard_cost_per_base_unit, 0) * 100, 2) as difference_percent,
  allocated.loss_cost,
  allocated.loss_adjusted_at
from allocated
join public.production_batches as batch on batch.id = allocated.batch_id
join public.production_orders as production_order on production_order.id = batch.production_order_id
left join public.batch_closures as closure on closure.batch_id = batch.id
left join public.v_bom_costs as bom_cost on bom_cost.bom_id = production_order.bom_id;
comment on view public.v_batch_actual_costs is 'ต้นทุนจริงต่อ Batch (สาร + บรรจุภัณฑ์ + ของเสีย + สูญเสียตอนคืนของที่เฉลี่ยตามผลผลิต) vs มาตรฐาน BOM — ไม่รวมค่าแรง/โสหุ้ย · เฉพาะผู้เห็นต้นทุน';

-- ---------------------------------------------------------------------
-- 1) ตำแหน่ง "การเงิน" + สิทธิ์เห็นราคาขาย/ยอดเงิน
-- ---------------------------------------------------------------------
insert into public.positions (code, name_th, sort_order) values ('finance', 'การเงิน/บัญชี', 11)
on conflict (code) do nothing;

-- ราคาขายต่อ PO ลูกค้า ใบวางบิล ยอดรับเงิน: ผู้บริหาร + การเงิน (คำสั่ง 1 ธ.ค. ข้อ 5)
-- *ไม่* ขยาย can_see_sales_and_finance (กำไรขั้นต้น/เครดิตลูกค้า ยังเป็นของผู้บริหารคนเดียว)
create function public.can_see_billing()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'finance')
$$;
revoke all on function public.can_see_billing() from public, anon;
grant execute on function public.can_see_billing() to authenticated;

-- ---------------------------------------------------------------------
-- 2) เลขเอกสาร · ชนิด movement · รูปแนบ · บริษัท
-- ---------------------------------------------------------------------
insert into public.document_types (code, name_th, prefix) values
  ('delivery_note', 'ใบส่งของ', 'DN'),
  ('billing_note',  'ใบวางบิล', 'BN')
on conflict (code) do nothing;

alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check check (movement_type in (
  'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
  'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch', 'receive_non_po', 'non_po_rejected', 'consume',
  'production_output', 'pack_out'
));

alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue', 'batch_waste',
  'delivery_dispatch', 'delivery_arrival'
));

create table public.company_profile (
  id uuid primary key default gen_random_uuid(),
  singleton boolean not null default true unique check (singleton),
  name text not null,
  address text,
  tax_id text,
  phone text,
  email text,
  logo_path text,          -- ไฟล์ใน Storage (general/company/...)
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.company_profile is 'ข้อมูลบริษัทสำหรับหัวเอกสาร A4 (ใบส่งของ ใบวางบิล) — 1 แถว';
insert into public.company_profile (name, address) values ('Evoprime', 'กรุณาตั้งค่าที่อยู่บริษัท (ตั้งค่า → ข้อมูลบริษัท)');

-- ---------------------------------------------------------------------
-- 3) แพ็ค
-- ---------------------------------------------------------------------
create table public.packing_runs (
  id uuid primary key default gen_random_uuid(),
  production_order_id uuid not null references public.production_orders (id),
  sku_id uuid not null references public.skus (id),
  packed_levels jsonb not null,                         -- {"3": 66, "2": 0, "1": 20} = 66 ลัง + 20 ซอง
  top_level smallint not null,
  top_level_units integer not null check (top_level_units >= 0),   -- จำนวนลังเต็ม (ใช้นับป้ายต่อลัง)
  base_units integer not null check (base_units > 0),              -- รวมหน่วยเล็กสุด
  fg_lot_id uuid not null unique references public.lots (id),
  note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.packing_runs is 'แพ็ค 1 ครั้ง: WIP-FG ของใบสั่งผลิต → ลัง/เศษ → Lot FG 1 Lot';

create table public.packing_run_sources (
  id uuid primary key default gen_random_uuid(),
  packing_run_id uuid not null references public.packing_runs (id),
  wip_fg_lot_id uuid not null references public.lots (id),
  base_units integer not null check (base_units > 0),
  stock_movement_id uuid not null references public.stock_movements (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index packing_run_sources_run_idx on public.packing_run_sources (packing_run_id);
create index packing_run_sources_lot_idx on public.packing_run_sources (wip_fg_lot_id);

-- ---------------------------------------------------------------------
-- 4) ใบส่งของ
-- ---------------------------------------------------------------------
create table public.delivery_notes (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,                 -- DN-2026-0001 (ระบบออกให้)
  customer_id uuid not null references public.customers (id),
  customer_po_id uuid references public.customer_purchase_orders (id),
  -- pending_release รออนุมัติปล่อย · released อนุมัติแล้ว (ตัด FG แล้ว) รอออกรถ · in_transit ออกรถ/กำลังส่ง
  -- delivered ถึงแล้ว · cancelled ยกเลิก/ไม่อนุมัติ (ต้องมีเหตุผล)
  status text not null default 'pending_release' check (status in ('pending_release', 'released', 'in_transit', 'delivered', 'cancelled')),
  planned_ship_date date,
  carrier text,
  vehicle text,
  driver_name text,
  destination text,
  notes text,
  released_at timestamptz,
  released_by uuid,
  release_device text,
  release_note text,
  dispatched_at timestamptz,
  dispatched_by uuid,
  dispatch_device text,
  delivered_at timestamptz,
  delivered_by uuid,
  delivery_device text,
  receiver_name text,
  delivery_note text,
  cancel_reason text,
  cancelled_at timestamptz,
  cancelled_by uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.delivery_notes is 'ใบส่งของ (DN) — ไม่มีราคา (ราคาอยู่ใบวางบิล เห็นเฉพาะผู้บริหาร/การเงิน)';
create index delivery_notes_status_idx on public.delivery_notes (status);
create index delivery_notes_customer_idx on public.delivery_notes (customer_id);
create trigger delivery_notes_assign_number
  before insert or update on public.delivery_notes
  for each row execute function public.assign_document_number('delivery_note');

create table public.delivery_note_items (
  id uuid primary key default gen_random_uuid(),
  delivery_note_id uuid not null references public.delivery_notes (id),
  lot_id uuid not null references public.lots (id),
  sku_id uuid not null references public.skus (id),
  customer_po_item_id uuid references public.customer_po_items (id),
  base_units integer not null check (base_units > 0),
  stock_movement_id uuid references public.stock_movements (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index delivery_note_items_note_idx on public.delivery_note_items (delivery_note_id);
create index delivery_note_items_lot_idx on public.delivery_note_items (lot_id);
create index delivery_note_items_po_item_idx on public.delivery_note_items (customer_po_item_id);

-- ---------------------------------------------------------------------
-- 5) การเงิน (ลับ: ผู้บริหาร + การเงิน)
-- ---------------------------------------------------------------------
create table public.customer_po_item_prices (
  id uuid primary key default gen_random_uuid(),
  customer_po_item_id uuid not null unique references public.customer_po_items (id),
  unit_price numeric(14, 4) not null check (unit_price >= 0),     -- บาท/หน่วยเล็กสุด (ซอง) ก่อน VAT
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.customer_po_item_prices is 'ราคาขายต่อหน่วยเล็กสุดของรายการ PO ลูกค้า (ก่อน VAT) — เห็นเฉพาะผู้บริหาร/การเงิน';

create table public.billing_notes (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,                 -- BN-2026-0001
  customer_id uuid not null references public.customers (id),
  billed_on date not null,
  credit_days integer not null check (credit_days >= 0),
  due_date date not null,
  vat_percent numeric(5, 2) not null check (vat_percent in (0, 7)),
  -- ยอดเงินตรึง ณ วันวางบิล (เอกสารเงิน ไม่ใช่ยอดสต็อก)
  subtotal numeric(14, 2) not null,
  vat_amount numeric(14, 2) not null,
  total_amount numeric(14, 2) not null,
  -- billed วางบิลแล้ว · paid รับเงินแล้ว · cancelled ยกเลิก (ต้องมีเหตุผล)
  status text not null default 'billed' check (status in ('billed', 'paid', 'cancelled')),
  paid_on date,
  paid_amount numeric(14, 2),
  payment_method text check (payment_method in ('transfer', 'cash', 'cheque', 'other')),
  payment_note text,
  paid_recorded_at timestamptz,
  paid_recorded_by uuid,
  notes text,
  cancel_reason text,
  cancelled_at timestamptz,
  cancelled_by uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null),
  check (status <> 'paid' or (paid_on is not null and paid_amount is not null and payment_method is not null))
);
comment on table public.billing_notes is 'ใบวางบิล (BN) รวมหลายใบส่งของ — ยังไม่ใช่เอกสารภาษี (สำนักงานบัญชีออกใบกำกับ)';
create index billing_notes_status_idx on public.billing_notes (status, due_date);
create trigger billing_notes_assign_number
  before insert or update on public.billing_notes
  for each row execute function public.assign_document_number('billing_note');

create table public.billing_note_items (
  id uuid primary key default gen_random_uuid(),
  billing_note_id uuid not null references public.billing_notes (id),
  delivery_note_item_id uuid not null references public.delivery_note_items (id),
  delivery_note_id uuid not null references public.delivery_notes (id),
  sku_id uuid not null references public.skus (id),
  base_units integer not null check (base_units > 0),
  unit_price numeric(14, 4) not null check (unit_price >= 0),
  amount numeric(14, 2) not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index billing_note_items_note_idx on public.billing_note_items (billing_note_id);
create index billing_note_items_dn_item_idx on public.billing_note_items (delivery_note_item_id);

-- audit + RLS
do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'company_profile', 'packing_runs', 'packing_run_sources', 'delivery_notes', 'delivery_note_items',
    'customer_po_item_prices', 'billing_notes', 'billing_note_items'
  ] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
    execute format(
      'create policy %I on public.%I for select to authenticated using (%s)',
      table_name || '_select', table_name,
      case when table_name in ('customer_po_item_prices', 'billing_notes', 'billing_note_items')
           then 'public.can_see_billing()' else 'public.is_active_staff()' end);
  end loop;
end;
$$;
create policy company_profile_update on public.company_profile
  for update to authenticated using (public.has_position('executive')) with check (public.has_position('executive'));

-- ---------------------------------------------------------------------
-- 6) ฟังก์ชันแพ็ค
-- ---------------------------------------------------------------------

-- แพ็คครบ: ใบสั่งผลิต "รอแพ็ค" + ห้องรอแพ็คไม่มี WIP-FG ของใบนี้เหลือ + แพ็คไปแล้วอย่างน้อย 1 ครั้ง → "แพ็คแล้ว"
create function public.try_complete_packing(target_order_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if target_order_id is null
     or not exists (select 1 from public.production_orders where id = target_order_id and status = 'awaiting_packing')
     or not exists (select 1 from public.packing_runs where production_order_id = target_order_id)
     or exists (
       select 1 from public.v_lot_location_balances as balance
       join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'wip_fg' and lot.production_order_id = target_order_id
       join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'awaiting_packing'
       where balance.quantity > 0) then
    return false;
  end if;
  update public.production_orders set status = 'packed' where id = target_order_id and status = 'awaiting_packing';
  insert into public.production_order_events (production_order_id, event_type, from_status, to_status, note, created_by)
  values (target_order_id, 'status_changed', 'awaiting_packing', 'packed', 'แพ็คครบ ห้องรอแพ็คว่าง (อัตโนมัติ)', auth.uid());
  return true;
end;
$$;
revoke all on function public.try_complete_packing(uuid) from public, anon, authenticated;

-- ของออกจาก WIP → ลองปิดการผลิต (ชุด 10) · ของออกจากห้องรอแพ็ค → ลองปิดการแพ็ค
create or replace function public.stock_movements_try_complete_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id uuid;
  source_type text;
begin
  select production_order_id, location_type into order_id, source_type
  from public.storage_locations where id = new.from_location_id;
  if source_type = 'wip' and order_id is not null then
    perform public.try_complete_production_order(order_id);
  elsif source_type = 'awaiting_packing' then
    select production_order_id into order_id from public.lots where id = new.lot_id and lot_kind = 'wip_fg';
    perform public.try_complete_packing(order_id);
  end if;
  return null;
end;
$$;

-- ใบสั่งผลิตเพิ่งเป็น "รอแพ็ค" แต่แพ็คหมดไปก่อนแล้ว (แพ็คระหว่างผลิต Batch หลัง) → "แพ็คแล้ว" ต่อทันที
create function public.production_orders_try_complete_packing()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.try_complete_packing(new.id);
  return null;
end;
$$;
revoke all on function public.production_orders_try_complete_packing() from public, anon, authenticated;
create trigger production_orders_try_complete_packing
  after update of status on public.production_orders
  for each row when (new.status = 'awaiting_packing' and old.status is distinct from 'awaiting_packing')
  execute function public.production_orders_try_complete_packing();

-- แพ็ค WIP-FG ของใบสั่งผลิต → Lot FG "รอ QC FG" ในคลัง FG
--   packed_levels = { "ชั้น": จำนวน } เช่น {"3": 66} = 66 ลัง · {"3": 21, "2": 24, "1": 20} = 21 ลัง 24 กล่อง 20 ซอง (เศษ)
--   ตัวอย่าง (mockup 09): รอแพ็ค 59,400 ซอง · 66 ลัง × 900 = 59,400 ✓ → Lot FG-2611-004-01 ผูก 3 Batch
--   ตัด WIP-FG จาก Batch แรกก่อน (pack_out) · เกินของรอแพ็ค = ปฏิเสธ · แพ็คไม่หมด = เศษค้างห้องรอแพ็ค แพ็ครอบถัดไปได้
create function public.pack_wip_fg(
  target_order_id uuid,
  packed_levels jsonb,
  note text default null,
  photo_paths text[] default null,
  device text default null
)
returns public.lots
language plpgsql
security definer
set search_path = ''
as $$
declare
  production_order public.production_orders;
  fg_location uuid := public.default_location('fg');
  top_level smallint;
  level_row record;
  units_per_level numeric;
  total integer := 0;
  available numeric;
  remaining integer;
  take integer;
  source record;
  lot_prefix text;
  saved_lot public.lots;
  run public.packing_runs;
  movement public.stock_movements;
  clean_device text := left(nullif(btrim(device), ''), 300);
begin
  if not public.has_position('executive', 'factory_manager', 'packing') then
    raise exception 'แพ็คได้เฉพาะฝ่ายแพ็ค ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into production_order from public.production_orders where id = target_order_id for update;
  if production_order.id is null then
    raise exception 'ไม่พบใบสั่งผลิต' using errcode = 'no_data_found';
  end if;
  if production_order.status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตปิด/ยกเลิกแล้ว' using errcode = 'check_violation';
  end if;
  if fg_location is null then
    raise exception 'ยังไม่มีห้องคลัง FG' using errcode = 'check_violation';
  end if;
  select max(level) into top_level from public.sku_packaging_levels where sku_id = production_order.sku_id;
  if top_level is null then
    raise exception 'ตั้งหน่วยบรรจุของ SKU ให้ครบก่อน' using errcode = 'check_violation';
  end if;
  if jsonb_typeof(packed_levels) is distinct from 'object' then
    raise exception 'กรอกจำนวนที่แพ็ค' using errcode = 'check_violation';
  end if;
  for level_row in select key, value from jsonb_each_text(packed_levels) loop
    if level_row.value !~ '^[0-9]+$' then
      raise exception 'จำนวนแพ็คต้องเป็นจำนวนเต็มไม่ติดลบ' using errcode = 'check_violation';
    end if;
    continue when level_row.value::integer = 0;
    units_per_level := case when level_row.key ~ '^[0-9]$'
      then public.sku_base_units_per_level(production_order.sku_id, level_row.key::smallint) end;
    if units_per_level is null then
      raise exception 'SKU นี้ไม่มีชั้นบรรจุ %', level_row.key using errcode = 'check_violation';
    end if;
    total := total + level_row.value::integer * units_per_level::integer;
  end loop;
  if total <= 0 then
    raise exception 'กรอกจำนวนที่แพ็ค' using errcode = 'check_violation';
  end if;
  select coalesce(sum(balance.quantity), 0) into available
  from public.v_lot_location_balances as balance
  join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'wip_fg' and lot.production_order_id = target_order_id
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'awaiting_packing';
  if total > available then
    raise exception using errcode = 'check_violation',
      message = 'แพ็คเกินของรอแพ็ค (มี ' || trim(to_char(available, 'FM999999990')) || ' แพ็ค ' || total || ')';
  end if;

  -- FG-ปีเดือน-เลขใบสั่งผลิต 3 หลัก-ลำดับ 2 หลัก (รูปแบบเดิมของปุ่มรับ FG)
  lot_prefix := 'FG-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM') || '-'
    || coalesce(lpad(right(substring(production_order.document_number from '([0-9]+)$'), 3), 3, '0'), '000');
  insert into public.lots (lot_number, lot_kind, sku_id, status, production_order_id, notes, created_by)
  values (lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 2), 'fg', production_order.sku_id, 'hold',
          target_order_id, nullif(btrim(note), ''), auth.uid())
  returning * into saved_lot;
  insert into public.packing_runs (production_order_id, sku_id, packed_levels, top_level, top_level_units, base_units,
                                   fg_lot_id, note, device, created_by)
  values (target_order_id, production_order.sku_id, packed_levels, top_level,
          coalesce((packed_levels ->> top_level::text)::integer, 0), total, saved_lot.id,
          nullif(btrim(note), ''), clean_device, auth.uid())
  returning * into run;

  remaining := total;
  for source in
    select balance.lot_id, balance.location_id, balance.quantity
    from public.v_lot_location_balances as balance
    join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'wip_fg' and lot.production_order_id = target_order_id
    join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'awaiting_packing'
    left join public.production_batches as batch on batch.id = lot.production_batch_id
    where balance.quantity > 0
    order by batch.batch_index nulls last, lot.lot_number
  loop
    exit when remaining <= 0;
    take := least(remaining, floor(source.quantity)::integer);
    continue when take <= 0;
    movement := public.record_stock_movement(source.lot_id, 'pack_out', source.location_id, null, take,
      'แพ็คเป็น FG', saved_lot.lot_number, clean_device, target_order_id);
    insert into public.packing_run_sources (packing_run_id, wip_fg_lot_id, base_units, stock_movement_id, created_by)
    values (run.id, source.lot_id, take, movement.id, auth.uid());
    remaining := remaining - take;
  end loop;
  if remaining > 0 then
    raise exception 'ของรอแพ็คไม่พอ (ขาด %)', remaining using errcode = 'check_violation';
  end if;

  update public.lots
  set batch_reference = (
    select string_agg(distinct wip.batch_reference, ', ')
    from public.packing_run_sources as source_row
    join public.lots as wip on wip.id = source_row.wip_fg_lot_id
    where source_row.packing_run_id = run.id)
  where id = saved_lot.id
  returning * into saved_lot;
  perform public.record_stock_movement(saved_lot.id, 'fg_receive', null, fg_location, total,
    'แพ็คจาก Batch', saved_lot.batch_reference, clean_device, target_order_id);
  if coalesce(array_length(photo_paths, 1), 0) > 0 then
    perform public.attach_files('lot', saved_lot.id, photo_paths, false, 'รูปแพ็ค/ลัง FG');
  end if;
  perform public.try_complete_packing(target_order_id);
  return saved_lot;
end;
$$;

-- ---------------------------------------------------------------------
-- 7) ฟังก์ชันใบส่งของ
-- ---------------------------------------------------------------------

-- ยอด FG พร้อมส่งของ Lot = ในคลัง FG (ผ่าน QC) − จองในใบส่งของที่รออนุมัติ
create function public.fg_lot_available(target_lot_id uuid, excluding_note_id uuid default null)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select sum(balance.quantity) from public.v_lot_location_balances as balance
    join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'fg'
    where balance.lot_id = target_lot_id), 0)
  - coalesce((
    select sum(item.base_units) from public.delivery_note_items as item
    join public.delivery_notes as note on note.id = item.delivery_note_id and note.status = 'pending_release'
    where item.lot_id = target_lot_id and note.id is distinct from excluding_note_id), 0)
$$;
revoke all on function public.fg_lot_available(uuid, uuid) from public, anon, authenticated;

-- สร้างใบส่งของ (รออนุมัติปล่อย)
--   items = [{ "lot_id": uuid, "base_units": 45000, "customer_po_item_id": uuid|null }]
--   ตัวอย่าง: FitLife 50 ลัง (45,000 ซอง) จาก FG-2611-004-01 → DN-2026-0012 รอผู้จัดการอนุมัติ
create function public.create_delivery_note(
  target_customer_id uuid,
  items jsonb,
  target_customer_po_id uuid default null,
  planned_ship_date date default null,
  carrier text default null,
  vehicle text default null,
  driver_name text default null,
  destination text default null,
  notes text default null
)
returns public.delivery_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.delivery_notes;
  customer_po public.customer_purchase_orders;
  item jsonb;
  lot_row public.lots;
  sku_customer uuid;
  po_item public.customer_po_items;
  quantity integer;
begin
  if not public.has_position('executive', 'factory_manager', 'packing', 'warehouse', 'planner') then
    raise exception 'ทำใบส่งของได้เฉพาะแพ็ค คลัง วางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not exists (select 1 from public.customers where id = target_customer_id) then
    raise exception 'เลือกลูกค้า' using errcode = 'check_violation';
  end if;
  if target_customer_po_id is not null then
    select * into customer_po from public.customer_purchase_orders where id = target_customer_po_id;
    if customer_po.id is null or customer_po.customer_id <> target_customer_id then
      raise exception 'PO ลูกค้าไม่ใช่ของลูกค้านี้' using errcode = 'check_violation';
    end if;
    if customer_po.status = 'cancelled' then
      raise exception 'PO ลูกค้านี้ยกเลิกแล้ว' using errcode = 'check_violation';
    end if;
  end if;
  if jsonb_typeof(items) is distinct from 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เลือก Lot FG อย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  insert into public.delivery_notes (customer_id, customer_po_id, planned_ship_date, carrier, vehicle, driver_name,
                                     destination, notes, created_by)
  values (target_customer_id, target_customer_po_id, planned_ship_date, nullif(btrim(carrier), ''), nullif(btrim(vehicle), ''),
          nullif(btrim(driver_name), ''), nullif(btrim(destination), ''), nullif(btrim(notes), ''), auth.uid())
  returning * into saved_note;
  for item in select * from jsonb_array_elements(items) loop
    quantity := (item ->> 'base_units')::integer;
    select * into lot_row from public.lots where id = (item ->> 'lot_id')::uuid for update;
    if lot_row.id is null or lot_row.lot_kind <> 'fg' then
      raise exception 'ไม่พบ Lot FG' using errcode = 'no_data_found';
    end if;
    if lot_row.status <> 'released' then
      raise exception 'Lot % ยังไม่ผ่าน QC FG (ส่งได้เฉพาะ "พร้อมส่ง")', lot_row.lot_number using errcode = 'check_violation';
    end if;
    if quantity is null or quantity <= 0 then
      raise exception 'กรอกจำนวนส่งของ Lot %', lot_row.lot_number using errcode = 'check_violation';
    end if;
    select customer_id into sku_customer from public.skus where id = lot_row.sku_id;
    if sku_customer is not null and sku_customer <> target_customer_id then
      raise exception 'Lot % เป็นสินค้าของลูกค้าอื่น', lot_row.lot_number using errcode = 'check_violation';
    end if;
    if public.fg_lot_available(lot_row.id, saved_note.id) < quantity then
      raise exception using errcode = 'check_violation',
        message = 'Lot ' || lot_row.lot_number || ' พร้อมส่งไม่พอ (เหลือ '
          || trim(to_char(public.fg_lot_available(lot_row.id, saved_note.id), 'FM999999990')) || ')';
    end if;
    po_item := null;
    if nullif(item ->> 'customer_po_item_id', '') is not null then
      select * into po_item from public.customer_po_items where id = (item ->> 'customer_po_item_id')::uuid;
    elsif target_customer_po_id is not null then
      select * into po_item from public.customer_po_items
      where customer_po_id = target_customer_po_id and sku_id = lot_row.sku_id
      order by sort_order limit 1;
    end if;
    if po_item.id is not null then
      if po_item.sku_id <> lot_row.sku_id then
        raise exception 'Lot % ไม่ใช่ SKU ของรายการ PO', lot_row.lot_number using errcode = 'check_violation';
      end if;
      if target_customer_po_id is not null and po_item.customer_po_id <> target_customer_po_id then
        raise exception 'รายการ PO ไม่อยู่ใน PO ลูกค้าที่เลือก' using errcode = 'check_violation';
      end if;
      if not exists (select 1 from public.customer_purchase_orders where id = po_item.customer_po_id and customer_id = target_customer_id) then
        raise exception 'รายการ PO ไม่ใช่ของลูกค้านี้' using errcode = 'check_violation';
      end if;
    end if;
    insert into public.delivery_note_items (delivery_note_id, lot_id, sku_id, customer_po_item_id, base_units, created_by)
    values (saved_note.id, lot_row.id, lot_row.sku_id, po_item.id, quantity, auth.uid());
  end loop;
  return saved_note;
end;
$$;

-- ผู้จัดการ/ผู้บริหารอนุมัติปล่อย (ตัด FG ออกจากคลัง = fg_dispatch) หรือไม่อนุมัติ (ต้องมีเหตุผล → ยกเลิก)
-- อนุมัติใบที่ตัวเองสร้างไม่ได้ · บันทึกชื่อ เวลา อุปกรณ์
create function public.decide_delivery_release(target_note_id uuid, approve boolean, note text default null, device text default null)
returns public.delivery_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.delivery_notes;
  item public.delivery_note_items;
  balance record;
  remaining numeric;
  take numeric;
  movement public.stock_movements;
  clean_device text := left(nullif(btrim(device), ''), 300);
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติปล่อยได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_note from public.delivery_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'pending_release' then
    raise exception 'ใบส่งของนี้ไม่ได้รออนุมัติแล้ว' using errcode = 'check_violation';
  end if;
  if saved_note.created_by = auth.uid() then
    raise exception 'อนุมัติใบส่งของของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve then
    if nullif(btrim(note), '') is null then
      raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
    end if;
    update public.delivery_notes
    set status = 'cancelled', cancel_reason = 'ไม่อนุมัติปล่อย: ' || btrim(note), cancelled_at = now(), cancelled_by = auth.uid(),
        release_device = clean_device
    where id = target_note_id returning * into saved_note;
    return saved_note;
  end if;
  for item in select * from public.delivery_note_items where delivery_note_id = target_note_id order by created_at loop
    remaining := item.base_units;
    for balance in
      select location.id as location_id, sum(movement_balance.quantity) as quantity
      from public.v_lot_location_balances as movement_balance
      join public.storage_locations as location on location.id = movement_balance.location_id and location.location_type = 'fg'
      where movement_balance.lot_id = item.lot_id
      group by location.id, location.sort_order, location.code
      having sum(movement_balance.quantity) > 0
      order by location.sort_order, location.code
    loop
      exit when remaining <= 0;
      take := least(remaining, balance.quantity);
      movement := public.record_stock_movement(item.lot_id, 'fg_dispatch', balance.location_id, null, take,
        'ส่งลูกค้า', saved_note.document_number, clean_device);
      remaining := remaining - take;
    end loop;
    if remaining > 0 then
      raise exception 'FG ในคลังไม่พอปล่อยตามใบส่งของ (ขาด %)', remaining using errcode = 'check_violation';
    end if;
    update public.delivery_note_items set stock_movement_id = movement.id where id = item.id;
  end loop;
  update public.delivery_notes
  set status = 'released', released_at = now(), released_by = auth.uid(), release_device = clean_device,
      release_note = nullif(btrim(note), '')
  where id = target_note_id returning * into saved_note;
  return saved_note;
end;
$$;

-- ออกรถ: รูปตอนขึ้นรถ (บังคับ) → กำลังส่ง
create function public.record_delivery_dispatch(
  target_note_id uuid,
  photo_paths text[],
  driver_name text default null,
  vehicle text default null,
  device text default null
)
returns public.delivery_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.delivery_notes;
begin
  if not public.has_position('executive', 'factory_manager', 'packing', 'warehouse') then
    raise exception 'บันทึกออกรถได้เฉพาะแพ็ค คลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_note from public.delivery_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'released' then
    raise exception 'ใบส่งของต้องอนุมัติปล่อยก่อนออกรถ' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปตอนออกรถอย่างน้อย 1 รูป' using errcode = 'check_violation';
  end if;
  update public.delivery_notes
  set status = 'in_transit', dispatched_at = now(), dispatched_by = auth.uid(),
      dispatch_device = left(nullif(btrim(device), ''), 300),
      driver_name = coalesce(nullif(btrim(record_delivery_dispatch.driver_name), ''), delivery_notes.driver_name),
      vehicle = coalesce(nullif(btrim(record_delivery_dispatch.vehicle), ''), delivery_notes.vehicle)
  where id = target_note_id returning * into saved_note;
  perform public.attach_files('delivery_dispatch', saved_note.id, photo_paths, false, 'รูปออกรถ ' || saved_note.document_number);
  return saved_note;
end;
$$;

-- ถึงแล้ว: ชื่อผู้รับ + รูปส่งมอบ/ลายเซ็นรับ (บังคับ)
create function public.record_delivery_arrival(
  target_note_id uuid,
  receiver_name text,
  photo_paths text[],
  note text default null,
  device text default null
)
returns public.delivery_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.delivery_notes;
begin
  if not public.has_position('executive', 'factory_manager', 'packing', 'warehouse') then
    raise exception 'บันทึกส่งถึงได้เฉพาะแพ็ค คลัง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_note from public.delivery_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'in_transit' then
    raise exception 'ใบส่งของนี้ยังไม่ได้ออกรถ' using errcode = 'check_violation';
  end if;
  if nullif(btrim(receiver_name), '') is null then
    raise exception 'กรอกชื่อผู้รับ' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(photo_paths, 1), 0) = 0 then
    raise exception 'ถ่ายรูปส่งมอบ/ลายเซ็นรับอย่างน้อย 1 รูป' using errcode = 'check_violation';
  end if;
  update public.delivery_notes
  set status = 'delivered', delivered_at = now(), delivered_by = auth.uid(), delivery_device = left(nullif(btrim(device), ''), 300),
      receiver_name = btrim(record_delivery_arrival.receiver_name), delivery_note = nullif(btrim(note), '')
  where id = target_note_id returning * into saved_note;
  perform public.attach_files('delivery_arrival', saved_note.id, photo_paths, false, 'รูปส่งถึง ' || saved_note.document_number);
  return saved_note;
end;
$$;

-- ยกเลิกใบส่งของที่ยังไม่อนุมัติ (ผู้สร้าง ผู้จัดการ ผู้บริหาร)
create function public.cancel_delivery_note(target_note_id uuid, reason text)
returns public.delivery_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.delivery_notes;
begin
  select * into saved_note from public.delivery_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'pending_release' then
    raise exception 'ยกเลิกได้เฉพาะใบที่ยังรออนุมัติ' using errcode = 'check_violation';
  end if;
  if saved_note.created_by is distinct from auth.uid() and not public.has_position('executive', 'factory_manager') then
    raise exception 'ยกเลิกได้เฉพาะผู้สร้าง ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.delivery_notes
  set status = 'cancelled', cancel_reason = btrim(reason), cancelled_at = now(), cancelled_by = auth.uid()
  where id = target_note_id returning * into saved_note;
  return saved_note;
end;
$$;

-- ---------------------------------------------------------------------
-- 8) ฟังก์ชันการเงิน (ผู้บริหาร + การเงิน)
-- ---------------------------------------------------------------------
create function public.require_billing_position()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.can_see_billing() then
    raise exception 'เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
end;
$$;
revoke all on function public.require_billing_position() from public, anon, authenticated;

-- ราคาขายต่อหน่วยเล็กสุดของรายการ PO ลูกค้า (ก่อน VAT) · ตัวอย่าง: 4.50 บาท/ซอง
create function public.set_customer_po_item_price(target_item_id uuid, unit_price numeric)
returns public.customer_po_item_prices
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.customer_po_item_prices;
begin
  perform public.require_billing_position();
  if not exists (select 1 from public.customer_po_items where id = target_item_id) then
    raise exception 'ไม่พบรายการ PO ลูกค้า' using errcode = 'no_data_found';
  end if;
  if unit_price is null or unit_price < 0 then
    raise exception 'ราคาต้องไม่ติดลบ' using errcode = 'check_violation';
  end if;
  insert into public.customer_po_item_prices (customer_po_item_id, unit_price, created_by)
  values (target_item_id, set_customer_po_item_price.unit_price, auth.uid())
  on conflict (customer_po_item_id) do update set unit_price = excluded.unit_price
  returning * into saved_row;
  return saved_row;
end;
$$;

-- ใบส่งของ (รายการ) ที่อยู่ในใบวางบิลที่ยังไม่ยกเลิกแล้ว
create function public.delivery_note_billed(target_note_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.billing_note_items as item
    join public.billing_notes as note on note.id = item.billing_note_id and note.status <> 'cancelled'
    where item.delivery_note_id = target_note_id)
$$;
revoke all on function public.delivery_note_billed(uuid) from public, anon;
grant execute on function public.delivery_note_billed(uuid) to authenticated;

-- ใบวางบิลรวมหลายใบส่งของของลูกค้าเดียวกัน
--   ราคา = ราคาของรายการ PO ลูกค้า (price_overrides = { delivery_note_item_id: ราคา } ใช้แทน/เติมเมื่อไม่ผูก PO)
--   ครบกำหนด = วันวางบิล + เครดิต (วัน) ของลูกค้า · ตัวอย่าง: วางบิล 1 ธ.ค. เครดิต 30 วัน → ครบกำหนด 31 ธ.ค.
--   ตัวอย่างยอด: 45,000 ซอง × 4.50 = 202,500 · VAT 7% 14,175 · รวม 216,675
create function public.create_billing_note(
  target_customer_id uuid,
  delivery_note_ids uuid[],
  vat_percent numeric default 7,
  billed_on date default null,
  price_overrides jsonb default '{}'::jsonb,
  notes text default null
)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
  delivery public.delivery_notes;
  item record;
  price numeric;
  bill_date date := coalesce(billed_on, (now() at time zone 'Asia/Bangkok')::date);
  credit integer;
  running_subtotal numeric := 0;
  vat numeric;
begin
  perform public.require_billing_position();
  if coalesce(vat_percent, -1) not in (0, 7) then
    raise exception 'VAT ต้องเป็น 7%% หรือ 0%%' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(delivery_note_ids, 1), 0) = 0 then
    raise exception 'เลือกใบส่งของอย่างน้อย 1 ใบ' using errcode = 'check_violation';
  end if;
  select coalesce((select credit_days from public.customer_finance_terms where customer_id = target_customer_id), 0) into credit;
  insert into public.billing_notes (customer_id, billed_on, credit_days, due_date, vat_percent, subtotal, vat_amount, total_amount,
                                    notes, created_by)
  values (target_customer_id, bill_date, credit, bill_date + credit, create_billing_note.vat_percent, 0, 0, 0,
          nullif(btrim(create_billing_note.notes), ''), auth.uid())
  returning * into saved_note;
  for delivery in select * from public.delivery_notes where id = any (delivery_note_ids) for update loop
    if delivery.customer_id <> target_customer_id then
      raise exception 'ใบส่งของ % เป็นของลูกค้าอื่น', delivery.document_number using errcode = 'check_violation';
    end if;
    if delivery.status not in ('released', 'in_transit', 'delivered') then
      raise exception 'ใบส่งของ % ยังไม่ได้ปล่อยของ', delivery.document_number using errcode = 'check_violation';
    end if;
    if public.delivery_note_billed(delivery.id) then
      raise exception 'ใบส่งของ % วางบิลไปแล้ว', delivery.document_number using errcode = 'check_violation';
    end if;
    for item in
      select note_item.*, po_price.unit_price as po_unit_price, sku.code as sku_code
      from public.delivery_note_items as note_item
      join public.skus as sku on sku.id = note_item.sku_id
      left join public.customer_po_item_prices as po_price on po_price.customer_po_item_id = note_item.customer_po_item_id
      where note_item.delivery_note_id = delivery.id
    loop
      price := coalesce((price_overrides ->> item.id::text)::numeric, item.po_unit_price);
      if price is null or price < 0 then
        raise exception 'ยังไม่มีราคา % ในใบส่งของ % — ใส่ราคาที่ PO ลูกค้า หรือกรอกราคา', item.sku_code, delivery.document_number
          using errcode = 'check_violation';
      end if;
      insert into public.billing_note_items (billing_note_id, delivery_note_item_id, delivery_note_id, sku_id, base_units,
                                             unit_price, amount, created_by)
      values (saved_note.id, item.id, delivery.id, item.sku_id, item.base_units, price, round(item.base_units * price, 2), auth.uid());
      running_subtotal := running_subtotal + round(item.base_units * price, 2);
    end loop;
  end loop;
  if (select count(distinct delivery_note_id) from public.billing_note_items where billing_note_id = saved_note.id)
     <> (select count(distinct id) from unnest(delivery_note_ids) as id) then
    raise exception 'ไม่พบใบส่งของบางใบ' using errcode = 'no_data_found';
  end if;
  vat := round(running_subtotal * create_billing_note.vat_percent / 100, 2);
  update public.billing_notes set subtotal = running_subtotal, vat_amount = vat,
    total_amount = running_subtotal + vat
  where id = saved_note.id returning * into saved_note;
  return saved_note;
end;
$$;

-- รับเงิน: วันรับ ยอด วิธี · ยอดไม่เท่ายอดบิลต้องมีหมายเหตุ
create function public.record_billing_payment(
  target_note_id uuid,
  paid_on date,
  paid_amount numeric,
  payment_method text,
  note text default null
)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
begin
  perform public.require_billing_position();
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'billed' then
    raise exception 'ใบวางบิลนี้ไม่ได้รอรับเงิน' using errcode = 'check_violation';
  end if;
  if paid_on is null or paid_amount is null or paid_amount <= 0 then
    raise exception 'กรอกวันที่และยอดรับเงิน' using errcode = 'check_violation';
  end if;
  if coalesce(payment_method, '') not in ('transfer', 'cash', 'cheque', 'other') then
    raise exception 'เลือกวิธีรับเงิน' using errcode = 'check_violation';
  end if;
  if paid_amount <> saved_note.total_amount and nullif(btrim(note), '') is null then
    raise exception 'ยอดรับไม่เท่ายอดบิล — ใส่หมายเหตุ (เช่น หัก ณ ที่จ่าย)' using errcode = 'check_violation';
  end if;
  update public.billing_notes
  set status = 'paid', paid_on = record_billing_payment.paid_on, paid_amount = record_billing_payment.paid_amount,
      payment_method = record_billing_payment.payment_method, payment_note = nullif(btrim(note), ''),
      paid_recorded_at = now(), paid_recorded_by = auth.uid()
  where id = target_note_id returning * into saved_note;
  return saved_note;
end;
$$;

create function public.cancel_billing_note(target_note_id uuid, reason text)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
begin
  perform public.require_billing_position();
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'billed' then
    raise exception 'ยกเลิกได้เฉพาะใบที่ยังไม่รับเงิน' using errcode = 'check_violation';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.billing_notes
  set status = 'cancelled', cancel_reason = btrim(reason), cancelled_at = now(), cancelled_by = auth.uid()
  where id = target_note_id returning * into saved_note;
  return saved_note;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.pack_wip_fg(uuid, jsonb, text, text[], text)',
    'public.create_delivery_note(uuid, jsonb, uuid, date, text, text, text, text, text)',
    'public.decide_delivery_release(uuid, boolean, text, text)',
    'public.record_delivery_dispatch(uuid, text[], text, text, text)',
    'public.record_delivery_arrival(uuid, text, text[], text, text)',
    'public.cancel_delivery_note(uuid, text)',
    'public.set_customer_po_item_price(uuid, numeric)',
    'public.create_billing_note(uuid, uuid[], numeric, date, jsonb, text)',
    'public.record_billing_payment(uuid, date, numeric, text, text)',
    'public.cancel_billing_note(uuid, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- 9) Views
-- ---------------------------------------------------------------------

-- WIP-FG รอแพ็คต่อใบสั่งผลิต (หน้าแพ็ค mockup 09) · ตัวอย่าง: MO-2026-0004 · 3 Batch · 59,400 ซอง
create view public.v_packing_queue
with (security_invoker = true)
as
select
  production_order.id as production_order_id,
  production_order.document_number as production_order_number,
  production_order.status as production_order_status,
  production_order.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  customer.name as customer_name,
  customer_po.document_number as customer_po_number,
  customer_po.customer_reference,
  sum(balance.quantity) as waiting_base_units,
  count(distinct lot.id) as lot_count,
  string_agg(distinct lot.batch_reference, ', ') as batch_numbers,
  min(lot.received_at) as oldest_at
from public.v_lot_location_balances as balance
join public.lots as lot on lot.id = balance.lot_id and lot.lot_kind = 'wip_fg'
join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'awaiting_packing'
join public.production_orders as production_order on production_order.id = lot.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.customers as customer on customer.id = production_order.customer_id
left join public.customer_po_items as po_item on po_item.id = production_order.customer_po_item_id
left join public.customer_purchase_orders as customer_po on customer_po.id = po_item.customer_po_id
where balance.quantity > 0
group by production_order.id, sku.id, customer.id, customer_po.id;
comment on view public.v_packing_queue is 'ของรอแพ็ค (Lot WIP-FG ห้องรอแพ็ค) รวมต่อใบสั่งผลิต';

create view public.v_packing_runs
with (security_invoker = true)
as
select
  run.*,
  fg_lot.lot_number as fg_lot_number,
  fg_lot.status as fg_lot_status,
  fg_lot.batch_reference,
  production_order.document_number as production_order_number,
  sku.code as sku_code,
  sku.name as sku_name,
  coalesce(nullif(packer.nickname, ''), packer.full_name) as packed_by_name
from public.packing_runs as run
join public.lots as fg_lot on fg_lot.id = run.fg_lot_id
join public.production_orders as production_order on production_order.id = run.production_order_id
join public.skus as sku on sku.id = run.sku_id
left join public.profiles as packer on packer.id = run.created_by;

-- ย้อนรอย Lot FG → แพ็ค → Lot WIP-FG → Batch → Lot วัตถุดิบ/บรรจุภัณฑ์ที่ใช้จริง (Code เท่านั้น)
create view public.v_fg_lot_trace
with (security_invoker = true)
as
select
  run.fg_lot_id,
  run.id as packing_run_id,
  source.wip_fg_lot_id,
  wip_lot.lot_number as wip_fg_lot_number,
  source.base_units as packed_base_units,
  batch.id as batch_id,
  batch.batch_number,
  usage_row.usage_kind,
  material.code as material_code,
  material.stock_unit,
  material_lot.id as material_lot_id,
  material_lot.lot_number as material_lot_number,
  usage_row.quantity
from public.packing_runs as run
join public.packing_run_sources as source on source.packing_run_id = run.id
join public.lots as wip_lot on wip_lot.id = source.wip_fg_lot_id
left join public.production_batches as batch on batch.id = wip_lot.production_batch_id
left join lateral (
  select 'formula'::text as usage_kind, weighing.lot_id, weighing.material_id, sum(weighing.weighed_quantity) as quantity
  from public.batch_weighings as weighing
  join public.batch_steps as step on step.id = weighing.batch_step_id
  where step.batch_id = batch.id
  group by weighing.lot_id, weighing.material_id
  union all
  select 'packaging', use_row.lot_id, use_row.material_id, sum(use_row.quantity)
  from public.batch_packaging_uses as use_row
  join public.batch_steps as step on step.id = use_row.batch_step_id
  where step.batch_id = batch.id
  group by use_row.lot_id, use_row.material_id
) as usage_row on true
left join public.lots as material_lot on material_lot.id = usage_row.lot_id
left join public.materials as material on material.id = usage_row.material_id;
comment on view public.v_fg_lot_trace is 'ย้อนรอย Lot FG ถึง Batch และ Lot วัตถุดิบ (Code + ปริมาณ · ไม่มีชื่อสาร)';

-- Lot FG พร้อมส่ง (ผ่าน QC ในคลัง FG) − จองในใบส่งของที่รออนุมัติ · fifo_rank ต่อ SKU (รับก่อนส่งก่อน)
create view public.v_fg_available_lots
with (security_invoker = true)
as
with fg_balances as (
  select balance.lot_id, sum(balance.quantity) as fg_quantity
  from public.v_lot_location_balances as balance
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'fg'
  group by balance.lot_id
  having sum(balance.quantity) > 0
),
reserved as (
  select item.lot_id, sum(item.base_units) as reserved_quantity
  from public.delivery_note_items as item
  join public.delivery_notes as note on note.id = item.delivery_note_id and note.status = 'pending_release'
  group by item.lot_id
)
select
  lot.id as lot_id,
  lot.lot_number,
  lot.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  sku.customer_id as sku_customer_id,
  lot.production_order_id,
  production_order.document_number as production_order_number,
  lot.batch_reference,
  lot.received_at,
  fg_balances.fg_quantity,
  coalesce(reserved.reserved_quantity, 0) as reserved_quantity,
  fg_balances.fg_quantity - coalesce(reserved.reserved_quantity, 0) as available_quantity,
  row_number() over (partition by lot.sku_id order by lot.received_at, lot.lot_number) as fifo_rank
from fg_balances
join public.lots as lot on lot.id = fg_balances.lot_id and lot.lot_kind = 'fg' and lot.status = 'released'
join public.skus as sku on sku.id = lot.sku_id
left join public.production_orders as production_order on production_order.id = lot.production_order_id
left join reserved on reserved.lot_id = lot.id;
comment on view public.v_fg_available_lots is 'Lot FG พร้อมส่ง: ในคลัง FG − จองในใบส่งของรออนุมัติ · FIFO ต่อ SKU';

create view public.v_delivery_notes
with (security_invoker = true)
as
select
  note.*,
  customer.name as customer_name,
  customer.address as customer_address,
  customer.contact_name as customer_contact_name,
  customer.phone as customer_phone,
  customer_po.document_number as customer_po_number,
  customer_po.customer_reference,
  (select count(*) from public.delivery_note_items as item where item.delivery_note_id = note.id) as item_count,
  (select coalesce(sum(item.base_units), 0) from public.delivery_note_items as item where item.delivery_note_id = note.id) as total_base_units,
  public.delivery_note_billed(note.id) and public.can_see_billing() as is_billed,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(releaser.nickname, ''), releaser.full_name) as released_by_name,
  coalesce(nullif(dispatcher.nickname, ''), dispatcher.full_name) as dispatched_by_name,
  coalesce(nullif(deliverer.nickname, ''), deliverer.full_name) as delivered_by_name
from public.delivery_notes as note
join public.customers as customer on customer.id = note.customer_id
left join public.customer_purchase_orders as customer_po on customer_po.id = note.customer_po_id
left join public.profiles as creator on creator.id = note.created_by
left join public.profiles as releaser on releaser.id = note.released_by
left join public.profiles as dispatcher on dispatcher.id = note.dispatched_by
left join public.profiles as deliverer on deliverer.id = note.delivered_by;
comment on view public.v_delivery_notes is 'ใบส่งของ + ลูกค้า PO จำนวนรวม ผู้ทำแต่ละขั้น (ไม่มีราคา)';

create view public.v_delivery_note_items
with (security_invoker = true)
as
select
  item.*,
  lot.lot_number,
  lot.batch_reference,
  sku.code as sku_code,
  sku.name as sku_name,
  production_order.document_number as production_order_number
from public.delivery_note_items as item
join public.lots as lot on lot.id = item.lot_id
join public.skus as sku on sku.id = item.sku_id
left join public.production_orders as production_order on production_order.id = lot.production_order_id;

-- PO ลูกค้า: เพิ่ม "ส่งแล้ว" (ใบส่งของที่ปล่อยของแล้ว) — คอลัมน์เดิมเหมือนเดิม
-- ตัวอย่าง: สั่ง 59,400 · ส่ง DN-0011 18,000 + DN-0012 45,000 (รออนุมัติ ไม่นับ) → ส่งแล้ว 18,000 จาก 59,400
create or replace view public.v_customer_po_item_progress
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
  ), 0) as produced_base_units,
  coalesce((
    select sum(note_item.base_units)
    from public.delivery_note_items as note_item
    join public.delivery_notes as note on note.id = note_item.delivery_note_id
      and note.status in ('released', 'in_transit', 'delivered')
    where note_item.customer_po_item_id = item.id
  ), 0) as shipped_base_units
from public.customer_po_items as item
left join public.production_orders as production_order on production_order.customer_po_item_id = item.id
left join public.boms as bom on bom.id = production_order.bom_id
group by item.id;

-- ---- การเงิน (ผู้บริหาร + การเงินเท่านั้น) ----
-- สถานะเงิน: paid รับเงินแล้ว · overdue เกินกำหนด · due_soon ครบกำหนดใน 7 วัน · billed วางบิลแล้ว · cancelled
create view public.v_billing_notes
with (security_invoker = true)
as
select
  note.*,
  customer.name as customer_name,
  customer.address as customer_address,
  customer.tax_id as customer_tax_id,
  note.due_date - (now() at time zone 'Asia/Bangkok')::date as days_until_due,
  case
    when note.status = 'paid' then 'paid'
    when note.status = 'cancelled' then 'cancelled'
    when note.due_date < (now() at time zone 'Asia/Bangkok')::date then 'overdue'
    when note.due_date <= (now() at time zone 'Asia/Bangkok')::date + 7 then 'due_soon'
    else 'billed'
  end as payment_state,
  (select string_agg(distinct delivery.document_number, ', ')
   from public.billing_note_items as item join public.delivery_notes as delivery on delivery.id = item.delivery_note_id
   where item.billing_note_id = note.id) as delivery_note_numbers,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(receiver.nickname, ''), receiver.full_name) as paid_recorded_by_name
from public.billing_notes as note
join public.customers as customer on customer.id = note.customer_id
left join public.profiles as creator on creator.id = note.created_by
left join public.profiles as receiver on receiver.id = note.paid_recorded_by
where public.can_see_billing();
comment on view public.v_billing_notes is 'ใบวางบิล + สถานะเงิน (เกินกำหนด/ครบใน 7 วัน) — เฉพาะผู้บริหาร/การเงิน';

create view public.v_billing_note_items
with (security_invoker = true)
as
select
  item.*,
  delivery.document_number as delivery_note_number,
  coalesce(delivery.delivered_at, delivery.dispatched_at, delivery.released_at) as shipped_at,
  customer_po.customer_reference,
  customer_po.document_number as customer_po_number,
  sku.code as sku_code,
  sku.name as sku_name,
  lot.lot_number
from public.billing_note_items as item
join public.delivery_notes as delivery on delivery.id = item.delivery_note_id
join public.delivery_note_items as note_item on note_item.id = item.delivery_note_item_id
join public.lots as lot on lot.id = note_item.lot_id
join public.skus as sku on sku.id = item.sku_id
left join public.customer_purchase_orders as customer_po on customer_po.id = delivery.customer_po_id
where public.can_see_billing();

-- รอวางบิล: ใบส่งของที่ปล่อยของแล้วแต่ยังไม่อยู่ในใบวางบิล + ยอดประมาณจากราคา PO (ไม่มีราคา = missing_price_count)
create view public.v_unbilled_delivery_notes
with (security_invoker = true)
as
select
  note.id as delivery_note_id,
  note.document_number,
  note.customer_id,
  customer.name as customer_name,
  note.status,
  customer_po.document_number as customer_po_number,
  customer_po.customer_reference,
  coalesce(note.delivered_at, note.dispatched_at, note.released_at) as shipped_at,
  sum(item.base_units) as total_base_units,
  sum(round(item.base_units * po_price.unit_price, 2)) as estimated_subtotal,
  count(*) filter (where po_price.unit_price is null) as missing_price_count
from public.delivery_notes as note
join public.customers as customer on customer.id = note.customer_id
join public.delivery_note_items as item on item.delivery_note_id = note.id
left join public.customer_po_item_prices as po_price on po_price.customer_po_item_id = item.customer_po_item_id
left join public.customer_purchase_orders as customer_po on customer_po.id = note.customer_po_id
where note.status in ('released', 'in_transit', 'delivered')
  and not public.delivery_note_billed(note.id)
  and public.can_see_billing()
group by note.id, customer.id, customer_po.id;
comment on view public.v_unbilled_delivery_notes is 'ใบส่งของรอวางบิล — เฉพาะผู้บริหาร/การเงิน';

revoke all on public.v_packing_queue, public.v_packing_runs, public.v_fg_lot_trace, public.v_fg_available_lots,
  public.v_delivery_notes, public.v_delivery_note_items, public.v_billing_notes, public.v_billing_note_items,
  public.v_unbilled_delivery_notes from anon, public;
grant select on public.v_packing_queue, public.v_packing_runs, public.v_fg_lot_trace, public.v_fg_available_lots,
  public.v_delivery_notes, public.v_delivery_note_items, public.v_billing_notes, public.v_billing_note_items,
  public.v_unbilled_delivery_notes to authenticated;

-- #####################################################################
-- บันทึกว่ารัน migration ไหนไปแล้ว (รูปแบบเดียวกับ Supabase CLI)
-- #####################################################################

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (
  version text primary key,
  statements text[],
  name text
);
insert into supabase_migrations.schema_migrations (version, name) values
  ('202612051000', 'packing_shipping_billing')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612051000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
