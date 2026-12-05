-- =====================================================================
-- MIGRATIONS-15 — ชุดที่ 15: บัญชีโรงงาน C · ส่งออกรายการขาย · รายงานรับ-จ่าย/ยอดยกมา · Dashboard การเงิน · ปิดเดือน + ล็อกเดือน · ผู้รับเงินทั่วไป
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → บัญชี → ปิดเดือน: ปิดเดือนที่ผ่านมาเพื่อเตรียมไฟล์ FlowAccount
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612091000_finance_reports_month_close.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000')) <> 27 then
    raise exception 'ต้องรัน MIGRATIONS-14-expenses-payables.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612091000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612091000_finance_reports_month_close.sql
-- #####################################################################

-- =====================================================================
-- Migration 28 (ชุด 15): บัญชีโรงงาน ชุด C — ส่งออกรายการขาย · รายงาน · Dashboard การเงิน · ปิดเดือน
-- เฟส 3.5 (docs/flowaccount/README.md) + คำตอบ PR #20 ข้อ 5-6
--   1) suppliers.supplier_kind  material = Supplier วัตถุดิบ · general_payee = ผู้รับเงินทั่วไป (การไฟฟ้า ช่างซ่อม ฯลฯ)
--      ผู้จัดการโรงงานเพิ่ม/แก้ได้เฉพาะ "ผู้รับเงินทั่วไป" (คำตอบ PR #20 ข้อ 6)
--   2) supplier_return_adjustments  คืนของ Supplier ที่บิลซื้อจาก PO ยังไม่ปรับ → การ์ดเตือนการเงิน (คำตอบ PR #20 ข้อ 5)
--   3) ส่งออกรายการขาย (เอกสารขายเงินสด FlowAccount) — v_sales_export_rows + record_sales_export()
--   4) รายงาน: v_cash_movements (รับ-จ่ายรายเดือน) · opening_balance_report() (ยอดยกมา ลูกหนี้ เจ้าหนี้ สต็อก)
--   5) Dashboard: v_expense_category_totals · finance_sku_margins() (ต้นทุนจริง vs ราคาขาย กำไรขั้นต้น — ผู้บริหารเท่านั้น)
--   6) ปิดเดือน: accounting_periods + accounting_period_files · close/reopen · ล็อกเอกสารเงินของเดือนที่ปิด
--      ไฟล์อยู่ใน Storage bucket accounting-exports โฟลเดอร์ FlowAccount/<ปี-เดือน>/
-- ถอยกลับ: supabase/rollbacks/202612091000_finance_reports_month_close.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ผู้รับเงินทั่วไป
-- ---------------------------------------------------------------------
alter table public.suppliers add column supplier_kind text not null default 'material'
  check (supplier_kind in ('material', 'general_payee'));
comment on column public.suppliers.supplier_kind is 'material = Supplier วัตถุดิบ/บรรจุภัณฑ์ · general_payee = ผู้รับเงินทั่วไป (ค่าไฟ ค่าซ่อม ฯลฯ ผู้จัดการโรงงานเพิ่มได้)';

drop policy suppliers_insert on public.suppliers;
drop policy suppliers_update on public.suppliers;
-- ผู้บริหาร จัดซื้อ การเงิน: ทุกประเภท · ผู้จัดการโรงงาน: เฉพาะผู้รับเงินทั่วไป (เปลี่ยนเป็น Supplier วัตถุดิบไม่ได้)
create policy suppliers_insert on public.suppliers for insert to authenticated
  with check (public.has_position('executive', 'purchasing', 'finance')
              or (public.has_position('factory_manager') and supplier_kind = 'general_payee'));
create policy suppliers_update on public.suppliers for update to authenticated
  using (public.has_position('executive', 'purchasing', 'finance')
         or (public.has_position('factory_manager') and supplier_kind = 'general_payee'))
  with check (public.has_position('executive', 'purchasing', 'finance')
              or (public.has_position('factory_manager') and supplier_kind = 'general_payee'));

-- ---------------------------------------------------------------------
-- 2) คืนของ Supplier รอปรับบิล
--    ตัวอย่าง: รับ M-0002 100 kg (บิลซื้อ 18,000) → QC ไม่ผ่าน คืน 20 kg × 180 = 3,600 → การ์ด "รอปรับบิล"
--    การเงินปรับบิล/รอใบลดหนี้ แล้วกด "ปรับแล้ว" พร้อมหมายเหตุ (ไม่หักบิลอัตโนมัติ — DECISIONS 80)
-- ---------------------------------------------------------------------
create table public.supplier_return_adjustments (
  id uuid primary key default gen_random_uuid(),
  stock_movement_id uuid not null unique references public.stock_movements (id),
  note text not null check (btrim(note) <> ''),
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.supplier_return_adjustments is 'การเงินรับทราบ/ปรับบิลซื้อแล้ว สำหรับการคืนของ Supplier แต่ละครั้ง';

-- ---------------------------------------------------------------------
-- 3) รายการขายส่งออกแล้ว
-- ---------------------------------------------------------------------
alter table public.billing_notes add column flowaccount_export_id uuid references public.flowaccount_exports (id);
comment on column public.billing_notes.flowaccount_export_id is 'ส่งออกรายการขายให้ FlowAccount แล้ว (ไฟล์ไหน) — ว่าง = ยังไม่ส่ง';

