-- =====================================================================
-- MIGRATIONS-03 — ชุดที่ 3: หน้าแก้สูตร BOM แบบ v1.11 (Loss/น้ำหนักต่อซอง) · คำขอเลื่อนแผน
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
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
-- ประกอบด้วย 2 migration ตามลำดับ:
--   1. 202611271000_bom_formula_editor.sql
--   2. 202611271010_plan_reschedule_requests.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030')) <> 8 then
    raise exception 'ต้องรัน MIGRATIONS-02-orders-planning.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202611271000', '202611271010')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/2: 202611271000_bom_formula_editor.sql
-- #####################################################################

-- =====================================================================
-- Migration 9: หน้าแก้สูตร BOM แบบระบบเดิม v1.11 (Loss Allowance · น้ำหนักต่อซอง · บันทึกทั้งสูตรครั้งเดียว)
-- ทำอะไร:
--   1) boms + คอลัมน์ unit_weight_grams (น้ำหนัก 1 หน่วยเล็กสุด เช่น ซองละ 10 g) และ loss_allowance_percent
--   2) is_bom_in_use(): BOM ถูกใช้แล้วหรือยัง (มีใบสั่งผลิตหรือการจองอ้างถึง)
--   3) เปลี่ยนกติกาแก้ BOM: เดิม "ไม่ใช่ร่าง = ห้ามแก้" → ใหม่ "เคยถูกใช้แล้ว = ห้ามแก้" (ยังไม่เคยใช้ แก้ทับได้)
--   4) save_bom_formula(): บันทึกทั้งสูตรในคำสั่งเดียว — ยังไม่เคยใช้ → แก้ทับเวอร์ชันเดิม · เคยใช้ → สร้างเวอร์ชันใหม่อัตโนมัติ
--      แล้วเปิดใช้ทันที (ใบสั่งผลิตเก่ายังชี้เวอร์ชันเดิม — ย้อนรอยได้)
--   5) v_bom_item_quantities + issue_quantity_per_batch (รวม Loss) · ยอดแผนจอง/ใบสั่งผลิตใช้ยอดรวม Loss (แบบ v1.11)
-- สูตร Loss (ใช้กับวัตถุดิบที่คิดต่อ Batch เท่านั้น ไม่รวมบรรจุภัณฑ์ — แบบ v1.11):
--   ตัวอย่าง: สูตร 100 kg + Loss 2% → เบิก 102 kg
-- ค่าเริ่มต้น Loss ในฐานข้อมูล = 0 (BOM เดิมที่มีอยู่ตัวเลขไม่เปลี่ยน) · หน้าแก้สูตรตั้งค่าเริ่มต้น 2% ให้ BOM ใหม่
-- ความลับสูตร/ต้นทุน/RLS: เหมือนเดิมทุกอย่าง (ฟังก์ชันใช้สิทธิ์ของผู้เรียก)
-- Rollback: supabase/rollbacks/202611271000_bom_formula_editor.rollback.sql
-- =====================================================================

alter table public.boms
  add column unit_weight_grams numeric(12, 4) check (unit_weight_grams > 0),
  add column loss_allowance_percent numeric(5, 2) not null default 0
    check (loss_allowance_percent between 0 and 50);
comment on column public.boms.unit_weight_grams is 'น้ำหนักสุทธิ 1 หน่วยเล็กสุด (กรัม) เช่น ซองละ 10 g · Batch 200 kg ÷ 10 g = 20,000 ซอง';
comment on column public.boms.loss_allowance_percent is 'เผื่อสูญเสีย (%) เพิ่มปริมาณเบิกวัตถุดิบ: สูตร 100 kg + 2% = เบิก 102 kg';

