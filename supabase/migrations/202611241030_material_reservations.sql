-- =====================================================================
-- Migration 8: แผนจองสาร — วางแผนใช้สารหลายรอบ (Blueprint 4.4)
-- ทำอะไร:
--   v_bom_item_quantities          ปริมาณสารต่อ 1 Batch ของทุกรายการ BOM (ไม่มีราคา — ทุกตำแหน่งเห็น)
--   material_reservations          การจอง: SKU × BOM × จำนวน Batch ในรอบที่ 1, 2, 3 ...
--   v_reservation_material_requirements  สารที่การจองแต่ละใบต้องใช้
--   v_material_planning_requirements     ยอดสารที่ "ถูกกันไว้แล้ว" ต่อสาร = จองอยู่ + ใบสั่งผลิตที่ยังไม่เริ่มผลิต
--   convert_reservation_to_production_order()  แปลงการจองเป็นใบสั่งผลิต
-- สูตร (Blueprint 4.4): ยอดพร้อมวางแผน = สต็อกใช้ได้ − ยอดที่ถูกกันไว้แล้ว
--   ส่วน "สต็อกใช้ได้" มาจาก stock_movements ในเฟส 2 → ตอนนี้ view ให้เฉพาะยอดที่ถูกกันไว้
--   ตัวอย่าง: สาร M-0001 สต็อก 100 kg (เฟส 2) · รอบ 1 จอง 2 Batch × 25 = 50 kg · ใบสั่งผลิตร่าง 1 Batch = 25 kg
--            → กันไว้ 75 kg → พร้อมวางแผนรอบ 2 = 25 kg
-- กติกาสำคัญ:
--   - สถานะ: reserved จองอยู่ → converted แปลงเป็นใบสั่งผลิตแล้ว / cancelled ยกเลิกการจอง (จบ ไม่ย้อน)
--   - ใบสั่งผลิตนับเป็นยอดกันไว้จนเริ่มผลิต (in_production) เพราะหลังจากนั้นสารถูกเบิกออกจากคลังจริงแล้ว (เฟส 2)
--   - เพิ่ม/แก้/ยกเลิกการจอง: วางแผน ผู้บริหาร
-- Rollback: supabase/rollbacks/202611241030_material_reservations.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ปริมาณต่อ Batch (สูตรเดียวกับ v_bom_item_costs แต่ไม่มีราคา จึงให้ทุกตำแหน่งเห็น)
-- per_batch → quantity · per_packaging_level → quantity × (ซองต่อ Batch ÷ ซองต่อหน่วยของชั้นนั้น)
-- ตัวอย่าง: กล่อง 1 ใบ/กล่อง · Batch 9,000 ซอง · กล่อง = 30 ซอง → 300 ใบ/Batch
-- ---------------------------------------------------------------------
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
comment on view public.v_bom_item_quantities is 'ปริมาณสารต่อ 1 Batch (Code + จำนวน ไม่มีชื่อจริง/ราคา)';

-- ---------------------------------------------------------------------
-- การจอง
-- ---------------------------------------------------------------------
create table public.material_reservations (
  id uuid primary key default gen_random_uuid(),
  reservation_round smallint not null check (reservation_round >= 1),   -- รอบที่ 1, 2, 3 ...
  sku_id uuid not null references public.skus (id),
  bom_id uuid not null references public.boms (id),
  planned_batch_count integer not null check (planned_batch_count > 0),
  needed_by date,                                   -- ต้องใช้สารภายในวันที่
  status text not null default 'reserved' check (status in ('reserved', 'converted', 'cancelled')),
  converted_production_order_id uuid references public.production_orders (id),
  cancel_reason text,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'converted' or converted_production_order_id is not null),
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.material_reservations is 'แผนจองสาร (Blueprint 4.4) — จองสารล่วงหน้าเป็นรอบ แล้วแปลงเป็นใบสั่งผลิต/ยกเลิก';

create index material_reservations_status_idx on public.material_reservations (status, reservation_round);

-- ตรวจ: BOM ต้องเป็นของ SKU และใช้งานอยู่ตอนจอง · จองที่จบแล้ว (แปลง/ยกเลิก) แก้ไม่ได้
create function public.validate_material_reservation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  bom_row record;
begin
  if tg_op = 'UPDATE' and old.status <> 'reserved' then
    raise exception 'การจองนี้ % แล้ว แก้ไม่ได้', case old.status when 'converted' then 'แปลงเป็นใบสั่งผลิต' else 'ยกเลิก' end
      using errcode = 'check_violation';
  end if;

  select bom.sku_id, bom.status into bom_row from public.boms as bom where bom.id = new.bom_id;
  if bom_row.sku_id is distinct from new.sku_id then
    raise exception 'BOM ที่เลือกไม่ใช่ของ SKU นี้' using errcode = 'check_violation';
  end if;
  if tg_op = 'INSERT' then
    if bom_row.status <> 'active' then
      raise exception 'ต้องจองด้วย BOM เวอร์ชันที่ใช้งานอยู่ (active)' using errcode = 'check_violation';
    end if;
    new.status := 'reserved';
    new.converted_production_order_id := null;
  end if;
  return new;
