-- ถอย migration 13: รากฐานคลัง (Lot · movements · รูปแนบ · ตั้งค่าคลัง)
-- คำเตือน: Lot และประวัติเคลื่อนไหวสต็อกทั้งหมดจะหาย · ไฟล์รูปใน Storage ไม่ถูกลบ (bucket ถูกลบเฉพาะเมื่อว่าง)
begin;
-- สารที่ขาด: กลับเป็นแบบชุด 4 (ไม่หักสต็อก)
drop view if exists public.v_material_shortages;
create view public.v_material_shortages
with (security_invoker = true)
as
with on_order as (
  select item.material_id, sum(item.quantity) as quantity
  from public.purchase_order_items as item
  join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
  where purchase_order.status in ('draft', 'pending_approval', 'approved')
  group by item.material_id
),
requested as (
  select item.material_id, sum(item.quantity) as quantity
  from public.purchase_request_items as item
  join public.purchase_requests as request on request.id = item.purchase_request_id
  where request.status = 'open'
  group by item.material_id
)
select
  requirement.material_id,
  requirement.material_code,
  requirement.stock_unit,
  requirement.total_committed_quantity,
  coalesce(on_order.quantity, 0) as on_order_quantity,
  coalesce(requested.quantity, 0) as requested_quantity,
  greatest(requirement.total_committed_quantity - coalesce(on_order.quantity, 0) - coalesce(requested.quantity, 0), 0)
    as shortage_quantity,
  requirement.earliest_needed_by
from public.v_material_planning_requirements as requirement
left join on_order on on_order.material_id = requirement.material_id
left join requested on requested.material_id = requirement.material_id;
comment on view public.v_material_shortages is 'สารที่ขาด = กันไว้ − สั่งซื้อแล้ว − ขอซื้อแล้ว (ยังไม่หักสต็อก — เฟส 2)';
revoke all on public.v_material_shortages from anon, public;
grant select on public.v_material_shortages to authenticated;

drop view if exists public.v_stock_movements;
drop view if exists public.v_material_stock;
drop view if exists public.v_stock_lots;
drop view if exists public.v_lot_location_balances;
drop function if exists public.default_location(text);
drop function if exists public.record_stock_movement(uuid, text, uuid, uuid, numeric, text, text, text, uuid, uuid);
drop function if exists public.lot_location_balance(uuid, uuid);
drop table if exists public.stock_movements;
drop function if exists public.protect_stock_movements();
drop table if exists public.lots;
drop function if exists public.next_lot_sequence(text, integer);
drop table if exists public.lot_number_counters;
drop function if exists public.attach_files(text, uuid, text[], boolean, text);
drop table if exists public.attachments;
drop table if exists public.inventory_settings;

do $$
begin
  if to_regclass('storage.objects') is not null then
    drop policy if exists erp_attachments_insert on storage.objects;
    drop policy if exists erp_attachments_select on storage.objects;
    delete from storage.buckets
    where id = 'erp-attachments' and not exists (select 1 from storage.objects where bucket_id = 'erp-attachments');
  end if;
end;
$$;

alter table public.materials drop column if exists reorder_point;
delete from public.storage_locations where location_type = 'scrap' or code = 'QC-HOLD';
alter table public.storage_locations drop column if exists production_order_id;
alter table public.storage_locations drop constraint storage_locations_location_type_check;
alter table public.storage_locations add constraint storage_locations_location_type_check
  check (location_type in ('main', 'wip', 'awaiting_packing', 'fg', 'quarantine'));
delete from supabase_migrations.schema_migrations where version = '202611291000';
commit;