-- ---------------------------------------------------------------------
-- BOM ถูกใช้แล้วหรือยัง (security definer: ตรวจได้แม้ผู้เรียกมองไม่เห็นใบสั่งผลิตบางใบ)
-- ---------------------------------------------------------------------
create function public.is_bom_in_use(target_bom_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.production_orders where bom_id = target_bom_id)
      or exists (select 1 from public.material_reservations where bom_id = target_bom_id)
$$;
comment on function public.is_bom_in_use(uuid) is 'true = มีใบสั่งผลิตหรือการจองอ้างถึง BOM นี้แล้ว (แก้สูตรไม่ได้ ต้องสร้างเวอร์ชันใหม่)';

-- ---------------------------------------------------------------------
-- กติกาแก้ BOM ใหม่ (แทนที่ฟังก์ชันใน migration 3/4)
-- ---------------------------------------------------------------------
create or replace function public.protect_non_draft_bom()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.is_bom_in_use(old.id) and (
    new.sku_id is distinct from old.sku_id
    or new.version is distinct from old.version
    or new.batch_size is distinct from old.batch_size
    or new.batch_unit is distinct from old.batch_unit
    or new.output_base_units_per_batch is distinct from old.output_base_units_per_batch
    or new.unit_weight_grams is distinct from old.unit_weight_grams
    or new.loss_allowance_percent is distinct from old.loss_allowance_percent
  ) then
    raise exception 'BOM เวอร์ชัน % ถูกใช้ผลิต/จองแล้ว แก้สูตรไม่ได้ ให้บันทึกเป็นเวอร์ชันใหม่', old.version
      using errcode = 'check_violation';
  end if;
  -- ถอยสถานะกลับไม่ได้: archived → อื่น ห้าม, active → draft ห้าม
  if (old.status = 'archived' and new.status <> 'archived')
     or (old.status = 'active' and new.status = 'draft') then
    raise exception 'เปลี่ยนสถานะ BOM จาก % เป็น % ไม่ได้', old.status, new.status
      using errcode = 'check_violation';
  end if;
  if new.status = 'active' and old.status = 'draft' then
    new.activated_at := now();
    new.activated_by := auth.uid();
  end if;
  return new;
end;
$$;

create or replace function public.require_draft_bom_for_item()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_bom_id uuid;
  target_status text;
begin
  if tg_table_name = 'bom_items' then
    target_bom_id := coalesce(new.bom_id, old.bom_id);
  else
    select item.bom_id into target_bom_id
    from public.bom_items as item
    where item.id = coalesce(new.bom_item_id, old.bom_item_id);
  end if;

  select bom.status into target_status from public.boms as bom where bom.id = target_bom_id;
  -- เก็บแล้ว (archived) หรือถูกใช้แล้ว → ห้ามแก้รายการ
  if target_status = 'archived' or public.is_bom_in_use(target_bom_id) then
    raise exception 'BOM นี้ถูกใช้ผลิต/จองแล้ว หรือถูกเก็บแล้ว แก้รายการในสูตรไม่ได้ ให้บันทึกเป็นเวอร์ชันใหม่'
      using errcode = 'check_violation';
  end if;
  if tg_op = 'UPDATE' and tg_table_name = 'bom_items' then
    if new.bom_id is distinct from old.bom_id then
      raise exception 'ย้ายรายการไป BOM อื่นไม่ได้' using errcode = 'check_violation';
    end if;
  end if;
  return coalesce(new, old);
end;
$$;

-- ---------------------------------------------------------------------
-- ปริมาณต่อ Batch + ปริมาณเบิก (รวม Loss) — เพิ่มคอลัมน์ต่อท้าย (คอลัมน์เดิมไม่เปลี่ยน)
-- ---------------------------------------------------------------------
create or replace view public.v_bom_item_quantities
with (security_invoker = true)
as
select
  item.id as bom_item_id,
  item.bom_id,
  item.material_id,
  material.code as material_code,
  material.stock_unit,
  case
    when item.usage_basis = 'per_batch' then item.quantity
    else item.quantity * bom.output_base_units_per_batch
      / nullif(public.sku_base_units_per_level(bom.sku_id, item.packaging_level), 0)
  end as quantity_per_batch,
  -- ตัวอย่าง: 100 kg × (1 + 2/100) = 102 kg · บรรจุภัณฑ์ไม่บวก Loss
  case
    when item.usage_basis = 'per_batch' then item.quantity * (1 + bom.loss_allowance_percent / 100)
    else item.quantity * bom.output_base_units_per_batch
      / nullif(public.sku_base_units_per_level(bom.sku_id, item.packaging_level), 0)
  end as issue_quantity_per_batch
