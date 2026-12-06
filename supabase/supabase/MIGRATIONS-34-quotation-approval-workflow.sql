-- =====================================================================
-- MIGRATIONS-34 — ขั้นตอนอนุมัติ QT / PI และสิทธิ์ฝ่ายขาย
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql → MIGRATIONS-28-developer-readonly.sql → MIGRATIONS-29-developer-finance-mask.sql → MIGRATIONS-30-direct-role-access.sql → MIGRATIONS-31-employee-credentials.sql → MIGRATIONS-32-commercial-documents-tax-id.sql → MIGRATIONS-33-developer-workflow-access.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → Deploy create-employee แล้วทดสอบโดยใช้บัญชีฝ่ายขายและผู้บริหารคนละบัญชี
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612281000_quotation_approval_workflow.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000', '202612221000', '202612231000', '202612241000', '202612251000', '202612261000', '202612271000')) <> 46 then
    raise exception 'ต้องรัน MIGRATIONS-33-developer-workflow-access.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612281000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612281000_quotation_approval_workflow.sql
-- #####################################################################

-- Sales permissions are scoped to commercial documents and their master data.
insert into public.positions (code, name_th, sort_order)
values ('sales', 'ฝ่ายขาย', 14) on conflict (code) do nothing;

alter policy customers_insert on public.customers with check (public.has_position('executive', 'planner', 'finance', 'chief_accountant', 'sales'));
alter policy customers_update on public.customers
  using (public.has_position('executive', 'planner', 'finance', 'chief_accountant', 'sales'))
  with check (public.has_position('executive', 'planner', 'finance', 'chief_accountant', 'sales'));
alter policy skus_insert on public.skus with check (public.has_position('executive', 'planner', 'sales'));
alter policy skus_update on public.skus
  using (public.has_position('executive', 'planner', 'sales'))
  with check (public.has_position('executive', 'planner', 'sales'));
alter policy sku_packaging_levels_insert on public.sku_packaging_levels with check (public.has_position('executive', 'planner', 'sales'));
alter policy sku_packaging_levels_update on public.sku_packaging_levels
  using (public.has_position('executive', 'planner', 'sales'))
  with check (public.has_position('executive', 'planner', 'sales'));

create policy sales_select on public.quotations for select to authenticated using (public.has_position('sales'));
create policy sales_select on public.quotation_items for select to authenticated using (public.has_position('sales'));

alter table public.quotations add column approval_requested_by uuid references auth.users(id) on delete set null;

-- Recover the actual sender of requests that were pending before this migration.
with last_request as (
  select distinct on (record_id) record_id, changed_by
  from public.audit_log
  where table_name = 'quotations'
    and old_data ->> 'price_approval_status' is distinct from 'pending'
    and new_data ->> 'price_approval_status' = 'pending'
  order by record_id, changed_at desc, id desc
)
update public.quotations as quotation
set approval_requested_by = last_request.changed_by
from last_request join auth.users as sender on sender.id = last_request.changed_by
where quotation.id = last_request.record_id and quotation.price_approval_status = 'pending';

create table public.quotation_decision_alerts (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references auth.users(id) on delete cascade,
  quotation_id uuid not null,
  document_number text not null,
  approved boolean not null,
  decision_note text,
  created_at timestamptz not null default now(),
  dismissed_at timestamptz
);
alter table public.quotation_decision_alerts enable row level security;
revoke all on public.quotation_decision_alerts from public, anon, authenticated;
grant select on public.quotation_decision_alerts to authenticated;
create policy own_quotation_decision_alerts on public.quotation_decision_alerts for select to authenticated
  using (recipient_id = auth.uid() and public.is_active_staff());
create index quotation_decision_alerts_unread
  on public.quotation_decision_alerts (recipient_id, created_at, id) where dismissed_at is null;

create function public.dismiss_quotation_decision_alert(alert_id uuid)
returns void language sql security definer set search_path = ''
as $$
  update public.quotation_decision_alerts set dismissed_at = now()
  where id = alert_id and recipient_id = auth.uid() and public.is_active_staff() and dismissed_at is null;
$$;

create or replace function public.require_quotation_position()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'chief_accountant', 'sales') then
    raise exception 'ส่ง/ยืนยัน/ยกเลิกใบเสนอราคาได้เฉพาะผู้บริหาร หัวหน้าบัญชี หรือฝ่ายขาย' using errcode = 'insufficient_privilege';
  end if;
