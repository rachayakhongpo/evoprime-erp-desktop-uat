-- ถอย migration 36: นำเข้าข้อมูลตั้งต้นจาก Excel (แม่แบบ v2)
-- คำเตือน: ข้อมูลที่นำเข้าไปแล้ว (สาร Supplier ลูกค้า SKU BOM ห้อง Lot ยกมา) ยังอยู่ครบ — หายเฉพาะประวัติการนำเข้า,
--          คีย์กันยอดยกมาซ้ำ และคอลัมน์เสริม (Code ภายใน อายุการเก็บ ที่เก็บ หน่วยเดิม ชื่อจดทะเบียน เวลาส่งของ ชื่อสูตร)
--          ไฟล์ต้นฉบับใน Storage initial-imports ยังอยู่
begin;
-- ราคาล่าสุดแบบเดิม (ชุด 1: current_date)
create or replace view public.v_material_latest_prices
with (security_invoker = true)
as
select distinct on (price.material_id, price.price_type)
  price.material_id,
  price.price_type,
  price.unit_price,
  price.supplier_id,
  price.effective_from,
  price.created_at
from public.material_prices as price
where price.effective_from <= current_date
  and public.can_see_costs()
order by price.material_id, price.price_type, price.effective_from desc, price.created_at desc;
-- ไฟล์ผู้ติดต่อ FlowAccount แบบเดิม (ชุด 13: ชื่อที่ใช้ในโรงงาน)
create or replace function public.flowaccount_contact_rows()
returns table (
  contact_kind text,
  contact_id uuid,
  linked_supplier_id uuid,
  contact_code text,
  business_name text,
  contact_type text,
  business_type text,
  tax_id text,
  branch_name text,
  branch_code text,
  billing_address text,
  postal_code text,
  shipping_address text,
  office_phone text,
  fax text,
  website text,
  contact_person text,
  email text,
  mobile_phone text,
  credit_days integer,
  bank_name text,
  bank_account_name text,
  bank_account_number text,
  bank_branch_code text,
  bank_branch_name text,
  bank_account_type text,
  note text,
  is_active boolean,
  last_exported_at timestamptz,
  last_snapshot jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.can_see_billing() then
    raise exception 'เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
  return query
  with contacts as (
    select 'customer'::text as kind, customer.id, linked.id as linked_id, customer.contact_code, customer.name,
           case when linked.id is null then 'ลูกค้า' else 'ผู้จำหน่ายและลูกค้า' end as type_text,
           customer.business_type, customer.tax_id, customer.branch_name, customer.branch_code,
           coalesce(nullif(btrim(customer.billing_address), ''), customer.address) as billing,
           customer.postal_code, customer.address as shipping, customer.phone, customer.fax, customer.website,
           customer.contact_name, customer.email, customer.mobile_phone,
           coalesce(terms.credit_days, linked.payment_terms_days) as credit,
           coalesce(customer.bank_name, linked.bank_name) as bank,
           case when customer.bank_name is not null then customer.bank_account_name else linked.bank_account_name end as account_name,
           case when customer.bank_name is not null then customer.bank_account_number else linked.bank_account_number end as account_number,
           case when customer.bank_name is not null then customer.bank_branch_code else linked.bank_branch_code end as bank_branch_code,
           case when customer.bank_name is not null then customer.bank_branch_name else linked.bank_branch_name end as bank_branch_name,
           case when customer.bank_name is not null then customer.bank_account_type else linked.bank_account_type end as account_type,
           customer.notes, customer.is_active
    from public.customers as customer
    left join public.customer_finance_terms as terms on terms.customer_id = customer.id
    left join public.suppliers as linked on linked.same_as_customer_id = customer.id
    union all
    select 'supplier', supplier.id, null, supplier.contact_code, supplier.name, 'ผู้จำหน่าย',
           supplier.business_type, supplier.tax_id, supplier.branch_name, supplier.branch_code,
           coalesce(nullif(btrim(supplier.billing_address), ''), supplier.address), supplier.postal_code, supplier.address,
           supplier.phone, supplier.fax, supplier.website, supplier.contact_name, supplier.email, supplier.mobile_phone,
           supplier.payment_terms_days, supplier.bank_name, supplier.bank_account_name, supplier.bank_account_number,
           supplier.bank_branch_code, supplier.bank_branch_name, supplier.bank_account_type, supplier.notes, supplier.is_active
    from public.suppliers as supplier
    where supplier.same_as_customer_id is null
  )
  select contacts.kind, contacts.id, contacts.linked_id, contacts.contact_code, contacts.name, contacts.type_text,
         case when contacts.business_type = 'individual' then 'บุคคลธรรมดา' else 'นิติบุคคล' end,
         contacts.tax_id, contacts.branch_name, contacts.branch_code, contacts.billing, contacts.postal_code, contacts.shipping,
         contacts.phone, contacts.fax, contacts.website, contacts.contact_name, contacts.email, contacts.mobile_phone,
         contacts.credit, contacts.bank, contacts.account_name, contacts.account_number, contacts.bank_branch_code,
         contacts.bank_branch_name, contacts.account_type, contacts.notes, contacts.is_active,
         last_export.created_at, last_export.row_snapshot
  from contacts
  left join lateral (
    select item.created_at, item.row_snapshot from public.flowaccount_contact_exports as item
    where item.contact_kind = contacts.kind and item.contact_id = contacts.id
    order by item.created_at desc limit 1
  ) as last_export on true
  order by contacts.contact_code;
end;
$$;
-- อนุมัติรับเข้าไม่มี PO แบบเดิม (ชุด 8)
create or replace function public.decide_non_po_receipt(
  target_receipt_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.non_po_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_receipt public.non_po_receipts;
  clean_note text := nullif(btrim(note), '');
  quarantine_balance record;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติรับเข้าไม่มี PO ได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_receipt from public.non_po_receipts where id = target_receipt_id for update;
  if saved_receipt.id is null or saved_receipt.status <> 'pending_approval' then
    raise exception 'ใบนี้ไม่ได้รออนุมัติแล้ว' using errcode = 'check_violation';
  end if;
  if saved_receipt.created_by = auth.uid() then
    raise exception 'อนุมัติใบของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  if not approve then
    -- ไม่อนุมัติ: เอายอดออกจากกักกัน (ของไม่ถูกรับเข้าระบบ) · Lot เป็น "ไม่ผ่าน"
    for quarantine_balance in
      select balance.lot_id, balance.location_id, balance.quantity
      from public.non_po_receipt_lines as line
      join public.v_lot_location_balances as balance on balance.lot_id = line.lot_id
      join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'quarantine'
      where line.receipt_id = target_receipt_id and balance.quantity > 0
    loop
      perform public.record_stock_movement(quarantine_balance.lot_id, 'non_po_rejected', quarantine_balance.location_id,
        null, quarantine_balance.quantity, 'ไม่อนุมัติรับเข้าไม่มี PO', clean_note, device);
    end loop;
    update public.lots set status = 'rejected', status_changed_at = now(), status_changed_by = auth.uid()
    where id in (select lot_id from public.non_po_receipt_lines where receipt_id = target_receipt_id);
  end if;
  -- ซื้อเงินสดด่วน: อนุมัติแล้วต้นทุนต่อหน่วยเป็น "ราคาซื้อล่าสุด" ของสาร (คำตอบ PR #10 ข้อ 2 แบบ ข)
  if approve and saved_receipt.reason_code = 'cash_purchase' then
    insert into public.material_prices (material_id, supplier_id, price_type, unit_price, effective_from, notes)
    select line.material_id, saved_receipt.supplier_id, 'last_purchase', cost.unit_cost,
           (now() at time zone 'Asia/Bangkok')::date, 'จาก ' || saved_receipt.document_number || ' (ซื้อเงินสด)'
    from public.non_po_receipt_lines as line
    join public.lot_unit_costs as cost on cost.lot_id = line.lot_id
    where line.receipt_id = target_receipt_id;
  end if;
  update public.non_po_receipts
  set status = case when approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(device), ''), 300), decision_note = clean_note
  where id = target_receipt_id
  returning * into saved_receipt;
  return saved_receipt;
end;
$$;
drop function if exists public.import_initial_data(jsonb, boolean, text, text, text);
drop function if exists public.import_fg_opening(jsonb, text);
drop function if exists public.import_opening_stock(jsonb, text);
drop function if exists public.import_find_location(text);
drop function if exists public.import_boms(jsonb);
drop function if exists public.import_skus(jsonb);
drop function if exists public.import_customers(jsonb);
drop function if exists public.import_suppliers(jsonb);
drop function if exists public.import_material_supplier_links(jsonb);
drop function if exists public.import_materials(jsonb);
drop function if exists public.import_warehouse_rooms(jsonb);
drop function if exists public.import_rooms(jsonb);
drop function if exists public.import_flowaccount_fields(jsonb);
drop function if exists public.import_branch_code(text);
drop function if exists public.import_business_type(text);
drop function if exists public.import_stock_unit(text);
drop function if exists public.import_find_material(text);
drop function if exists public.import_find_customer(text);
drop function if exists public.import_find_supplier(text);
drop function if exists public.import_result(text, jsonb, text, text, text);
drop function if exists public.import_required(jsonb, text, text);
drop function if exists public.import_date(jsonb, text, text);
drop function if exists public.import_number(jsonb, text, text);
drop function if exists public.import_text(jsonb, text);
do $$
begin
  if to_regclass('storage.buckets') is not null then
    drop policy if exists initial_imports_insert on storage.objects;
    drop policy if exists initial_imports_select on storage.objects;
  end if;
end;
$$;
drop table if exists public.initial_stock_import_keys;
drop table if exists public.initial_data_imports;
alter table public.non_po_receipts drop column if exists from_initial_import;
alter table public.skus drop column if exists bom_recipe_name;
alter table public.customers drop column if exists legal_name;
alter table public.suppliers drop column if exists lead_time_days;
alter table public.suppliers drop column if exists legal_name;
alter table public.materials drop column if exists unit_label;
alter table public.materials drop column if exists storage_hint;
alter table public.materials drop column if exists shelf_life_months;
alter table public.materials drop column if exists internal_code;
delete from supabase_migrations.schema_migrations where version = '202612171000';
commit;