from public.bom_items as item
join public.boms as bom on bom.id = item.bom_id
join public.materials as material on material.id = item.material_id;
comment on view public.v_bom_item_quantities is 'ปริมาณสารต่อ 1 Batch ตามสูตร + ปริมาณเบิกรวม Loss (Code + จำนวน ไม่มีชื่อจริง/ราคา)';

-- แผนจอง/ใบสั่งผลิตกันสารตามยอดเบิกจริง (รวม Loss) แบบ v1.11
create or replace view public.v_reservation_material_requirements
with (security_invoker = true)
as
select
  reservation.id as reservation_id,
  reservation.reservation_round,
  reservation.status,
  reservation.needed_by,
  quantity.material_id,
  quantity.material_code,
  quantity.stock_unit,
  quantity.issue_quantity_per_batch * reservation.planned_batch_count as required_quantity
from public.material_reservations as reservation
join public.v_bom_item_quantities as quantity on quantity.bom_id = reservation.bom_id;

create or replace view public.v_material_planning_requirements
with (security_invoker = true)
as
with committed_quantities as (
  select
    requirement.material_id,
    requirement.required_quantity as reserved_quantity,
    0::numeric as production_order_quantity,
    requirement.needed_by
  from public.v_reservation_material_requirements as requirement
  where requirement.status = 'reserved'
  union all
  select
    quantity.material_id,
    0,
    quantity.issue_quantity_per_batch * production_order.planned_batch_count,
    production_order.due_date
  from public.production_orders as production_order
  join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
  where production_order.status in ('draft', 'waiting_materials', 'ready_to_produce')
)
select
  material.id as material_id,
  material.code as material_code,
  material.stock_unit,
  sum(committed.reserved_quantity) as reserved_quantity,
  sum(committed.production_order_quantity) as production_order_quantity,
  sum(committed.reserved_quantity + committed.production_order_quantity) as total_committed_quantity,
  min(committed.needed_by) as earliest_needed_by
from committed_quantities as committed
join public.materials as material on material.id = committed.material_id
group by material.id;

-- ---------------------------------------------------------------------
-- บันทึกทั้งสูตรในคำสั่งเดียว (ล้มทั้งหมดถ้าส่วนใดผิด)
--   formula_items: [{ "material_id": uuid, "usage_basis": "per_batch"|"per_packaging_level",
--                     "packaging_level": 1-3|null, "quantity": >0, "percentage": 0-100|null }]
--   ขนาด Batch เป็น kg เสมอ · ได้ต่อ Batch = floor(Batch kg × 1000 ÷ น้ำหนักต่อหน่วย g)
--   ตัวอย่าง: 200 kg ÷ 10 g = 20,000 ซอง
--   % รวมของวัตถุดิบต้อง = 100 (แบบระบบเดิม ยืนยัน 27 พ.ย. 2569)
-- ใช้สิทธิ์ผู้เรียก: ต้องเป็นผู้บริหาร/R&D (RLS ของ boms, bom_items, % สูตร)
-- ---------------------------------------------------------------------
create function public.save_bom_formula(
  target_sku_id uuid,
  editing_bom_id uuid,
  batch_size_kg numeric,
  unit_weight_grams numeric,
  loss_allowance_percent numeric,
  formula_items jsonb
)
returns public.boms
language plpgsql
set search_path = ''
as $$
declare
  saved_bom public.boms;
  editing_bom public.boms;
  output_per_batch integer;
  formula_item jsonb;
  new_item_id uuid;
  percent_total numeric;