end;
$$;

create or replace function public.require_quotation_draft_position()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.has_position('executive', 'chief_accountant', 'planner', 'sales') then
    raise exception 'ทำร่างใบเสนอราคาได้เฉพาะผู้บริหาร หัวหน้าบัญชี วางแผน หรือฝ่ายขาย' using errcode = 'insufficient_privilege';
  end if;
end;
$$;

CREATE OR REPLACE FUNCTION public.quotation_item_lines(target_quotation_id uuid)
 RETURNS TABLE(id uuid, quotation_id uuid, sku_id uuid, sku_code text, sku_name text, quantity integer, packaging_level smallint, packaging_unit_name text, base_units integer, requested_delivery_date date, sort_order smallint, notes text, price_missing boolean, unit_price numeric, agreed_unit_price numeric, line_amount numeric, unit_price_per_level numeric, needs_price_approval boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  show_price boolean := public.can_see_billing() or public.has_position('sales');
begin
  -- ชุด 27: อ่านรายการได้ทุกคนที่เปิดใบเสนอราคาได้ (รวมพนักงานบัญชี = ดูอย่างเดียว) · ราคายังซ่อนตาม can_see_billing
  if not (public.can_see_billing() or public.has_position('planner', 'sales')) then
    raise exception 'ดูใบเสนอราคาได้เฉพาะผู้บริหาร บัญชี หรือวางแผน' using errcode = 'insufficient_privilege';
  end if;
  return query
  select item.id, item.quotation_id, item.sku_id, sku.code, sku.name, item.quantity, item.packaging_level,
         level.unit_name, item.base_units, item.requested_delivery_date, item.sort_order, item.notes,
         item.unit_price is null,
         case when show_price then item.unit_price end,
         case when show_price then item.agreed_unit_price end,
         case when show_price then round(item.base_units * item.unit_price, 2) end,
         case when show_price then round(item.unit_price * item.base_units / item.quantity, 4) end,
         case when show_price then (item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price) end
  from public.quotation_items as item
  join public.skus as sku on sku.id = item.sku_id
  left join public.sku_packaging_levels as level on level.sku_id = item.sku_id and level.level = item.packaging_level
  where item.quotation_id = target_quotation_id
  order by item.sort_order;
end;
$$;

create or replace function public.quotation_item_summary(target_quotation_id uuid)
returns table (item_count bigint, missing_price_count bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select count(*), count(*) filter (where item.unit_price is null)
  from public.quotation_items as item
  where item.quotation_id = target_quotation_id
    and (public.can_see_billing() or public.has_position('planner', 'sales'))
$$;

create or replace view public.v_quotations
with (security_invoker = true)
as
select
  quotation.id, quotation.document_number, quotation.customer_id, quotation.quoted_on, quotation.valid_until,
  quotation.requested_delivery_date, quotation.vat_percent, quotation.payment_terms, quotation.notes, quotation.status,
  quotation.price_approval_status, quotation.price_decided_at, quotation.price_decided_by, quotation.price_decision_device,
  quotation.price_decision_note, quotation.sent_at, quotation.sent_by, quotation.confirmed_at, quotation.confirmed_by,
  quotation.confirm_device, quotation.customer_reference, quotation.customer_po_id, quotation.cancel_reason,
  quotation.created_at, quotation.created_by, quotation.updated_at, quotation.updated_by,
  public.quotation_effective_status(quotation.status, quotation.valid_until) as effective_status,
  customer.name as customer_name,
  customer.contact_code as customer_code,
  coalesce(customer.legal_name, customer.name) as customer_legal_name,
  coalesce(customer.billing_address, customer.address) as customer_address,
  customer.tax_id as customer_tax_id,
  customer.branch_name as customer_branch_name,
  customer.contact_name as customer_contact_name,
  customer.phone as customer_phone,
  customer_po.document_number as customer_po_number,
  summary.item_count,
  case when (public.can_see_billing() or public.has_position('sales')) then totals.subtotal end as subtotal,
  case when (public.can_see_billing() or public.has_position('sales')) then round(totals.subtotal * quotation.vat_percent / 100, 2) end as vat_amount,
  case when (public.can_see_billing() or public.has_position('sales')) then totals.subtotal + round(totals.subtotal * quotation.vat_percent / 100, 2) end
    as total_amount,
  case when (public.can_see_billing() or public.has_position('sales')) then totals.below_agreed_count end as below_agreed_count,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(decider.nickname, ''), decider.full_name) as price_decided_by_name,
  summary.missing_price_count
from public.quotations as quotation
join public.customers as customer on customer.id = quotation.customer_id
left join public.customer_purchase_orders as customer_po on customer_po.id = quotation.customer_po_id
left join public.profiles as creator on creator.id = quotation.created_by
left join public.profiles as decider on decider.id = quotation.price_decided_by
cross join lateral (
  select coalesce(round(sum(item.base_units * item.unit_price), 2), 0) as subtotal,
         count(*) filter (where item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price) as below_agreed_count
  from public.quotation_items as item where item.quotation_id = quotation.id
) as totals
cross join lateral public.quotation_item_summary(quotation.id) as summary;

create or replace function public.save_quotation(
  target_quotation_id uuid,
  customer_id uuid,
  valid_until date,
  items jsonb,
  requested_delivery_date date default null,
  vat_percent numeric default 7,
  payment_terms text default null,
  notes text default null
)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  item jsonb;
  position_number integer := 0;
  units_per_level numeric;
  sku_customer uuid;
  can_price boolean := public.can_see_billing() or public.has_position('sales');
  previous_prices jsonb := '{}'::jsonb;
  line_price numeric;
begin
  perform public.require_quotation_draft_position();
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เพิ่มรายการอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.customers where id = save_quotation.customer_id and is_active) then
    raise exception 'เลือกลูกค้า' using errcode = 'check_violation';
  end if;
  if valid_until is null or valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'วันยืนราคาต้องไม่ก่อนวันนี้' using errcode = 'check_violation';
  end if;
  if target_quotation_id is null then
    insert into public.quotations (customer_id, valid_until, requested_delivery_date, vat_percent, payment_terms, notes)
    values (save_quotation.customer_id, save_quotation.valid_until, save_quotation.requested_delivery_date,
            coalesce(save_quotation.vat_percent, 7), nullif(btrim(save_quotation.payment_terms), ''),
            nullif(btrim(save_quotation.notes), ''))
    returning * into saved;
  else
    select * into saved from public.quotations where id = target_quotation_id for update;
    if saved.id is null or saved.status <> 'draft' then
      raise exception 'แก้ได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
    end if;
    if saved.price_approval_status = 'pending' then
      raise exception 'ใบนี้กำลังรอผู้บริหารพิจารณา' using errcode = 'check_violation';
    end if;
    -- วางแผนไม่เห็น/ไม่แก้ VAT และเงื่อนไขชำระ (เป็นเรื่องราคา) → คงค่าเดิม
    update public.quotations
    set customer_id = save_quotation.customer_id, valid_until = save_quotation.valid_until,
        requested_delivery_date = save_quotation.requested_delivery_date,
        vat_percent = case when can_price then coalesce(save_quotation.vat_percent, 7) else saved.vat_percent end,
        payment_terms = case when can_price then nullif(btrim(save_quotation.payment_terms), '') else saved.payment_terms end,
        notes = nullif(btrim(save_quotation.notes), ''),
        -- แก้ราคาหลังอนุมัติ = ต้องอนุมัติใหม่
        approval_requested_by = null, price_approval_status = 'not_required', price_decided_at = null, price_decided_by = null,
        price_decision_device = null, price_decision_note = null
    where id = saved.id
    returning * into saved;
    select coalesce(jsonb_object_agg(old_item.sku_id::text || ':' || old_item.packaging_level, old_item.unit_price), '{}'::jsonb)
    into previous_prices
    from public.quotation_items as old_item
    where old_item.quotation_id = saved.id and old_item.unit_price is not null;
    delete from public.quotation_items where quotation_id = saved.id;
  end if;

  for item in select value from jsonb_array_elements(items) loop
    position_number := position_number + 1;
    select sku.customer_id into sku_customer from public.skus as sku where sku.id = (item ->> 'sku_id')::uuid and sku.is_active;
    if not found then
      raise exception 'รายการที่ %: เลือก SKU', position_number using errcode = 'check_violation';
    end if;
    if coalesce((item ->> 'quantity')::numeric, 0) <= 0 or (item ->> 'quantity')::numeric <> trunc((item ->> 'quantity')::numeric) then
      raise exception 'รายการที่ %: จำนวนต้องเป็นจำนวนเต็มมากกว่า 0', position_number using errcode = 'check_violation';
    end if;
    if can_price then
      if nullif(item ->> 'unit_price', '') is null or (item ->> 'unit_price')::numeric < 0 then
        raise exception 'รายการที่ %: กรอกราคาต่อซอง', position_number using errcode = 'check_violation';
      end if;
      line_price := round((item ->> 'unit_price')::numeric, 4);
    else
      -- วางแผน: ไม่สนใจราคาที่ส่งมา · ใช้ราคาเดิมในใบ (ถ้ามี)
      line_price := (previous_prices ->> ((item ->> 'sku_id') || ':' || coalesce(item ->> 'packaging_level', '1')))::numeric;
    end if;
    units_per_level := public.sku_base_units_per_level((item ->> 'sku_id')::uuid, coalesce((item ->> 'packaging_level')::smallint, 1::smallint));
    if units_per_level is null then
      raise exception 'รายการที่ %: SKU ยังตั้งหน่วยบรรจุไม่ครบชั้นที่เลือก', position_number using errcode = 'check_violation';
    end if;
    insert into public.quotation_items (quotation_id, sku_id, quantity, packaging_level, base_units, unit_price,
                                        agreed_unit_price, requested_delivery_date, sort_order, notes)
    values (saved.id, (item ->> 'sku_id')::uuid, (item ->> 'quantity')::integer,
            coalesce((item ->> 'packaging_level')::smallint, 1::smallint),
            (item ->> 'quantity')::integer * units_per_level, line_price,
            public.sku_agreed_price_per_base_unit((item ->> 'sku_id')::uuid),
            nullif(item ->> 'requested_delivery_date', '')::date, position_number * 10, nullif(btrim(item ->> 'notes'), ''));
  end loop;
  return saved;