-- ---------------------------------------------------------------------
-- 6) งวดบัญชี (ปิดเดือน)
-- ---------------------------------------------------------------------
create table public.accounting_periods (
  id uuid primary key default gen_random_uuid(),
  period_month date not null unique check (extract(day from period_month) = 1),   -- วันที่ 1 ของเดือน
  status text not null check (status in ('closed', 'reopened')),
  close_count integer not null default 1,
  closed_at timestamptz not null default now(),
  closed_by uuid,
  close_device text,
  reopened_at timestamptz,
  reopened_by uuid,
  reopen_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'reopened' or nullif(btrim(reopen_reason), '') is not null)
);
comment on table public.accounting_periods is 'เดือนที่ปิดบัญชีแล้ว (ล็อกเอกสารเงิน) · ผู้บริหารปลดล็อกได้พร้อมเหตุผล';

create table public.accounting_period_files (
  id uuid primary key default gen_random_uuid(),
  accounting_period_id uuid not null references public.accounting_periods (id),
  close_round integer not null,
  file_kind text not null check (file_kind in ('contacts', 'expenses', 'sales', 'cash_report', 'opening_balance', 'dashboard')),
  file_name text not null,
  storage_path text not null,
  row_count integer not null default 0 check (row_count >= 0),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.accounting_period_files is 'ไฟล์ชุด FlowAccount ของเดือน (Storage accounting-exports/FlowAccount/<ปี-เดือน>/) — ปิดซ้ำเก็บรอบใหม่';
create index accounting_period_files_period_idx on public.accounting_period_files (accounting_period_id, close_round);

do $$
declare
  table_name text;
begin
  foreach table_name in array array['supplier_return_adjustments', 'accounting_periods', 'accounting_period_files'] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
  end loop;
end;
$$;
create policy supplier_return_adjustments_select on public.supplier_return_adjustments
  for select to authenticated using (public.can_see_billing());
-- ทุกคนดูได้ว่าเดือนไหนปิดแล้ว (ผู้จัดการโรงงานบันทึกค่าใช้จ่ายต้องรู้) · ไฟล์เฉพาะผู้บริหาร/การเงิน
create policy accounting_periods_select on public.accounting_periods for select to authenticated using (public.is_active_staff());
create policy accounting_period_files_select on public.accounting_period_files
  for select to authenticated using (public.can_see_billing());

-- Storage: ไฟล์ปิดเดือน (บน Supabase จริงเท่านั้น — ฐานข้อมูลเทสต์ไม่มี schema storage)
do $$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('accounting-exports', 'accounting-exports', false, 20971520,
            array['application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/pdf'])
    on conflict (id) do nothing;
    execute $policy$
      create policy accounting_exports_insert on storage.objects for insert to authenticated
      with check (bucket_id = 'accounting-exports' and public.can_see_billing()
                  and (storage.foldername(name))[1] = 'FlowAccount')
    $policy$;
    execute $policy$
      create policy accounting_exports_select on storage.objects for select to authenticated
      using (bucket_id = 'accounting-exports' and public.can_see_billing())
    $policy$;
  end if;
end;
$$;

-- เดือนนี้ปิดบัญชีแล้วหรือยัง · ตัวอย่าง: ปิด พ.ย. 2026 → is_month_locked('2026-11-15') = true
create function public.is_month_locked(target_date date)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select target_date is not null and exists (
    select 1 from public.accounting_periods
    where period_month = date_trunc('month', target_date)::date and status = 'closed')
$$;
revoke all on function public.is_month_locked(date) from public, anon;
grant execute on function public.is_month_locked(date) to authenticated;

create function public.raise_month_locked(target_date date)
returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'เดือน % ปิดบัญชีแล้ว — ให้ผู้บริหารปลดล็อกเดือนก่อนแก้ไข', to_char(target_date, 'MM/YYYY')
    using errcode = 'check_violation';
end;
$$;
revoke all on function public.raise_month_locked(date) from public, anon, authenticated;

-- ล็อกเอกสารเงินของเดือนที่ปิด
--   ห้าม: สร้างใหม่ย้อนเข้าเดือนที่ปิด · แก้ยอด/วันที่/คู่ค้า · ยกเลิก
--   ยังทำได้: สถานะจ่าย/รับเงิน (จ่ายบิลเก่าในเดือนใหม่) · บันทึกว่าส่งออกแล้ว
create function public.lock_closed_month_expenses()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if public.is_month_locked(new.expense_date) then perform public.raise_month_locked(new.expense_date); end if;
    return new;
  end if;
  if (row(new.expense_date, new.supplier_id, new.subtotal, new.vat_amount, new.total_amount, new.withholding_amount,
          new.net_payable, new.credit_days, new.due_date, new.description, new.notes)
      is distinct from
      row(old.expense_date, old.supplier_id, old.subtotal, old.vat_amount, old.total_amount, old.withholding_amount,
          old.net_payable, old.credit_days, old.due_date, old.description, old.notes))
     or (new.status in ('cancelled', 'rejected') and new.status is distinct from old.status) then
    if public.is_month_locked(old.expense_date) then perform public.raise_month_locked(old.expense_date); end if;
    if public.is_month_locked(new.expense_date) then perform public.raise_month_locked(new.expense_date); end if;
  end if;
  return new;
end;
$$;
create trigger expenses_lock_closed_month before insert or update on public.expenses
  for each row execute function public.lock_closed_month_expenses();

create function public.lock_closed_month_expense_lines()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  document_date date;
begin
  select expense_date into document_date from public.expenses
  where id = case when tg_op = 'DELETE' then old.expense_id else new.expense_id end;
  if public.is_month_locked(document_date) then perform public.raise_month_locked(document_date); end if;
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;
create trigger expense_lines_lock_closed_month before insert or update or delete on public.expense_lines
  for each row execute function public.lock_closed_month_expense_lines();

-- งวดจ่าย/รับเงิน: บันทึกหรือยกเลิกงวดที่ลงวันที่ในเดือนที่ปิดไม่ได้
create function public.lock_closed_month_payments()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.is_month_locked(new.paid_on) then perform public.raise_month_locked(new.paid_on); end if;
  if tg_op = 'UPDATE' and public.is_month_locked(old.paid_on) then perform public.raise_month_locked(old.paid_on); end if;
  return new;
end;
$$;
create trigger expense_payments_lock_closed_month before insert or update on public.expense_payments
  for each row execute function public.lock_closed_month_payments();
create trigger billing_payments_lock_closed_month before insert or update on public.billing_payments
  for each row execute function public.lock_closed_month_payments();

create function public.lock_closed_month_billing_notes()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if public.is_month_locked(new.billed_on) then perform public.raise_month_locked(new.billed_on); end if;
    return new;
  end if;
  -- ส่งออกรายการขายแล้ว → ยกเลิกไม่ได้ (สำนักงานบัญชีออกใบกำกับไปแล้ว ให้ยกเลิกใน FlowAccount + ทำใบลดหนี้)
  if new.status = 'cancelled' and old.status <> 'cancelled' and old.flowaccount_export_id is not null then
    raise exception 'ส่งออก FlowAccount ไปแล้ว — ให้สำนักงานบัญชียกเลิก/ออกใบลดหนี้ใน FlowAccount' using errcode = 'check_violation';
  end if;
  if (row(new.billed_on, new.customer_id, new.vat_percent, new.subtotal, new.vat_amount, new.total_amount,
          new.credit_days, new.due_date, new.notes)
      is distinct from
      row(old.billed_on, old.customer_id, old.vat_percent, old.subtotal, old.vat_amount, old.total_amount,
          old.credit_days, old.due_date, old.notes))
     or (new.status = 'cancelled' and old.status <> 'cancelled') then
    if public.is_month_locked(old.billed_on) then perform public.raise_month_locked(old.billed_on); end if;
    if public.is_month_locked(new.billed_on) then perform public.raise_month_locked(new.billed_on); end if;
  end if;
  return new;
end;
$$;
create trigger billing_notes_lock_closed_month before insert or update on public.billing_notes
  for each row execute function public.lock_closed_month_billing_notes();

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.lock_closed_month_expenses()', 'public.lock_closed_month_expense_lines()',
    'public.lock_closed_month_payments()', 'public.lock_closed_month_billing_notes()'
  ] loop
    execute format('revoke all on function %s from public, anon, authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- ฟังก์ชัน
-- ---------------------------------------------------------------------
-- การเงินรับทราบ/ปรับบิลแล้วสำหรับการคืนของ 1 ครั้ง
create function public.acknowledge_supplier_return(target_movement_id uuid, note text, device text default null)
returns public.supplier_return_adjustments
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.supplier_return_adjustments;
begin
  perform public.require_billing_position();
  if not exists (select 1 from public.stock_movements where id = target_movement_id and movement_type = 'return_to_supplier') then
    raise exception 'ไม่พบรายการคืนของ Supplier' using errcode = 'check_violation';
  end if;
  if nullif(btrim(note), '') is null then
    raise exception 'ใส่หมายเหตุ เช่น หักบิลแล้ว / รอใบลดหนี้เลขที่ ...' using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.supplier_return_adjustments where stock_movement_id = target_movement_id) then
    raise exception 'รายการนี้บันทึกปรับบิลไปแล้ว' using errcode = 'check_violation';
  end if;
  insert into public.supplier_return_adjustments (stock_movement_id, note, device, created_by)
  values (target_movement_id, btrim(note), left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  return saved_row;
end;
$$;

-- บันทึกว่าใบวางบิลชุดนี้ส่งออกรายการขายแล้ว (ผู้บริหาร/การเงิน)
create function public.record_sales_export(
  billing_note_ids uuid[],
  file_name text,
  row_count integer,
  period_start date,
  period_end date,
  device text default null
)
returns public.flowaccount_exports
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_export public.flowaccount_exports;
begin
  perform public.require_billing_position();
  if coalesce(array_length(billing_note_ids, 1), 0) = 0 then
    raise exception 'ไม่มีใบวางบิลให้ส่งออก' using errcode = 'check_violation';
  end if;
  saved_export := public.record_flowaccount_export('sales', file_name, row_count, '[]'::jsonb, period_start, period_end,
    array_length(billing_note_ids, 1) || ' ใบวางบิล', device);
  update public.billing_notes set flowaccount_export_id = saved_export.id
  where id = any (billing_note_ids) and status <> 'cancelled';
  return saved_export;
end;
$$;

-- รายงานยอดยกมา ณ สิ้นวันที่กำหนด (ให้สำนักงานบัญชีคีย์ยอดยกมาเอง — ไม่ส่งออกแม่แบบ JV)
--   ลูกหนี้: ใบวางบิลถึงวันนั้น − รับเงิน/หัก ณ ที่จ่ายถึงวันนั้น · เจ้าหนี้: ค่าใช้จ่าย − จ่ายถึงวันนั้น
--   สต็อก (ผู้บริหารเท่านั้น — มูลค่า = ต้นทุน): ยอดคงเหลือต่อ Lot จาก stock_movements × ต้นทุนต่อหน่วยของ Lot
--     ตัวอย่าง: Lot M-0001-2611-001 เหลือ 40 kg × 180 = 7,200 · Lot FG เหลือ 3,000 ซอง × 2.15 = 6,450
create function public.opening_balance_report(as_of date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  cutoff timestamptz := ((as_of + 1)::timestamp at time zone 'Asia/Bangkok');
  receivables jsonb;
  payables jsonb;
  stock jsonb;
begin
  perform public.require_billing_position();
  if as_of is null then
    raise exception 'เลือกวันที่' using errcode = 'check_violation';
  end if;
  select coalesce(jsonb_agg(row_data order by row_data ->> 'customer_name', row_data ->> 'document_number'), '[]'::jsonb)
  into receivables
  from (
    select jsonb_build_object(
      'document_number', note.document_number, 'customer_name', customer.name, 'contact_code', customer.contact_code,
      'billed_on', note.billed_on, 'due_date', note.due_date, 'total_amount', note.total_amount,
      'settled_amount', coalesce(settled.amount, 0),
      'outstanding_amount', note.total_amount - coalesce(settled.amount, 0)) as row_data
    from public.billing_notes as note
    join public.customers as customer on customer.id = note.customer_id
    left join lateral (
      select sum(payment.amount + payment.withholding_amount) as amount from public.billing_payments as payment
      where payment.billing_note_id = note.id and payment.paid_on <= as_of
        and (payment.voided_at is null or payment.voided_at >= cutoff)
    ) as settled on true
    where note.billed_on <= as_of and (note.status <> 'cancelled' or note.cancelled_at >= cutoff)
      and note.total_amount - coalesce(settled.amount, 0) > 0
  ) as rows;
  select coalesce(jsonb_agg(row_data order by row_data ->> 'supplier_name', row_data ->> 'document_number'), '[]'::jsonb)
  into payables
  from (
    select jsonb_build_object(
      'document_number', coalesce(receipt.document_number, expense.document_number), 'supplier_name', supplier.name,
      'contact_code', supplier.contact_code, 'expense_date', expense.expense_date, 'due_date', expense.due_date,
      'net_payable', expense.net_payable, 'paid_amount', coalesce(paid.amount, 0),
      'outstanding_amount', expense.net_payable - coalesce(paid.amount, 0)) as row_data
    from public.expenses as expense
    join public.suppliers as supplier on supplier.id = expense.supplier_id
    left join public.goods_receipts as receipt on receipt.id = expense.goods_receipt_id
    left join lateral (
      select sum(payment.amount) as amount from public.expense_payments as payment
      where payment.expense_id = expense.id and payment.paid_on <= as_of
        and (payment.voided_at is null or payment.voided_at >= cutoff)
    ) as paid on true
    where expense.expense_date <= as_of and expense.status in ('approved', 'partially_paid', 'paid')
      and expense.net_payable - coalesce(paid.amount, 0) > 0
  ) as rows;
  if public.has_position('executive') then
    with balances as (
      select movement.lot_id,
             sum(case when movement.to_location_id is not null then movement.quantity else 0 end)
             - sum(case when movement.from_location_id is not null then movement.quantity else 0 end) as quantity
      from public.stock_movements as movement
      where movement.created_at < cutoff
      group by movement.lot_id
    ),
    fg_costs as (
      select cost.production_order_id, sum(cost.total_cost) / nullif(sum(cost.produced_units), 0) as unit_cost
      from public.v_batch_actual_costs as cost where cost.produced_units > 0
      group by cost.production_order_id
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'lot_kind', lot.lot_kind, 'lot_number', lot.lot_number,
      'item_code', coalesce(material.code, sku.code), 'item_name', coalesce(secret.name, sku.name),
      'unit', coalesce(material.stock_unit, 'ซอง'), 'quantity', round(balances.quantity, 4),
      'unit_cost', round(coalesce(material_cost.unit_cost, fg_costs.unit_cost), 4),
      'value', round(balances.quantity * coalesce(material_cost.unit_cost, fg_costs.unit_cost), 2))
      order by lot.lot_kind desc, coalesce(material.code, sku.code), lot.lot_number), '[]'::jsonb)
    into stock
    from balances
    join public.lots as lot on lot.id = balances.lot_id
    left join public.materials as material on material.id = lot.material_id
    left join public.material_secrets as secret on secret.material_id = lot.material_id
    left join public.skus as sku on sku.id = lot.sku_id
    left join public.v_lot_unit_costs as material_cost on material_cost.lot_id = lot.id
    left join fg_costs on fg_costs.production_order_id = lot.production_order_id and lot.lot_kind = 'fg'
    where balances.quantity > 0.00005;
  end if;
  return jsonb_build_object('as_of', as_of, 'receivables', receivables, 'payables', payables,
                            'stock', stock, 'stock_visible', public.has_position('executive'));
