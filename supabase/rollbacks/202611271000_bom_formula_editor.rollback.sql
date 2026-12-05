-- ถอย migration 9: หน้าแก้สูตร BOM แบบ v1.11
-- ผลหลังถอย: กติกาแก้ BOM กลับเป็น "ไม่ใช่ร่าง = ห้ามแก้" · ลบคอลัมน์น้ำหนักต่อหน่วย/Loss (ค่าที่กรอกไว้หาย)
--            BOM เวอร์ชันที่สร้างจากหน้าแก้สูตรยังอยู่ครบ · ต้องถอย 202611271010 ก่อน
begin;

drop function if exists public.save_bom_formula(uuid, uuid, numeric, numeric, numeric, jsonb);

-- views กลับเป็นแบบเดิม (ไม่มี Loss) — ต้องลบแล้วสร้างใหม่เพราะคอลัมน์ลดลง
drop view if exists public.v_material_planning_requirements;
drop view if exists public.v_reservation_material_requirements;
drop view if exists public.v_bom_item_quantities;

create view public.v_bom_item_quantities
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
  end as quantity_per_batch
from public.bom_items as item
join public.boms as bom on bom.id = item.bom_id
join public.materials as material on material.id = item.material_id;

create view public.v_reservation_material_requirements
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
  quantity.quantity_per_batch * reservation.planned_batch_count as required_quantity
from public.material_reservations as reservation
join public.v_bom_item_quantities as quantity on quantity.bom_id = reservation.bom_id;

create view public.v_material_planning_requirements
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
    quantity.quantity_per_batch * production_order.planned_batch_count,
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

revoke all on public.v_bom_item_quantities, public.v_reservation_material_requirements,
  public.v_material_planning_requirements from anon, public;
grant select on public.v_bom_item_quantities, public.v_reservation_material_requirements,
  public.v_material_planning_requirements to authenticated;

-- ฟังก์ชันกติกาแก้ BOM แบบเดิม
create or replace function public.protect_non_draft_bom()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.status <> 'draft' and (
    new.sku_id is distinct from old.sku_id
    or new.version is distinct from old.version
    or new.batch_size is distinct from old.batch_size
    or new.batch_unit is distinct from old.batch_unit
    or new.output_base_units_per_batch is distinct from old.output_base_units_per_batch
  ) then
    raise exception 'BOM เวอร์ชัน % ไม่ใช่ร่างแล้ว แก้สูตรไม่ได้ ให้สร้างเวอร์ชันใหม่', old.version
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
  if target_status is distinct from 'draft' then
    raise exception 'BOM นี้ไม่ใช่ร่างแล้ว แก้รายการในสูตรไม่ได้ ให้สร้างเวอร์ชันใหม่'
      using errcode = 'check_violation';
  end if;
  -- ย้ายรายการไป BOM อื่นไม่ได้ (if ซ้อนกัน เพราะตาราง % สูตรไม่มีคอลัมน์ bom_id)
  if tg_op = 'UPDATE' and tg_table_name = 'bom_items' then
    if new.bom_id is distinct from old.bom_id then
      raise exception 'ย้ายรายการไป BOM อื่นไม่ได้' using errcode = 'check_violation';
    end if;
  end if;
  return coalesce(new, old);
end;
$$;

drop function if exists public.is_bom_in_use(uuid);

alter table public.boms drop column if exists loss_allowance_percent, drop column if exists unit_weight_grams;

delete from supabase_migrations.schema_migrations where version = '202611271000';
commit;