begin
  if not public.has_position('executive', 'rd') then
    raise exception 'แก้สูตรได้เฉพาะผู้บริหารหรือ R&D' using errcode = 'insufficient_privilege';
  end if;
  if batch_size_kg is null or batch_size_kg <= 0 then
    raise exception 'กรอกขนาด Batch (kg)' using errcode = 'check_violation';
  end if;
  if unit_weight_grams is null or unit_weight_grams <= 0 then
    raise exception 'กรอกน้ำหนักต่อหน่วย (กรัม) เช่น ซองละ 10 g' using errcode = 'check_violation';
  end if;
  if jsonb_typeof(formula_items) <> 'array'
     or not exists (select 1 from jsonb_array_elements(formula_items) as row_item where row_item ->> 'usage_basis' = 'per_batch') then
    raise exception 'สูตรต้องมีวัตถุดิบอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  -- แบบระบบเดิม v1.11: วัตถุดิบทุกแถวต้องมี % และรวมกัน = 100.00% (คลาดได้ < 0.005)
  -- ตัวอย่าง: 75 + 25 = 100 ✓ · 75 + 23 = 98 ✗
  if exists (select 1 from jsonb_array_elements(formula_items) as row_item
             where row_item ->> 'usage_basis' = 'per_batch' and nullif(row_item ->> 'percentage', '') is null) then
    raise exception 'วัตถุดิบทุกแถวต้องมี %%' using errcode = 'check_violation';
  end if;
  select coalesce(sum((row_item ->> 'percentage')::numeric), 0) into percent_total
  from jsonb_array_elements(formula_items) as row_item
  where row_item ->> 'usage_basis' = 'per_batch';
  if abs(percent_total - 100) >= 0.005 then
    raise exception using
      message = '% รวมของวัตถุดิบต้องเท่ากับ 100.00% (ตอนนี้ ' || round(percent_total, 4) || '%)',
      errcode = 'check_violation';
  end if;
  output_per_batch := floor(batch_size_kg * 1000 / unit_weight_grams);
  if output_per_batch < 1 then
    raise exception 'ขนาด Batch เล็กกว่าน้ำหนัก 1 หน่วย' using errcode = 'check_violation';
  end if;

  if editing_bom_id is not null then
    select * into editing_bom from public.boms where id = editing_bom_id and sku_id = target_sku_id for update;
    if editing_bom.id is null then
      raise exception 'ไม่พบ BOM ที่จะแก้ หรือไม่ใช่ของ SKU นี้' using errcode = 'no_data_found';
    end if;
  end if;

  if editing_bom.id is not null and editing_bom.status <> 'archived' and not public.is_bom_in_use(editing_bom.id) then
    -- ยังไม่เคยใช้ → แก้ทับเวอร์ชันเดิม (ล้างรายการเดิมแล้วใส่ใหม่)
    delete from public.bom_item_formula_percentages
    where bom_item_id in (select id from public.bom_items where bom_id = editing_bom.id);
    delete from public.bom_items where bom_id = editing_bom.id;
    update public.boms
    set batch_size = batch_size_kg,
        batch_unit = 'kg',
        output_base_units_per_batch = output_per_batch,
        unit_weight_grams = save_bom_formula.unit_weight_grams,
        loss_allowance_percent = save_bom_formula.loss_allowance_percent
    where id = editing_bom.id
    returning * into saved_bom;
  else
    -- ไม่มี BOM / เคยใช้แล้ว → สร้างเวอร์ชันใหม่ (ร่าง แล้วเปิดใช้ด้านล่าง)
    insert into public.boms (sku_id, version, batch_size, batch_unit, output_base_units_per_batch,
                             unit_weight_grams, loss_allowance_percent)
    values (
      target_sku_id,
      coalesce((select max(version) from public.boms where sku_id = target_sku_id), 0) + 1,
      batch_size_kg, 'kg', output_per_batch,
      save_bom_formula.unit_weight_grams, save_bom_formula.loss_allowance_percent
    )
    returning * into saved_bom;
  end if;

  for formula_item in select * from jsonb_array_elements(formula_items) loop
    insert into public.bom_items (bom_id, material_id, usage_basis, packaging_level, quantity, sort_order)
    values (
      saved_bom.id,
      (formula_item ->> 'material_id')::uuid,
      formula_item ->> 'usage_basis',
      nullif(formula_item ->> 'packaging_level', '')::smallint,
      (formula_item ->> 'quantity')::numeric,
      coalesce((formula_item ->> 'sort_order')::smallint, 100)
    )
    returning id into new_item_id;
    if nullif(formula_item ->> 'percentage', '') is not null then
      insert into public.bom_item_formula_percentages (bom_item_id, percentage)
      values (new_item_id, (formula_item ->> 'percentage')::numeric);
    end if;
  end loop;

  -- เปิดใช้: เก็บเวอร์ชันอื่นที่ใช้อยู่ แล้วเปิดเวอร์ชันนี้
  if saved_bom.status <> 'active' then
    update public.boms set status = 'archived'
    where sku_id = target_sku_id and status = 'active' and id <> saved_bom.id;
    update public.boms set status = 'active' where id = saved_bom.id returning * into saved_bom;
  end if;
  return saved_bom;