end;
$$;

-- ต้นทุนจริง vs ราคาขาย ต่อ SKU ในช่วงวันที่วางบิล (ผู้บริหารเท่านั้น — กำไรขั้นต้น)
--   ต้นทุนจริงต่อหน่วย = ต้นทุนจริงรวมของ Batch ในใบสั่งผลิตของ Lot ที่ส่ง ÷ จำนวนที่ผลิตได้
--   ตัวอย่าง: ขาย 45,000 ซอง × 4.50 = 202,500 · ต้นทุน 2.15/ซอง = 96,750 → กำไรขั้นต้น 105,750 (52.22%)
create function public.finance_sku_margins(period_start date, period_end date)
returns table (
  sku_id uuid,
  sku_code text,
  sku_name text,
  units_sold numeric,
  sales_amount numeric,
  average_price numeric,
  cost_per_unit numeric,
  cost_amount numeric,
  units_without_cost numeric,
  gross_profit numeric,
  margin_percent numeric
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive') then
    raise exception 'ต้นทุนจริงและกำไรขั้นต้นดูได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  return query
  with order_costs as (
    select cost.production_order_id, sum(cost.total_cost) / nullif(sum(cost.produced_units), 0) as unit_cost
    from public.v_batch_actual_costs as cost where cost.produced_units > 0
    group by cost.production_order_id
  ),
  lines as (
    select item.sku_id, item.base_units, item.amount, order_costs.unit_cost
    from public.billing_note_items as item
    join public.billing_notes as note on note.id = item.billing_note_id
    join public.delivery_note_items as delivery_item on delivery_item.id = item.delivery_note_item_id
    join public.lots as lot on lot.id = delivery_item.lot_id
    left join order_costs on order_costs.production_order_id = lot.production_order_id
    where note.status <> 'cancelled' and note.billed_on between period_start and period_end
  ),
  totals as (
    select lines.sku_id,
           sum(lines.base_units)::numeric as units,
           sum(lines.amount) as sales,
           sum(lines.base_units * lines.unit_cost) as cost,
           sum(lines.base_units) filter (where lines.unit_cost is null)::numeric as missing_units,
           sum(lines.base_units) filter (where lines.unit_cost is not null)::numeric as costed_units,
           sum(lines.amount) filter (where lines.unit_cost is not null) as costed_sales
    from lines group by lines.sku_id
  )
  select totals.sku_id, sku.code, sku.name, totals.units, round(totals.sales, 2),
         round(totals.sales / nullif(totals.units, 0), 4),
         round(totals.cost / nullif(totals.costed_units, 0), 4),
         round(coalesce(totals.cost, 0), 2),
         coalesce(totals.missing_units, 0),
         round(coalesce(totals.costed_sales, 0) - coalesce(totals.cost, 0), 2),
         round((coalesce(totals.costed_sales, 0) - coalesce(totals.cost, 0)) / nullif(totals.costed_sales, 0) * 100, 2)
  from totals join public.skus as sku on sku.id = totals.sku_id
  order by totals.sales desc;
end;
$$;

-- ปิดเดือน: บันทึกไฟล์ชุด FlowAccount (อัปโหลดเข้า Storage แล้ว) + บันทึกว่าค่าใช้จ่าย/ใบวางบิลส่งออกแล้ว + ล็อกเดือน
--   files: [{ "file_kind": "sales", "file_name": "FlowAccount-Sales-2026-11.xlsx",
--             "storage_path": "FlowAccount/2026-11/FlowAccount-Sales-2026-11.xlsx", "row_count": 12 }]
--   ปิดได้เฉพาะเดือนที่ผ่านไปแล้ว · ค่าใช้จ่ายรออนุมัติในเดือนนั้นต้องตัดสินให้ครบก่อน
create function public.close_accounting_period(
  target_month date,
  files jsonb,
  expense_ids uuid[] default '{}',
  billing_note_ids uuid[] default '{}',
  device text default null
)
returns public.accounting_periods
language plpgsql
security definer
set search_path = ''
as $$
declare
  month_start date := date_trunc('month', target_month)::date;
  month_end date := (date_trunc('month', target_month) + interval '1 month - 1 day')::date;
  folder text := 'FlowAccount/' || to_char(date_trunc('month', target_month), 'YYYY-MM') || '/';
  saved_period public.accounting_periods;
  file_row jsonb;
  clean_device text := left(nullif(btrim(device), ''), 300);
begin
  perform public.require_billing_position();
  if month_start is null or month_start >= date_trunc('month', (now() at time zone 'Asia/Bangkok'))::date then
    raise exception 'ปิดได้เฉพาะเดือนที่ผ่านไปแล้ว' using errcode = 'check_violation';
  end if;
  if public.is_month_locked(month_start) then
    raise exception 'เดือน % ปิดไปแล้ว', to_char(month_start, 'MM/YYYY') using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.expenses where status = 'pending_approval' and expense_date between month_start and month_end) then
    raise exception 'มีค่าใช้จ่ายรออนุมัติในเดือนนี้ — อนุมัติ/ไม่อนุมัติให้ครบก่อนปิดเดือน' using errcode = 'check_violation';
  end if;
  if jsonb_typeof(files) is distinct from 'array' or jsonb_array_length(files) = 0 then
    raise exception 'ไม่มีไฟล์ของเดือนนี้' using errcode = 'check_violation';
  end if;
  for file_row in select * from jsonb_array_elements(files) loop
    if coalesce(file_row ->> 'storage_path', '') not like folder || '%' then
      raise exception 'ไฟล์ต้องอยู่ในโฟลเดอร์ %', folder using errcode = 'check_violation';
    end if;
  end loop;
  if coalesce(array_length(expense_ids, 1), 0) > 0 then
    perform public.record_expense_export(expense_ids, 'FlowAccount-Expenses-' || to_char(month_start, 'YYYY-MM') || '.xlsx',
      (select count(*)::integer from public.expense_lines where expense_id = any (expense_ids)), month_start, month_end, clean_device);
  end if;
  if coalesce(array_length(billing_note_ids, 1), 0) > 0 then
    perform public.record_sales_export(billing_note_ids, 'FlowAccount-Sales-' || to_char(month_start, 'YYYY-MM') || '.xlsx',
      (select count(*)::integer from public.billing_note_items where billing_note_id = any (billing_note_ids)),
      month_start, month_end, clean_device);
  end if;
  insert into public.accounting_periods (period_month, status, close_count, closed_at, closed_by, close_device, created_by)
  values (month_start, 'closed', 1, now(), auth.uid(), clean_device, auth.uid())
  on conflict (period_month) do update
    set status = 'closed', close_count = public.accounting_periods.close_count + 1, closed_at = now(),
        closed_by = auth.uid(), close_device = clean_device
  returning * into saved_period;
  insert into public.accounting_period_files (accounting_period_id, close_round, file_kind, file_name, storage_path, row_count, created_by)
  select saved_period.id, saved_period.close_count, item ->> 'file_kind', item ->> 'file_name', item ->> 'storage_path',
         coalesce((item ->> 'row_count')::integer, 0), auth.uid()
  from jsonb_array_elements(files) as item;
  return saved_period;
