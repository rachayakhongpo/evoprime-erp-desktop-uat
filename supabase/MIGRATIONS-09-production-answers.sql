-- =====================================================================
-- MIGRATIONS-09 — ชุดที่ 9: เลข Batch แบบ B-2611-004-2 · ชั่งไม่ต้องรอ QC · บรรจุตัดบรรจุภัณฑ์อัตโนมัติ
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → เสร็จ ไม่ต้องทำอะไรต่อ
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612031000_production_answers.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000')) <> 21 then
    raise exception 'ต้องรัน MIGRATIONS-08-production.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612031000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612031000_production_answers.sql
-- #####################################################################

-- =====================================================================
-- Migration 22: ปรับหน้าผลิตตามคำตอบ PR #12
-- ทำอะไร:
--   1) เลข Batch แบบ mockup: B-ปีเดือน-เลขใบสั่งผลิต 3 หลัก-ลำดับ · ตัวอย่าง: MO-2026-0004 สร้าง พ.ย. 2026 → B-2611-004-2
--      (Batch ที่สร้างไปแล้วคงเลขเดิม — เลขแก้ไม่ได้)
--   2) ขั้นชั่งไม่ต้องรอ QC: จบขั้นชั่ง = ผ่านทันที ไปขั้นผสมได้ · ขั้นชั่งที่ค้าง "รอ QC" อยู่ ถูกปล่อยผ่านให้
--      แม่แบบ "QC ชั่ง" ปิดใช้งาน (เปิดใหม่ได้ในตั้งค่าถ้าต้องการสุ่มตรวจ)
--   3) บรรจุ: บันทึกรอบ = ตัดบรรจุภัณฑ์จาก WIP อัตโนมัติตามจำนวนที่บรรจุได้ (ต่อหน่วยตาม BOM × จำนวน)
--      Loss/ซองเสีย ฝ่ายผลิตตัดเพิ่มเองด้วยปุ่ม "ตัดเพิ่ม" (record_packaging_use เดิม)
--      ตัวอย่าง: รอบ 1 บรรจุ 5,000 ซอง · ซองฟอยล์ 1 ใบ/ซอง → ตัด 5,000 อัตโนมัติ · ซองเสีย 12 → ตัดเพิ่ม 12 เอง
-- Rollback: supabase/rollbacks/202612031000_production_answers.rollback.sql
-- =====================================================================

