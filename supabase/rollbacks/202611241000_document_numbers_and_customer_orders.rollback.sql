-- ถอย migration 5: เลขเอกสาร + PO ลูกค้า
-- คำเตือน: PO ลูกค้าและตัวนับเลขเอกสารจะหาย (เลขจะเริ่ม 0001 ใหม่) — ต้องถอย 202611241010 ก่อน
begin;
drop table if exists public.customer_po_items;
drop function if exists public.calculate_customer_po_item_base_units();
drop table if exists public.customer_purchase_orders;
drop function if exists public.assign_document_number();
drop function if exists public.next_document_number(text);
drop table if exists public.document_number_counters;
drop table if exists public.document_types;
delete from supabase_migrations.schema_migrations where version = '202611241000';
commit;