end;
$$;
revoke all on function public.save_bom_formula(uuid, uuid, numeric, numeric, numeric, jsonb) from public, anon;
grant execute on function public.save_bom_formula(uuid, uuid, numeric, numeric, numeric, jsonb) to authenticated;
revoke all on function public.is_bom_in_use(uuid) from public, anon;
grant execute on function public.is_bom_in_use(uuid) to authenticated;

-- #####################################################################
-- ส่วนที่ 2/2: 202611271010_plan_reschedule_requests.sql
-- #####################################################################

-- =====================================================================
-- Migration 10: คำขอเลื่อนแผนจากฝ่ายอื่น (Blueprint 4.3 "วางแผนเป็นเจ้าของวันที่ ฝ่ายอื่นขอเลื่อน")
-- ทำอะไร:
--   plan_reschedule_requests      คำขอ: ใบสั่งผลิต · ขั้นที่เริ่มเลื่อน (ไม่บังคับ) · เลื่อนกี่วัน · เหตุผล · ผู้ขอ · ผลอนุมัติ
--   decide_reschedule_request()   วางแผน/ผู้บริหาร อนุมัติ (→ เลื่อนการ์ดที่ยังไม่เสร็จทั้งชุดอัตโนมัติ) หรือไม่อนุมัติ
--                                 บันทึกชื่อ เวลา อุปกรณ์ ของผู้ตัดสิน (CLAUDE.md ข้อ 5)
--   v_reschedule_requests         คำขอ + เลขใบสั่งผลิต/สินค้า/ขั้น/ห้อง/ชื่อผู้ขอ สำหรับหน้าจอ
-- ใครขอได้ (ตามที่เจ้าของโปรเจกต์สั่ง): คลัง จัดซื้อ ผลิต · ใครตัดสิน: วางแผน ผู้บริหาร
-- ตัวอย่าง: ผลิตขอเลื่อน "ผสม ห้อง L2" ของ MO-2569-0001 +1 วัน เพราะเครื่องผสมซ่อม
--          → วางแผนกดอนุมัติ → การ์ดผสม บรรจุ แพ็ค ส่ง ที่ยังไม่เสร็จ (ตั้งแต่ผสม) เลื่อน +1 วันทั้งหมด
-- กติกาสำคัญ: ไม่มีการลบ/แก้คำขอผ่านแอป · ผลตัดสินเปลี่ยนได้ครั้งเดียว · ลงไทม์ไลน์ใบสั่งผลิตทุกครั้ง
-- Rollback: supabase/rollbacks/202611271010_plan_reschedule_requests.rollback.sql
-- =====================================================================