-- ตัดบรรจุภัณฑ์จาก WIP ตามจำนวนที่บรรจุได้ (ใช้ภายใน) — หลาย Lot เรียงรับก่อนใช้ก่อน
-- ตัวอย่าง: ซองฟอยล์ 1 ใบ/ซอง · บรรจุได้ 5,000 → ตัด 5,000 จาก Lot เก่าสุดใน WIP (ไม่พอ = ต่อ Lot ถัดไป · รวมไม่พอ = ขอเบิกเสริม)
create function public.consume_packaging_for_fill(target_step_id uuid, filled integer, round_number integer, device text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id uuid;
  wip_id uuid;
  target record;
  wip_lot record;
  remaining numeric;
  take numeric;
  movement public.stock_movements;
  material_code text;
  used integer := 0;
begin
  select batch.production_order_id into order_id
  from public.batch_steps as step join public.production_batches as batch on batch.id = step.batch_id
  where step.id = target_step_id;
  wip_id := public.ensure_wip_location(order_id);
  for target in
    select material_id, quantity_per_unit from public.v_batch_packaging_targets
    where batch_step_id = target_step_id and quantity_per_unit > 0
  loop
    remaining := round(target.quantity_per_unit * filled, 4);
    for wip_lot in
      select balance.lot_id, balance.quantity
      from public.v_lot_location_balances as balance
      join public.lots as lot on lot.id = balance.lot_id and lot.material_id = target.material_id
      where balance.location_id = wip_id and balance.quantity > 0
      order by lot.received_at, lot.lot_number
    loop
      exit when remaining <= 0;
      take := least(remaining, wip_lot.quantity);
      movement := public.record_stock_movement(wip_lot.lot_id, 'consume', wip_id, null, take,
        'ใช้ในการผลิต (บรรจุ อัตโนมัติ)', 'รอบ ' || round_number, device, order_id);
      insert into public.batch_packaging_uses (batch_step_id, material_id, lot_id, quantity, stock_movement_id, note, created_by)
      values (target_step_id, target.material_id, wip_lot.lot_id, take, movement.id, 'ตัดอัตโนมัติ รอบ ' || round_number, auth.uid());
      remaining := remaining - take;
      used := used + 1;
    end loop;
    if remaining > 0 then
      select code into material_code from public.materials where id = target.material_id;
      raise exception using errcode = 'check_violation',
        message = material_code || ' ใน WIP ไม่พอตัดตามจำนวนบรรจุ (ขาด ' || trim(to_char(remaining, 'FM999999990.####')) || ') — ขอเบิกเสริมก่อน';
    end if;
  end loop;
  return used;
end;
$$;
revoke all on function public.consume_packaging_for_fill(uuid, integer, integer, text) from public, anon, authenticated;

create or replace function public.create_production_batches(target_order_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  production_order public.production_orders;
  default_room uuid;
  batch_row public.production_batches;
  next_index integer;
  created integer := 0;
begin
  if not public.has_position('executive', 'factory_manager', 'planner', 'production') then
    raise exception 'สร้าง Batch ได้เฉพาะผลิต วางแผน ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into production_order from public.production_orders where id = target_order_id for update;
  if production_order.id is null or production_order.status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตปิด/ยกเลิกแล้ว หรือไม่พบ' using errcode = 'check_violation';
  end if;
  select production_room_id into default_room from public.plan_activities
  where production_order_id = target_order_id and activity_type = 'mixing' and status <> 'cancelled' and production_room_id is not null
  order by planned_start limit 1;
  for next_index in 1 .. production_order.planned_batch_count loop
    if not exists (select 1 from public.production_batches where production_order_id = target_order_id and batch_index = next_index) then
      insert into public.production_batches (batch_number, production_order_id, batch_index, production_room_id, created_by)
      -- B-ปีเดือน(ค.ศ. 2 หลัก ตามวันสร้างใบสั่งผลิต)-เลขรันใบสั่งผลิต 3 หลัก-ลำดับ Batch · ตัวอย่าง: MO-2026-0004 (พ.ย. 2026) → B-2611-004-2
      values ('B-' || to_char(production_order.created_at at time zone 'Asia/Bangkok', 'YYMM') || '-'
                || lpad(coalesce(substring(production_order.document_number from '([0-9]+)$'), '0')::integer::text, 3, '0')
                || '-' || next_index,
              target_order_id, next_index, default_room, auth.uid())
      returning * into batch_row;
      insert into public.batch_steps (batch_id, step_type, step_order, production_room_id, created_by)
      values (batch_row.id, 'weighing', 1, default_room, auth.uid()),
             (batch_row.id, 'mixing', 2, default_room, auth.uid()),
             (batch_row.id, 'filling', 3, default_room, auth.uid());
      created := created + 1;
    end if;
  end loop;
  return created;
end;
$$;

create or replace function public.finish_batch_step(target_step_id uuid, deviation_reasons jsonb default '{}'::jsonb, device text default null)
returns public.batch_steps
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  tolerance numeric;
  target_row record;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'จบขั้นได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into step from public.batch_steps where id = target_step_id for update;
  if step.id is null or step.status <> 'in_progress' then
    raise exception 'ขั้นนี้ไม่ได้อยู่ระหว่างทำ' using errcode = 'check_violation';
  end if;
  if step.step_type = 'weighing' then
    select weighing_tolerance_percent into tolerance from public.inventory_settings limit 1;
    for target_row in
      select quantity.material_id, material.code, sum(quantity.quantity_per_batch) as target_quantity,
             coalesce((select sum(weighing.weighed_quantity) from public.batch_weighings as weighing
                       where weighing.batch_step_id = target_step_id and weighing.material_id = quantity.material_id), 0) as weighed
      from public.production_batches as batch
      join public.production_orders as production_order on production_order.id = batch.production_order_id
      join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
      join public.bom_items as item on item.id = quantity.bom_item_id and item.usage_basis = 'per_batch'
      join public.materials as material on material.id = quantity.material_id
      where batch.id = step.batch_id
      group by quantity.material_id, material.code
    loop
      if target_row.weighed = 0 then
        raise exception using errcode = 'check_violation', message = 'ยังไม่ได้ชั่ง ' || target_row.code;
      end if;
      if abs(target_row.weighed - target_row.target_quantity) > target_row.target_quantity * coalesce(tolerance, 1) / 100 then
        if nullif(btrim(coalesce(deviation_reasons ->> target_row.material_id::text,
               (select string_agg(weighing.deviation_reason, ' · ') from public.batch_weighings as weighing
                where weighing.batch_step_id = target_step_id and weighing.material_id = target_row.material_id))), '') is null then
          raise exception using errcode = 'check_violation',
            message = target_row.code || ' ชั่งต่างจากเป้าเกิน ' || trim(to_char(coalesce(tolerance, 1), 'FM990.##')) || '% — ใส่เหตุผล';
        end if;
        insert into public.batch_weighing_deviations (batch_step_id, material_id, target_quantity, weighed_quantity, deviation_percent, reason, created_by)
        values (target_step_id, target_row.material_id, target_row.target_quantity, target_row.weighed,
                round((target_row.weighed - target_row.target_quantity) / target_row.target_quantity * 100, 2),
                coalesce(nullif(btrim(deviation_reasons ->> target_row.material_id::text), ''),
                  (select string_agg(weighing.deviation_reason, ' · ') from public.batch_weighings as weighing
                   where weighing.batch_step_id = target_step_id and weighing.material_id = target_row.material_id)),
                auth.uid())
        on conflict (batch_step_id, material_id) do nothing;
      end if;
    end loop;
  elsif step.step_type = 'filling' and not exists (select 1 from public.batch_fill_rounds where batch_step_id = target_step_id) then
    raise exception 'ยังไม่ได้บันทึกรอบบรรจุ' using errcode = 'check_violation';
  end if;
  -- ขั้นชั่งไม่ต้องรอ QC (คำตอบ PR #12 ข้อ 3) → ผ่านทันที ไปขั้นผสมได้ · ผสม/บรรจุ → รอ QC
  update public.batch_steps
  set status = case when step.step_type = 'weighing' then 'passed' else 'qc_pending' end,
      finished_at = now(), finished_by = auth.uid(), device = left(nullif(btrim(finish_batch_step.device), ''), 300)
  where id = target_step_id
  returning * into step;
  if step.status = 'passed' then
    perform public.refresh_batch_status(step.batch_id);
    perform public.sync_plan_activity_status((select production_order_id from public.production_batches where id = step.batch_id), step.step_type);
  end if;
  return step;
end;
$$;

create or replace function public.record_fill_round(
  target_step_id uuid,
  filled_units integer,
  waste_units integer default 0,
  waste_powder_quantity numeric default 0,
  note text default null,
  device text default null
)
returns public.batch_fill_rounds
language plpgsql
security definer
set search_path = ''
as $$
declare
  step public.batch_steps;
  saved_row public.batch_fill_rounds;
begin
  if not public.has_position('executive', 'factory_manager', 'production') then
    raise exception 'บันทึกการบรรจุได้เฉพาะฝ่ายผลิต ผู้จัดการ หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  step := public.require_step_in_progress(target_step_id, 'filling');
  if coalesce(filled_units, 0) <= 0 and coalesce(waste_units, 0) <= 0 then
    raise exception 'กรอกจำนวนที่บรรจุได้' using errcode = 'check_violation';
  end if;
  insert into public.batch_fill_rounds (batch_step_id, round_number, filled_units, waste_units, waste_powder_quantity, note, device, created_by)
  values (target_step_id,
          coalesce((select max(round_number) from public.batch_fill_rounds where batch_step_id = target_step_id), 0) + 1,
          coalesce(record_fill_round.filled_units, 0), coalesce(record_fill_round.waste_units, 0),
          coalesce(record_fill_round.waste_powder_quantity, 0), nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  -- ตัดบรรจุภัณฑ์อัตโนมัติตามจำนวนที่บรรจุได้ (คำตอบ PR #12 ข้อ 4) · Loss/ซองเสียไปตัดเพิ่มเองภายหลัง
  if saved_row.filled_units > 0 then
    perform public.consume_packaging_for_fill(target_step_id, saved_row.filled_units, saved_row.round_number, device);
  end if;
  return saved_row;
end;
$$;

-- ขั้นชั่งที่ค้าง "รอ QC" → ผ่าน (ไม่ต้องรอ QC แล้ว)
update public.batch_steps set status = 'passed' where step_type = 'weighing' and status = 'qc_pending';
select public.refresh_batch_status(id) from public.production_batches where status = 'weighing';

update public.qc_form_templates set is_active = false where checkpoint = 'weighing' and is_active;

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
  ('202612031000', 'production_answers')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612031000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
