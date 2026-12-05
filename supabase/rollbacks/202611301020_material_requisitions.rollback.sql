-- ถอย migration 18: ใบเบิกวัตถุดิบ
-- คำเตือน: ใบเบิกทั้งหมดจะหาย · movement "จ่ายตามใบเบิก" ที่ส่งมอบไปแล้วยังอยู่ (ยอด WIP ไม่เปลี่ยน)
--          ห้อง WIP ที่ระบบสร้างให้ยังอยู่ (ข้อมูลหลัก)
begin;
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
;
comment on view public.v_material_planning_requirements is 'ยอดสารที่ถูกกันไว้ต่อสาร (จอง + ใบสั่งผลิตที่ยังไม่ผลิต) — ลบจากสต็อกเฟส 2 = ยอดพร้อมวางแผน';
drop view if exists public.v_production_order_issue_status;
drop view if exists public.v_requisition_picks;
drop view if exists public.v_requisition_lines;
drop view if exists public.v_material_requisitions;
drop function if exists public.cancel_requisition(uuid, text);
drop function if exists public.resolve_requisition_dispute(uuid, text, text);
drop function if exists public.receive_requisition(uuid, boolean, text, text);
drop function if exists public.deliver_requisition(uuid, text);
drop function if exists public.remove_requisition_pick(uuid);
drop function if exists public.pick_requisition_line(uuid, uuid, uuid, numeric, text, text[], text);
drop function if exists public.create_supplementary_requisition(uuid, jsonb, text);
drop function if exists public.create_due_requisitions();
drop function if exists public.create_requisition_from_order(uuid);
drop function if exists public.create_requisition_internal(uuid, text, jsonb, text, boolean);
drop function if exists public.ensure_wip_location(uuid);
drop function if exists public.fifo_suggested_lot(uuid);
drop function if exists public.lot_free_for_picking(uuid, uuid);
delete from public.attachments where entity_type = 'requisition_pick';
drop table if exists public.material_requisition_picks;
drop table if exists public.material_requisition_lines;
drop table if exists public.material_requisitions;
delete from public.document_number_counters where document_type_code = 'material_requisition';
delete from public.document_types where code = 'material_requisition';
delete from supabase_migrations.schema_migrations where version = '202611301020';
commit;
