-- ถอย migration 27: บัญชีโรงงาน ชุด B (ค่าใช้จ่าย + เจ้าหนี้)
-- คำเตือน: ค่าใช้จ่าย บิลซื้อจาก PO งวดจ่าย Supplier ตั้งค่าบัญชี และรูปใบเสร็จ (รายการ attachments) หาย
--          ประวัติการส่งออกค่าใช้จ่าย (flowaccount_exports ชนิด expenses) ยังอยู่
begin;
drop view if exists public.v_expense_export_rows;
drop view if exists public.v_ap_aging;
drop view if exists public.v_expense_payments;
drop view if exists public.v_expense_lines;
drop view if exists public.v_expenses;
drop view if exists public.v_supplier_flowaccount_contacts;
drop function if exists public.record_expense_export(uuid[], text, integer, date, date, text);
drop trigger if exists goods_receipts_create_expense on public.goods_receipts;
drop function if exists public.goods_receipts_create_expense();
drop function if exists public.create_purchase_expense(uuid);
drop function if exists public.cancel_expense(uuid, text);
drop function if exists public.void_expense_payment(uuid, text);
drop function if exists public.record_expense_payment(uuid, date, numeric, text, text, text);
drop function if exists public.decide_expense(uuid, boolean, text, text);
drop function if exists public.record_expense(uuid, date, jsonb, text[], integer, date, text, text, text, date, text, text);
drop function if exists public.refresh_expense_status(uuid);
drop function if exists public.save_expense_lines(uuid, jsonb);
drop function if exists public.flowaccount_income_types();
delete from public.attachments where entity_type = 'expense';
drop table if exists public.expense_payments;
drop table if exists public.expense_lines;
drop table if exists public.expenses;
drop function if exists public.can_see_expense(text);
drop table if exists public.accounting_settings;
alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue', 'batch_waste',
  'delivery_dispatch', 'delivery_arrival'
));
delete from public.document_number_counters where document_type_code = 'expense';
delete from public.document_types where code = 'expense';
delete from supabase_migrations.schema_migrations where version = '202612081000';
commit;