end;
$$;

-- ปลดล็อกเดือน (ผู้บริหารเท่านั้น + เหตุผล) → แก้เอกสารได้ แล้วปิดเดือนใหม่ (ไฟล์รอบใหม่)
create function public.reopen_accounting_period(target_month date, reason text)
returns public.accounting_periods
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_period public.accounting_periods;
begin
  if not public.has_position('executive') then
    raise exception 'ปลดล็อกเดือนได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการปลดล็อก' using errcode = 'check_violation';
  end if;
  update public.accounting_periods
  set status = 'reopened', reopened_at = now(), reopened_by = auth.uid(), reopen_reason = btrim(reason)
  where period_month = date_trunc('month', target_month)::date and status = 'closed'
  returning * into saved_period;
  if saved_period.id is null then
    raise exception 'เดือนนี้ยังไม่ได้ปิด' using errcode = 'check_violation';
  end if;
  return saved_period;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.acknowledge_supplier_return(uuid, text, text)',
    'public.record_sales_export(uuid[], text, integer, date, date, text)',
    'public.opening_balance_report(date)',
    'public.finance_sku_margins(date, date)',
    'public.close_accounting_period(date, jsonb, uuid[], uuid[], text)',
    'public.reopen_accounting_period(date, text)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- Views
-- ---------------------------------------------------------------------
-- คืนของ Supplier ของ Lot ที่มีบิลซื้อจาก PO แล้ว (ผู้บริหาร/การเงิน) · adjusted_at ว่าง = รอปรับบิล
--   แสดงรหัสสาร M-0001 เท่านั้น (การเงินไม่เห็นชื่อสาร)
create view public.v_supplier_return_adjustments
with (security_invoker = true)
as
select
  movement.id as stock_movement_id,
  movement.created_at as returned_at,
  movement.quantity,
  movement.note as return_note,
  lot.lot_number,
  material.code as material_code,
  material.stock_unit,
  price.unit_price,
  round(movement.quantity * price.unit_price, 2) as return_value,
  supplier.name as supplier_name,
  purchase_order.document_number as purchase_order_number,
  receipt.document_number as goods_receipt_number,
  expense.id as expense_id,
  expense.document_number as expense_number,
  expense.status as expense_status,
  adjustment.created_at as adjusted_at,
  adjustment.note as adjustment_note,
  coalesce(nullif(adjuster.nickname, ''), adjuster.full_name) as adjusted_by_name