end;
$$;

create function public.submit_quotation_for_approval(target_quotation_id uuid)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' then
    raise exception 'ส่งได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'เลยวันยืนราคาแล้ว — แก้วันยืนราคาก่อนส่ง' using errcode = 'check_violation';
  end if;
  if not exists (select 1 from public.quotation_items where quotation_id = saved.id)
    or exists (select 1 from public.quotation_items where quotation_id = saved.id and unit_price is null) then
    raise exception 'ยังมีรายการที่ไม่มีราคา — กด "แก้ไข" ใส่ราคาให้ครบก่อนส่ง' using errcode = 'check_violation';
  end if;
  if saved.price_approval_status <> 'not_required' then
    raise exception 'ส่งอนุมัติได้เฉพาะฉบับร่างใหม่หรือฉบับที่บันทึกแก้ไขแล้ว' using errcode = 'check_violation';
  end if;
  update public.quotations
  set price_approval_status = 'pending', approval_requested_by = auth.uid()
  where id = saved.id returning * into saved;
  perform public.enqueue_notification('quotation_price_approval', saved.document_number,
    '#/quotations/' || saved.id, 'ใบเสนอราคารอผู้บริหารอนุมัติ');
  return saved;
end;
$$;

create or replace function public.send_quotation(target_quotation_id uuid, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' then
    raise exception 'ส่งได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'เลยวันยืนราคาแล้ว — แก้วันยืนราคาก่อนส่ง' using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.quotation_items where quotation_id = saved.id and unit_price is null) then
    raise exception 'ยังมีรายการที่ไม่มีราคา — กด "แก้ไข" ใส่ราคาให้ครบก่อนส่ง' using errcode = 'check_violation';
  end if;
  if saved.price_approval_status <> 'approved' then
    raise exception 'ใบเสนอราคาต้องผ่านผู้บริหารอนุมัติก่อนส่งลูกค้า' using errcode = 'check_violation';
  end if;
  update public.quotations set status = 'sent', sent_at = now(), sent_by = auth.uid()
  where id = saved.id returning * into saved;
  return saved;
end;
$$;

create or replace function public.decide_quotation_price(target_quotation_id uuid, approve boolean, note text default null, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  clean_note text := nullif(btrim(note), '');
begin
  if not public.has_position('executive') then
    raise exception 'อนุมัติใบเสนอราคาได้เฉพาะผู้บริหารหรือผู้ดูแลระบบ' using errcode = 'insufficient_privilege';
  end if;
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' or saved.price_approval_status <> 'pending' then
    raise exception 'ใบนี้ไม่ได้รออนุมัติ' using errcode = 'check_violation';
  end if;
  if approve is null then
    raise exception 'เลือกผลการพิจารณา' using errcode = 'invalid_parameter_value';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  update public.quotations
  set price_approval_status = case when approve then 'approved' else 'rejected' end,
      price_decided_at = now(), price_decided_by = auth.uid(),
      price_decision_device = left(nullif(btrim(device), ''), 300), price_decision_note = clean_note
  where id = saved.id
  returning * into saved;
  if saved.approval_requested_by is not null then
    insert into public.quotation_decision_alerts (recipient_id, quotation_id, document_number, approved, decision_note)
    values (saved.approval_requested_by, saved.id, saved.document_number, approve, clean_note);
  end if;
  return saved;
end;
$$;

create function public.delete_quotation_draft(target_quotation_id uuid)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  saved public.quotations;
begin
  if public.real_position_code() is distinct from 'developer' then
    raise exception 'ลบร่างได้เฉพาะผู้ดูแลระบบ' using errcode = 'insufficient_privilege';
  end if;
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' or saved.price_approval_status in ('pending', 'approved') then
    raise exception 'ลบได้เฉพาะร่างที่ไม่มีคำขออนุมัติค้างอยู่และยังไม่ผ่านอนุมัติ' using errcode = 'check_violation';
  end if;
  delete from public.quotation_items where quotation_id = saved.id;
  delete from public.quotations where id = saved.id;
end;
$$;

revoke all on function public.dismiss_quotation_decision_alert(uuid), public.submit_quotation_for_approval(uuid),
  public.delete_quotation_draft(uuid) from public, anon;
grant execute on function public.dismiss_quotation_decision_alert(uuid), public.submit_quotation_for_approval(uuid),
  public.delete_quotation_draft(uuid) to authenticated;

create or replace function public.update_employee_access(
  target_user_id uuid,
  employee_full_name text,
  employee_nickname text,
  employee_phone text,
  employee_position text,
  employee_active boolean
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  employee public.profiles%rowtype;
begin
  perform pg_advisory_xact_lock(2210, 34);
  if public.real_position_code() is distinct from 'developer' then
    raise exception 'เฉพาะผู้พัฒนาระบบจึงจะจัดการสิทธิ์ได้' using errcode = 'insufficient_privilege';
  end if;

  if nullif(btrim(employee_full_name), '') is null or employee_active is null then
    raise exception 'กรุณากรอกชื่อพนักงานและระบุสถานะบัญชี' using errcode = 'invalid_parameter_value';
  end if;

  select * into strict employee
  from public.profiles
  where id = target_user_id
  for update;

  if employee.id = auth.uid()
     and (employee.position_code is distinct from employee_position
          or employee.is_active is distinct from employee_active) then
    raise exception 'เปลี่ยนตำแหน่งหรือปิดบัญชีของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;

  perform set_config('erp.employee_access_change', 'on', true);
  update public.profiles
  set full_name = btrim(employee_full_name),
      nickname = nullif(btrim(employee_nickname), ''),
      phone = nullif(btrim(employee_phone), ''),
      position_code = employee_position,
      is_active = employee_active
  where id = employee.id;
  perform set_config('erp.employee_access_change', 'off', true);

  return employee.id;
end;
$$;

create or replace function public.create_profile_for_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  initial_position text := new.raw_app_meta_data ->> 'erp_initial_position';
  creator uuid;
begin
  if initial_position is not null then
    creator := (new.raw_app_meta_data ->> 'erp_created_by')::uuid;
    if not exists (
      select 1 from public.profiles
      where id = creator and is_active and position_code = 'developer' and not must_change_password
      for share
    ) then
      raise exception 'บัญชีผู้สร้างไม่มีสิทธิ์กำหนดตำแหน่งนี้' using errcode = 'insufficient_privilege';
    end if;
  end if;

  insert into public.profiles (id, full_name, position_code, must_change_password, created_by)
  values (
    new.id, coalesce(nullif(btrim(new.raw_user_meta_data ->> 'full_name'), ''), new.email, 'ผู้ใช้ใหม่'),
    initial_position, initial_position is not null, creator
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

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
  ('202612281000', 'quotation_approval_workflow')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612281000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
