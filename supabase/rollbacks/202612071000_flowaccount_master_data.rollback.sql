-- ถอย migration 26: บัญชีโรงงาน ชุด A (ข้อมูลหลักผู้ติดต่อ + ผังบัญชี + หมวดค่าใช้จ่าย + บันทึกส่งออก)
-- คำเตือน: ฟิลด์ผู้ติดต่อใหม่ (รหัส CU/SP สาขา ที่อยู่ออกใบกำกับ ธนาคาร ฯลฯ) หาย · หมวดค่าใช้จ่าย ผังบัญชี ประวัติส่งออกหาย
--          ตำแหน่งการเงินกลับไปแก้ลูกค้า/Supplier ไม่ได้และไม่เห็น Supplier
begin;
drop view if exists public.v_flowaccount_exports;
drop function if exists public.flowaccount_product_rows();
drop function if exists public.link_supplier_to_customer(uuid, uuid);
drop function if exists public.record_flowaccount_export(text, text, integer, jsonb, date, date, text, text);
drop function if exists public.flowaccount_contact_rows();
drop table if exists public.flowaccount_contact_exports;
drop table if exists public.flowaccount_exports;
drop table if exists public.expense_categories;
drop table if exists public.flowaccount_accounts;

drop policy if exists customers_insert on public.customers;
drop policy if exists customers_update on public.customers;
create policy customers_insert on public.customers for insert to authenticated
  with check (public.has_position(variadic array['executive', 'planner']::text[]));
create policy customers_update on public.customers for update to authenticated
  using (public.has_position(variadic array['executive', 'planner']::text[]))
  with check (public.has_position(variadic array['executive', 'planner']::text[]));
drop policy if exists suppliers_select on public.suppliers;
drop policy if exists suppliers_insert on public.suppliers;
drop policy if exists suppliers_update on public.suppliers;
create policy suppliers_select on public.suppliers for select to authenticated
  using (public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'planner', 'factory_manager'));
create policy suppliers_insert on public.suppliers for insert to authenticated
  with check (public.has_position(variadic array['executive', 'purchasing']::text[]));
create policy suppliers_update on public.suppliers for update to authenticated
  using (public.has_position(variadic array['executive', 'purchasing']::text[]))
  with check (public.has_position(variadic array['executive', 'purchasing']::text[]));

drop trigger if exists customers_assign_contact_code on public.customers;
drop trigger if exists suppliers_assign_contact_code on public.suppliers;
drop function if exists public.assign_contact_code();
delete from public.lot_number_counters where prefix in ('CU', 'SP');
alter table public.suppliers drop column if exists same_as_customer_id;
do $$
declare
  table_name text;
begin
  foreach table_name in array array['customers', 'suppliers'] loop
    execute format($sql$
      alter table public.%1$I
        drop column if exists contact_code, drop column if exists business_type, drop column if exists branch_name,
        drop column if exists branch_code, drop column if exists billing_address, drop column if exists postal_code,
        drop column if exists mobile_phone, drop column if exists fax, drop column if exists website,
        drop column if exists bank_name, drop column if exists bank_account_name, drop column if exists bank_account_number,
        drop column if exists bank_branch_code, drop column if exists bank_branch_name, drop column if exists bank_account_type
    $sql$, table_name);
    execute format('comment on column public.%I.address is null', table_name);
    execute format('comment on column public.%I.phone is null', table_name);
  end loop;
end;
$$;
delete from supabase_migrations.schema_migrations where version = '202612071000';
commit;
