-- ถอย migration 23: ปิด Batch + รายงาน Batch + ต้นทุนจริง
-- คำเตือน: บันทึกปิด Batch ของเสีย และการรับทราบรายงานจะหาย · Batch ที่ปิดแล้วกลับเป็น "รอปิด"
--          Lot WIP-FG และ movement ของมันถูกลบ · movement ของเสียที่ตัดจาก WIP ตอนปิด Batch ถูกลบ → ยอด WIP กลับเป็นก่อนปิด
--          สถานะใบสั่งผลิตที่เปลี่ยนเป็น "รอแพ็ค" อัตโนมัติไม่ย้อนกลับ
begin;
drop view if exists public.v_production_order_output;
drop view if exists public.v_batch_actual_costs;
drop view if exists public.v_lot_unit_costs;
drop view if exists public.v_batch_material_usage;
drop view if exists public.v_batch_waste_items;
drop view if exists public.v_batch_closures;

-- PO ลูกค้า: กลับเป็นแบบเดิม (ไม่มี produced_base_units)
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
    filter (where production_order.status <> 'cancelled'), 0) as remaining_base_units
from public.customer_po_items as item
left join public.production_orders as production_order on production_order.customer_po_item_id = item.id
left join public.boms as bom on bom.id = production_order.bom_id
group by item.id;
comment on view public.v_customer_po_item_progress is 'ยอดสั่ง vs ยอดที่มีใบสั่งผลิตแล้ว ต่อรายการ PO ลูกค้า';
revoke all on public.v_customer_po_item_progress from anon, public;
grant select on public.v_customer_po_item_progress to authenticated;

drop function if exists public.acknowledge_batch_report(uuid, text, text);
drop function if exists public.close_production_batch(uuid, integer, boolean, jsonb, text, text, text);
drop function if exists public.complete_production_order(uuid, text, text);
drop trigger if exists stock_movements_try_complete_order on public.stock_movements;
drop function if exists public.stock_movements_try_complete_order();
drop function if exists public.try_complete_production_order(uuid);
drop function if exists public.mark_production_order_completed(uuid, text);

-- เปลี่ยนสถานะใบสั่งผลิตด้วยมือ: กลับเป็นแบบเดิม (ไม่ตรวจ Batch/WIP)
create or replace function public.change_production_order_status(
  target_order_id uuid,
  new_status text,
  reason text default null
)
returns public.production_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_order public.production_orders;
  previous_status text;
begin
  if new_status = 'cancelled' then
    if not public.has_position('executive', 'factory_manager') then
      raise exception 'ยกเลิกใบสั่งผลิตได้เฉพาะผู้บริหารหรือผู้จัดการโรงงาน'
        using errcode = 'insufficient_privilege';
    end if;
    if nullif(btrim(reason), '') is null then
      raise exception 'กรุณาใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
    end if;
  elsif not public.has_position('executive', 'factory_manager', 'planner') then
    raise exception 'ตำแหน่งของคุณเปลี่ยนสถานะใบสั่งผลิตไม่ได้' using errcode = 'insufficient_privilege';
  end if;

  select * into current_order from public.production_orders where id = target_order_id for update;
  if current_order.id is null then
    raise exception 'ไม่พบใบสั่งผลิต' using errcode = 'no_data_found';
  end if;
  if not new_status = any (public.allowed_next_production_statuses(current_order.status)) then
    raise exception 'เปลี่ยนสถานะจาก % เป็น % ไม่ได้', current_order.status, new_status
      using errcode = 'check_violation';
  end if;
  previous_status := current_order.status;

  update public.production_orders
  set status = new_status,
      cancel_reason = case when new_status = 'cancelled' then btrim(reason) else cancel_reason end
  where id = target_order_id
  returning * into current_order;

  insert into public.production_order_events
    (production_order_id, event_type, from_status, to_status, note, created_by)
  values (
    target_order_id,
    case when new_status = 'cancelled' then 'cancelled' else 'status_changed' end,
    previous_status,
    new_status,
    nullif(btrim(reason), ''),
    auth.uid()
  );
  return current_order;
end;
$$;

drop function if exists public.all_batches_closed(uuid);
drop function if exists public.production_order_wip_balance(uuid);

-- ข้อมูล: ของเสีย → movement ของเสีย → Lot WIP-FG → บันทึกปิด Batch
delete from public.attachments where entity_type = 'batch_waste';
create temporary table rollback_waste_movements on commit drop as
  select stock_movement_id as id from public.batch_waste_items where stock_movement_id is not null;
drop table if exists public.batch_waste_items;
update public.production_batches set status = 'awaiting_close'
where id in (select batch_id from public.batch_closures) and status = 'closed';
drop table if exists public.batch_closures;
alter table public.stock_movements disable trigger stock_movements_protect;
delete from public.stock_movements where id in (select id from rollback_waste_movements);
delete from public.stock_movements where lot_id in (select id from public.lots where lot_kind = 'wip_fg');
alter table public.stock_movements enable trigger stock_movements_protect;
delete from public.lots where lot_kind = 'wip_fg';

drop index if exists public.lots_wip_fg_batch_idx;
alter table public.lots drop column if exists production_batch_id;
alter table public.lots drop constraint lots_check;
alter table public.lots add constraint lots_check
  check ((lot_kind = 'material' and material_id is not null and sku_id is null)
      or (lot_kind = 'fg' and sku_id is not null and material_id is null));
alter table public.lots drop constraint lots_lot_kind_check;
alter table public.lots add constraint lots_lot_kind_check check (lot_kind in ('material', 'fg'));

alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check check (movement_type in (
  'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
  'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch', 'receive_non_po', 'non_po_rejected', 'consume'
));
alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue'
));
alter table public.inventory_settings drop column if exists yield_alert_percent;
delete from supabase_migrations.schema_migrations where version = '202612041000';
commit;
