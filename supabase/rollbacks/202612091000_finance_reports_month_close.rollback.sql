-- ถอย migration 28: บัญชีโรงงาน ชุด C (รายการขาย · รายงาน · Dashboard · ปิดเดือน) + ผู้รับเงินทั่วไป + คืนของรอปรับบิล
-- คำเตือน: ประวัติปิดเดือน/รายการไฟล์ บันทึกปรับบิลคืนของ และการบันทึกว่าใบวางบิลส่งออกแล้ว หาย
--          ไฟล์ใน Storage (accounting-exports) ไม่ถูกลบ · ผู้รับเงินทั่วไปยังอยู่ในตาราง suppliers (กลายเป็น Supplier ปกติ)
begin;
drop view if exists public.v_accounting_periods;
drop view if exists public.v_expense_category_totals;
drop view if exists public.v_cash_movements;
drop view if exists public.v_sales_export_rows;
drop view if exists public.v_supplier_return_adjustments;
drop function if exists public.reopen_accounting_period(date, text);
drop function if exists public.close_accounting_period(date, jsonb, uuid[], uuid[], text);
drop function if exists public.finance_sku_margins(date, date);
drop function if exists public.opening_balance_report(date);
drop function if exists public.record_sales_export(uuid[], text, integer, date, date, text);
drop function if exists public.acknowledge_supplier_return(uuid, text, text);
drop trigger if exists billing_notes_lock_closed_month on public.billing_notes;
drop trigger if exists billing_payments_lock_closed_month on public.billing_payments;
drop trigger if exists expense_payments_lock_closed_month on public.expense_payments;
drop trigger if exists expense_lines_lock_closed_month on public.expense_lines;
drop trigger if exists expenses_lock_closed_month on public.expenses;
drop function if exists public.lock_closed_month_billing_notes();
drop function if exists public.lock_closed_month_payments();
drop function if exists public.lock_closed_month_expense_lines();
drop function if exists public.lock_closed_month_expenses();
drop function if exists public.raise_month_locked(date);
drop function if exists public.is_month_locked(date);
do $$
begin
  if to_regclass('storage.buckets') is not null then
    drop policy if exists accounting_exports_insert on storage.objects;
    drop policy if exists accounting_exports_select on storage.objects;
  end if;
end;
$$;
drop table if exists public.accounting_period_files;
drop table if exists public.accounting_periods;
alter table public.billing_notes drop column if exists flowaccount_export_id;
drop table if exists public.supplier_return_adjustments;
drop policy if exists suppliers_insert on public.suppliers;
drop policy if exists suppliers_update on public.suppliers;
create policy suppliers_insert on public.suppliers for insert to authenticated with check (public.has_position('executive', 'purchasing', 'finance'));
create policy suppliers_update on public.suppliers for update to authenticated
  using (public.has_position('executive', 'purchasing', 'finance')) with check (public.has_position('executive', 'purchasing', 'finance'));
alter table public.suppliers drop column if exists supplier_kind;
delete from supabase_migrations.schema_migrations where version = '202612091000';
commit;
