-- ถอย migration 14: รับของเข้า + QC รับเข้า
-- คำเตือน: ใบรับของ ฟอร์ม QC และผลตรวจ QC จะหาย · ประวัติ PO "รับของแล้ว" จะถูกลบ
begin;
drop view if exists public.v_qc_queue;
drop view if exists public.v_purchase_order_receipt_progress;
drop function if exists public.return_lot_to_supplier(uuid, text, text);
drop function if exists public.record_qc_inspection(uuid[], boolean, uuid, jsonb, jsonb, text, text[], text);
drop function if exists public.save_qc_form_template(text, text, jsonb);
drop function if exists public.close_goods_receipt(uuid, text);
drop function if exists public.receive_purchase_lot(uuid, uuid, numeric, integer, text, date, text, text[], text);
drop function if exists public.attach_receipt_documents(uuid, text[], text);
drop function if exists public.start_goods_receipt(uuid);
drop table if exists public.qc_inspection_values;
drop table if exists public.qc_inspections;
drop table if exists public.qc_form_fields;
drop table if exists public.qc_form_templates;
alter table public.lots drop constraint if exists lots_goods_receipt_fk;
drop table if exists public.goods_receipts;
delete from public.purchase_order_events where event_type = 'delivery_received';
alter table public.purchase_order_events drop constraint purchase_order_events_event_type_check;
alter table public.purchase_order_events add constraint purchase_order_events_event_type_check
  check (event_type in (
    'created', 'submitted', 'approved', 'returned', 'cancelled', 'delivery_scheduled', 'delivery_rescheduled'
  ));
delete from public.document_number_counters where document_type_code = 'goods_receipt';
delete from public.document_types where code = 'goods_receipt';
delete from supabase_migrations.schema_migrations where version = '202611291010';
commit;
