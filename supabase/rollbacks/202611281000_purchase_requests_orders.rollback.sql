-- ถอย migration 11: ขอซื้อ / ใบสั่งซื้อ / อนุมัติ
-- คำเตือน: ใบขอซื้อ ใบสั่งซื้อ ราคาซื้อ และประวัติอนุมัติจะหาย — ต้องถอย 202611281010 ก่อน
--          ราคาซื้อล่าสุดที่บันทึกลง material_prices ตอนอนุมัติยังอยู่ (เป็นประวัติราคา ไม่ลบ)
begin;
drop function if exists public.cancel_purchase_order(uuid, text);
drop function if exists public.decide_purchase_order(uuid, boolean, text, text);
drop function if exists public.submit_purchase_order(uuid);
drop function if exists public.save_purchase_order(uuid, uuid, jsonb, date, numeric, uuid, uuid, text);
drop function if exists public.cancel_purchase_request(uuid, text);
drop function if exists public.create_purchase_request(jsonb, date, text, uuid, text);
drop table if exists public.purchase_order_events;
drop table if exists public.purchase_order_item_prices;
drop table if exists public.purchase_order_items;
drop table if exists public.purchase_orders;
drop table if exists public.purchase_request_items;
drop table if exists public.purchase_requests;
delete from public.document_number_counters where document_type_code in ('purchase_request', 'purchase_order');
delete from public.document_types where code in ('purchase_request', 'purchase_order');
delete from supabase_migrations.schema_migrations where version = '202611281000';
commit;