create table public.plan_reschedule_requests (
  id uuid primary key default gen_random_uuid(),
  production_order_id uuid not null references public.production_orders (id),
  from_activity_id uuid references public.plan_activities (id),   -- ว่าง = เลื่อนทุกการ์ดที่ยังไม่เสร็จ
  shift_days integer not null check (shift_days between -60 and 60 and shift_days <> 0),
  reason text not null check (btrim(reason) <> ''),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  decided_by uuid,
  decided_at timestamptz,
  decision_note text,
  decision_device text,                 -- อุปกรณ์ที่กดตัดสิน (เช่น user agent ของมือถือ)
  shifted_activity_count integer,       -- จำนวนการ์ดที่ถูกเลื่อนตอนอนุมัติ
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.plan_reschedule_requests is 'คำขอเลื่อนแผนจากฝ่ายอื่น → วางแผน/ผู้บริหารอนุมัติแล้วเลื่อนทั้งชุด';

create index plan_reschedule_requests_status_idx on public.plan_reschedule_requests (status, created_at);
create index plan_reschedule_requests_order_idx on public.plan_reschedule_requests (production_order_id);

-- ตรวจตอนสร้างคำขอ: เริ่มที่ "รอตัดสิน" เสมอ · การ์ดต้องเป็นของใบสั่งผลิตนี้ · ใบที่ปิด/ยกเลิกแล้วขอไม่ได้
create function public.validate_reschedule_request()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_status text;
begin
  select status into order_status from public.production_orders where id = new.production_order_id;
  if order_status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตนี้ปิดงานหรือยกเลิกแล้ว ขอเลื่อนไม่ได้' using errcode = 'check_violation';
  end if;
  if new.from_activity_id is not null and not exists (
    select 1 from public.plan_activities
    where id = new.from_activity_id and production_order_id = new.production_order_id
  ) then
    raise exception 'ขั้นที่เลือกไม่ใช่ของใบสั่งผลิตนี้' using errcode = 'check_violation';
  end if;
  new.status := 'pending';
  new.decided_by := null;
  new.decided_at := null;
  new.decision_note := null;
  new.decision_device := null;
  new.shifted_activity_count := null;
  return new;
end;
$$;

create trigger plan_reschedule_requests_validate
  before insert on public.plan_reschedule_requests
  for each row execute function public.validate_reschedule_request();

create trigger plan_reschedule_requests_set_audit_columns
  before insert or update on public.plan_reschedule_requests
  for each row execute function public.set_audit_columns();
create trigger plan_reschedule_requests_write_audit_log
  after insert or update or delete on public.plan_reschedule_requests
  for each row execute function public.write_audit_log();

-- ---------------------------------------------------------------------
-- ตัดสินคำขอ (ทางเดียวที่เปลี่ยนสถานะคำขอได้)
-- อนุมัติ: เลื่อนการ์ดสถานะ planned ของใบสั่งผลิตนั้น ที่เริ่มตั้งแต่การ์ดที่ขอ (หรือทั้งหมด) ไป shift_days วัน
-- ---------------------------------------------------------------------
create function public.decide_reschedule_request(
  target_request_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.plan_reschedule_requests
language plpgsql
security definer
set search_path = ''
as $$
declare
  request public.plan_reschedule_requests;
  shift_from timestamptz;
  shifted_count integer := 0;
  order_number text;
  approver_name text;
begin
  if not public.has_position('executive', 'planner') then
    raise exception 'อนุมัติคำขอเลื่อนได้เฉพาะวางแผนหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into request from public.plan_reschedule_requests where id = target_request_id for update;
  if request.id is null then
    raise exception 'ไม่พบคำขอ' using errcode = 'no_data_found';
  end if;
  if request.status <> 'pending' then
    raise exception 'คำขอนี้ตัดสินไปแล้ว' using errcode = 'check_violation';
  end if;

  if approve then
    select planned_start into shift_from from public.plan_activities where id = request.from_activity_id;
    update public.plan_activities
    set planned_start = planned_start + make_interval(days => request.shift_days),
        planned_end = planned_end + make_interval(days => request.shift_days)
    where production_order_id = request.production_order_id
      and status = 'planned'
      and (shift_from is null or planned_start >= shift_from);
    get diagnostics shifted_count = row_count;
  end if;

  update public.plan_reschedule_requests
  set status = case when approve then 'approved' else 'rejected' end,
      decided_by = auth.uid(),
      decided_at = now(),
      decision_note = nullif(btrim(note), ''),
      decision_device = left(nullif(btrim(device), ''), 300),
      shifted_activity_count = case when approve then shifted_count end
  where id = target_request_id
  returning * into request;

  -- ลงไทม์ไลน์ใบสั่งผลิต
  select coalesce(nullif(nickname, ''), full_name) into approver_name from public.profiles where id = auth.uid();
  insert into public.production_order_events (production_order_id, event_type, note, created_by)
  values (
    request.production_order_id,
    'note',
    case when approve
      then format('อนุมัติขอเลื่อนแผน %s วัน (เลื่อน %s การ์ด) — %s', request.shift_days, shifted_count, request.reason)
      else format('ไม่อนุมัติขอเลื่อนแผน %s วัน — %s%s', request.shift_days, request.reason,
                  coalesce(' · ' || nullif(btrim(note), ''), ''))
    end,
    auth.uid()
  );
  return request;
end;
$$;
revoke all on function public.decide_reschedule_request(uuid, boolean, text, text) from public, anon;
grant execute on function public.decide_reschedule_request(uuid, boolean, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- View สำหรับหน้าจอ (การ์ด "ขอเลื่อนผลิต" ใน mockup 01)
-- ---------------------------------------------------------------------
create view public.v_reschedule_requests
with (security_invoker = true)
as
select
  request.*,
  production_order.document_number as production_order_number,
  sku.name as sku_name,
  activity.activity_type as from_activity_type,
  activity.planned_start as from_activity_start,
  room.code as room_code,
  requester.full_name as requester_name,
  requester.nickname as requester_nickname,
  requester.position_code as requester_position_code
from public.plan_reschedule_requests as request
join public.production_orders as production_order on production_order.id = request.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.plan_activities as activity on activity.id = request.from_activity_id
left join public.production_rooms as room on room.id = activity.production_room_id
left join public.profiles as requester on requester.id = request.created_by;
comment on view public.v_reschedule_requests is 'คำขอเลื่อนแผน + รายละเอียดสำหรับการ์ด';

revoke all on public.v_reschedule_requests from anon, public;
grant select on public.v_reschedule_requests to authenticated;

-- ---------------------------------------------------------------------
-- RLS: ทุกคนอ่านได้ · คลัง/จัดซื้อ/ผลิต ขอได้ · ไม่มีแก้/ลบผ่านแอป (ตัดสินผ่านฟังก์ชันเท่านั้น)
-- ---------------------------------------------------------------------
alter table public.plan_reschedule_requests enable row level security;
revoke all on public.plan_reschedule_requests from anon;

create policy plan_reschedule_requests_select on public.plan_reschedule_requests
  for select to authenticated using (public.is_active_staff());
create policy plan_reschedule_requests_insert on public.plan_reschedule_requests
  for insert to authenticated with check (public.has_position('warehouse', 'purchasing', 'production'));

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
  ('202611271000', 'bom_formula_editor'),
  ('202611271010', 'plan_reschedule_requests')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202611271000', '202611271010')) <> 2 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
