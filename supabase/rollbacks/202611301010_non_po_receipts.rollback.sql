-- ถอย migration 17: รับเข้าโดยไม่มี PO
-- คำเตือน: ใบรับเข้าไม่มี PO + ต้นทุน Lot จะหาย · Lot และ movement ที่สร้างไปแล้วถูกลบด้วย (กลับเป็นก่อนรับ)
begin;
create or replace view public.v_qc_queue
with (security_invoker = true)
as
select
  lot.id as lot_id,
  lot.lot_number,
  lot.lot_kind,
  lot.material_id,
  material.code as material_code,
  secret.name as material_name,
  material.category_code,
  material.stock_unit,
  lot.sku_id,
  sku.code as sku_code,
  sku.name as sku_name,
  coalesce(sum(balance.quantity), 0) as quantity,
  supplier.name as supplier_name,
  receipt.document_number as goods_receipt_number,
  lot.production_order_id,
  lot.batch_reference,
  lot.expiry_date,
  lot.received_at,
  (select count(*) from public.attachments as attachment
    where attachment.entity_type = 'lot' and attachment.entity_id = lot.id) as photo_count
from public.lots as lot
left join public.v_lot_location_balances as balance on balance.lot_id = lot.id
left join public.materials as material on material.id = lot.material_id
left join public.material_secrets as secret on secret.material_id = lot.material_id
left join public.skus as sku on sku.id = lot.sku_id
left join public.goods_receipts as receipt on receipt.id = lot.goods_receipt_id
left join public.purchase_order_items as order_item on order_item.id = lot.purchase_order_item_id
left join public.purchase_orders as purchase_order on purchase_order.id = order_item.purchase_order_id
left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
where lot.status = 'hold'
group by lot.id, material.id, secret.name, sku.id, supplier.name, receipt.document_number;
comment on view public.v_qc_queue is 'Lot ที่รอ QC (รับเข้า + FG) พร้อมจำนวนรูปตอนรับ';

drop view if exists public.v_non_po_receipt_lines;
drop view if exists public.v_non_po_receipts;
drop trigger if exists qc_inspections_require_non_po_approval on public.qc_inspections;
drop function if exists public.require_non_po_approval_before_qc();
drop function if exists public.decide_non_po_receipt(uuid, boolean, text, text);
drop function if exists public.create_non_po_receipt(text, jsonb, text, uuid, text, text);

-- ลบ Lot ที่เกิดจากใบรับเข้าไม่มี PO (movement แก้/ลบไม่ได้ตามปกติ → ปิด trigger ชั่วคราวเฉพาะในการถอยนี้)
create temporary table rollback_non_po_lots on commit drop as
  select lot_id from public.non_po_receipt_lines;
alter table public.stock_movements disable trigger stock_movements_protect;
delete from public.stock_movements where lot_id in (select lot_id from rollback_non_po_lots)
  or movement_type in ('receive_non_po', 'non_po_rejected');
alter table public.stock_movements enable trigger stock_movements_protect;
delete from public.stock_adjustments where lot_id in (select lot_id from rollback_non_po_lots);
drop table if exists public.lot_unit_costs;
drop table if exists public.non_po_receipt_lines;
drop table if exists public.non_po_receipts;
delete from public.attachments where entity_type = 'lot' and entity_id in (select lot_id from rollback_non_po_lots);
delete from public.qc_inspection_values where inspection_id in
  (select id from public.qc_inspections where lot_id in (select lot_id from rollback_non_po_lots));
delete from public.qc_inspections where lot_id in (select lot_id from rollback_non_po_lots);
delete from public.lots where id in (select lot_id from rollback_non_po_lots);

alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check check (movement_type in (
  'receive', 'qc_release', 'return_to_supplier', 'transfer', 'issue', 'return', 'production_loss',
  'adjust_in', 'adjust_out', 'scrap', 'fg_receive', 'fg_dispatch'
));
delete from public.document_number_counters where document_type_code = 'non_po_receipt';
delete from public.document_types where code = 'non_po_receipt';
delete from supabase_migrations.schema_migrations where version = '202611301010';
commit;