from public.stock_movements as movement
join public.lots as lot on lot.id = movement.lot_id
join public.materials as material on material.id = lot.material_id
join public.purchase_order_items as item on item.id = lot.purchase_order_item_id
join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
join public.goods_receipts as receipt on receipt.id = lot.goods_receipt_id
join public.expenses as expense on expense.goods_receipt_id = lot.goods_receipt_id and expense.status not in ('rejected', 'cancelled')
left join public.purchase_order_item_prices as price on price.purchase_order_item_id = lot.purchase_order_item_id
left join public.supplier_return_adjustments as adjustment on adjustment.stock_movement_id = movement.id
left join public.profiles as adjuster on adjuster.id = adjustment.created_by
where movement.movement_type = 'return_to_supplier' and public.can_see_billing();
comment on view public.v_supplier_return_adjustments is 'คืนของ Supplier ที่บิลซื้อจาก PO ต้องปรับ — adjusted_at ว่าง = รอปรับบิล';

-- แถวส่งออกรายการขาย (1 แถว = 1 รายการในใบวางบิล) ตามแม่แบบ FlowAccount_CashSale_Import_Template.xlsx
--   เลขอ้างอิง = BN · ราคาต่อหน่วยไม่รวม VAT · สินค้า = รหัส SKU + ชื่อ + หน่วยเล็กสุด (ซอง)
--   ข้อมูลลูกค้า/หมายเหตุมาจากใบวางบิล → เหมือนกันทุกแถวของใบเดียวกัน
--   รับเงินครบ = วันที่รับงวดสุดท้าย + ชื่อช่องทาง (ตั้งค่าบัญชี) · ยังไม่ครบ = เว้นว่าง (รอดำเนินการใน FlowAccount)
create view public.v_sales_export_rows
with (security_invoker = true)
as
select
  note.id as billing_note_id,
  note.document_number,
  note.status,
  note.billed_on,
  note.vat_percent,
  note.document_number as reference,
  'ใบส่งของ ' || note.delivery_note_numbers as document_description,
  row_number() over (partition by note.id order by item.delivery_note_number, item.sku_code, item.lot_number) as line_number,
  item.sku_code,
  item.sku_name,
  (select level_row.unit_name from public.sku_packaging_levels as level_row
   where level_row.sku_id = item.sku_id and level_row.level = 1) as unit_name,
  'Lot ' || item.lot_number || ' · ' || item.delivery_note_number as line_description,
  item.base_units as quantity,
  item.unit_price,
  item.amount,
  customer.contact_code as customer_code,
  customer.name as customer_name,
  customer.tax_id,
  coalesce(nullif(btrim(customer.billing_address), ''), customer.address) as billing_address,
  customer.branch_code,
  exists (select 1 from public.flowaccount_contact_exports as exported
          where exported.contact_kind = 'customer' and exported.contact_id = customer.id) as customer_exported,
  case when note.status = 'paid' then note.last_paid_on end as paid_on,
  case when note.status = 'paid' then (
    select case last_payment.payment_method
             when 'transfer' then settings.channel_transfer when 'cash' then settings.channel_cash
             when 'cheque' then settings.channel_cheque else settings.channel_other end
    from public.billing_payments as last_payment, public.accounting_settings as settings
    where last_payment.billing_note_id = note.id and last_payment.voided_at is null
    order by last_payment.paid_on desc, last_payment.created_at desc limit 1) end as payment_channel,
  note.notes,
  trim(concat_ws(' · ', 'ERP ' || note.document_number,
    case when note.withheld_amount > 0 then 'ลูกค้าหัก ณ ที่จ่าย ' || note.withheld_amount || ' บาท' end,
    case when note.status = 'partially_paid' then 'รับแล้วบางส่วน ' || note.received_amount || ' บาท' end)) as internal_note,
  raw_note.flowaccount_export_id,
  export_row.created_at as exported_at