end;
$$;

create trigger material_reservations_validate
  before insert or update on public.material_reservations
  for each row execute function public.validate_material_reservation();

-- ---------------------------------------------------------------------
-- สารที่การจองแต่ละใบต้องใช้ = ปริมาณต่อ Batch × จำนวน Batch
-- ตัวอย่าง: จอง 2 Batch · M-0001 25 kg/Batch → 50 kg
-- ---------------------------------------------------------------------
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
comment on view public.v_reservation_material_requirements is 'สารที่การจองแต่ละใบต้องใช้ (Code + จำนวน)';

-- ยอดที่ถูกกันไว้แล้วต่อสาร (ใช้คำนวณยอดพร้อมวางแผนรอบถัดไป)
--   reserved_quantity          จากการจองที่ยัง reserved
--   production_order_quantity  จากใบสั่งผลิตที่ยังไม่เริ่มผลิต (ร่าง/รอวัตถุดิบ/พร้อมผลิต)
--   earliest_needed_by         วันที่ต้องใช้เร็วที่สุด (ช่วยดูวันคาดหมด)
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
comment on view public.v_material_planning_requirements is 'ยอดสารที่ถูกกันไว้ต่อสาร (จอง + ใบสั่งผลิตที่ยังไม่ผลิต) — ลบจากสต็อกเฟส 2 = ยอดพร้อมวางแผน';

revoke all on public.v_bom_item_quantities, public.v_reservation_material_requirements,
  public.v_material_planning_requirements from anon, public;
grant select on public.v_bom_item_quantities, public.v_reservation_material_requirements,
  public.v_material_planning_requirements to authenticated;

-- ---------------------------------------------------------------------
-- แปลงการจองเป็นใบสั่งผลิต (SKU/BOM/จำนวน Batch เดียวกัน) ในคำสั่งเดียว
-- ใช้สิทธิ์ผู้เรียก: ต้องสร้างใบสั่งผลิตได้ (RLS) และแก้การจองได้
-- ---------------------------------------------------------------------
create function public.convert_reservation_to_production_order(
  target_reservation_id uuid,
  due_date date default null,
  customer_po_item_id uuid default null
)
returns public.production_orders
language plpgsql
set search_path = ''
as $$
declare
  reservation public.material_reservations;
  new_order public.production_orders;
begin
  select * into reservation from public.material_reservations
  where id = target_reservation_id and status = 'reserved'
  for update;
  if reservation.id is null then
    raise exception 'ไม่พบการจองที่ยังจองอยู่ หรือไม่มีสิทธิ์' using errcode = 'no_data_found';
  end if;

  insert into public.production_orders (customer_po_item_id, sku_id, bom_id, planned_batch_count, due_date, notes)
  values (customer_po_item_id, reservation.sku_id, reservation.bom_id, reservation.planned_batch_count,
          coalesce(due_date, reservation.needed_by),
          'แปลงจากแผนจองรอบ ' || reservation.reservation_round)
  returning * into new_order;

  update public.material_reservations
  set status = 'converted', converted_production_order_id = new_order.id
  where id = target_reservation_id;
  if not found then
    raise exception 'ไม่มีสิทธิ์แก้การจอง' using errcode = 'insufficient_privilege';
  end if;
  return new_order;
end;
$$;
revoke all on function public.convert_reservation_to_production_order(uuid, date, uuid) from public, anon;
grant execute on function public.convert_reservation_to_production_order(uuid, date, uuid) to authenticated;

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
create trigger material_reservations_set_audit_columns
  before insert or update on public.material_reservations
  for each row execute function public.set_audit_columns();
create trigger material_reservations_write_audit_log
  after insert or update or delete on public.material_reservations
  for each row execute function public.write_audit_log();

alter table public.material_reservations enable row level security;
revoke all on public.material_reservations from anon;

create policy material_reservations_select on public.material_reservations
  for select to authenticated using (public.is_active_staff());
create policy material_reservations_insert on public.material_reservations
  for insert to authenticated with check (public.has_position('executive', 'planner'));
create policy material_reservations_update on public.material_reservations
  for update to authenticated
  using (public.has_position('executive', 'planner'))
  with check (public.has_position('executive', 'planner'));