from public.v_billing_notes as note
join public.billing_notes as raw_note on raw_note.id = note.id
join public.v_billing_note_items as item on item.billing_note_id = note.id
join public.customers as customer on customer.id = note.customer_id
left join public.flowaccount_exports as export_row on export_row.id = raw_note.flowaccount_export_id
where note.status <> 'cancelled' and public.can_see_billing();
comment on view public.v_sales_export_rows is 'แถวส่งออกรายการขาย (เอกสารขายเงินสด FlowAccount) — เฉพาะผู้บริหาร/การเงิน';

-- เงินรับ-จ่ายจริง (งวดที่ไม่ยกเลิก) — รายงานรับ-จ่ายรายเดือน
--   in = รับเงินลูกค้าตามใบวางบิล · out = จ่าย Supplier/ค่าใช้จ่าย
create view public.v_cash_movements
with (security_invoker = true)
as
select
  payment.id, 'in'::text as direction, payment.paid_on, payment.amount, payment.withholding_amount,
  payment.payment_method, payment.note, note.id as document_id, note.document_number,
  customer.contact_code as party_code, customer.name as party_name, payment.created_at
from public.billing_payments as payment
join public.billing_notes as note on note.id = payment.billing_note_id
join public.customers as customer on customer.id = note.customer_id
where payment.voided_at is null and public.can_see_billing()
union all
select
  payment.id, 'out', payment.paid_on, payment.amount, 0,
  payment.payment_method, payment.note, expense.id, expense.document_number,
  supplier.contact_code, supplier.name, payment.created_at
from public.expense_payments as payment
join public.expenses as expense on expense.id = payment.expense_id
join public.suppliers as supplier on supplier.id = expense.supplier_id
where payment.voided_at is null and public.can_see_billing();
comment on view public.v_cash_movements is 'เงินรับ (ลูกค้า) และเงินจ่าย (Supplier/ค่าใช้จ่าย) ตามวันที่ — เฉพาะผู้บริหาร/การเงิน';

-- ค่าใช้จ่ายตามหมวดต่อเดือน (ก่อน VAT · ไม่รวมรออนุมัติ/ไม่อนุมัติ/ยกเลิก) — RLS ตาม expenses
create view public.v_expense_category_totals
with (security_invoker = true)
as
select
  date_trunc('month', expense.expense_date)::date as month,
  category.id as category_id,
  category.name as category_name,
  category.account_code,
  sum(line.amount) as amount,
  count(distinct expense.id) as document_count
from public.expenses as expense
join public.expense_lines as line on line.expense_id = expense.id
join public.expense_categories as category on category.id = line.category_id
where expense.status in ('approved', 'partially_paid', 'paid')
group by 1, 2, 3, 4;

-- งวดบัญชี + ชื่อผู้ปิด/ปลดล็อก
create view public.v_accounting_periods
with (security_invoker = true)
as
select
  period.*,
  coalesce(nullif(closer.nickname, ''), closer.full_name) as closed_by_name,
  coalesce(nullif(opener.nickname, ''), opener.full_name) as reopened_by_name
from public.accounting_periods as period
left join public.profiles as closer on closer.id = period.closed_by
left join public.profiles as opener on opener.id = period.reopened_by;

revoke all on public.v_supplier_return_adjustments, public.v_sales_export_rows, public.v_cash_movements,
  public.v_expense_category_totals, public.v_accounting_periods from anon, public;
grant select on public.v_supplier_return_adjustments, public.v_sales_export_rows, public.v_cash_movements,
  public.v_expense_category_totals, public.v_accounting_periods to authenticated;

-- #####################################################################
-- บันทึกว่ารัน migration ไหนไปแล้ว (รูปแบบเดียวกับ Supabase CLI)
-- #####################################################################

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (
  version text primary key,
  statements text[],
  name text
);
insert into supabase_migrations.schema_migrations (version, name) values
  ('202612091000', 'finance_reports_month_close')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612091000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
