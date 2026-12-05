-- =====================================================================
-- MIGRATIONS-26 — ชุดที่ 26: เงื่อนไขชำระต่อ PO (มัดจำ · งวดก่อนส่ง · เครดิต) · ใบแจ้งหนี้ IV · ใบเสร็จ RC · ใบวางบิลรวมใบแจ้งหนี้ · ยอดค้าง · FlowAccount อ้าง IV + วางแผนไม่เห็นราคา QT · ผู้บริหารเปิดงาน R&D กลับ
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → การเงิน: ใบวางบิล/รับเงิน → แท็บ "รอออกใบแจ้งหนี้" · ตั้งค่า → บัญชี (มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต)
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612201000_invoices_receipts_deposits.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000')) <> 38 then
    raise exception 'ต้องรัน MIGRATIONS-25-rd-projects.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612201000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612201000_invoices_receipts_deposits.sql
-- #####################################################################

-- =====================================================================
-- Migration 39 (ชุด 26): มัดจำ/งวดชำระ + ใบแจ้งหนี้ IV / ใบเสร็จรับเงิน RC แยกฉบับ + คำตอบ PR #32
--   ก) คำตอบ PR #32
--     1) วางแผนทำร่างใบเสนอราคาได้ "จำนวน/กำหนดส่ง" อย่างเดียว — ไม่เห็นราคาใด ๆ (ตารางรายการ/ราคาตกลง/ยอดรวม)
--        การเงิน/ผู้บริหารใส่ราคาแล้วส่ง · ส่งไม่ได้ถ้ายังมีรายการไม่มีราคา
--     3) ผู้บริหารเปิดงาน R&D ที่ปิดแล้วกลับได้ (ต้องมีเหตุผล · เก็บประวัติ rd_project_reopenings + audit)
--   ข) เงื่อนไขชำระต่อ PO ลูกค้า (customer_po_payment_terms) — ค่าเริ่มต้นจากลูกค้า (customer_finance_terms)
--        มัดจำ % ตอนสั่ง · งวดก่อนส่ง % · ส่วนที่เหลือเครดิต N วันหลังออกใบแจ้งหนี้
--   ค) ใบแจ้งหนี้ IV-2026-0001 (invoices) แยกจากใบวางบิล
--        - ตามงวด: มัดจำ / งวดก่อนส่ง (ยอด = ยอด PO ก่อน VAT × %)
--        - ตามใบส่งของ: ราคาจาก PO ลูกค้า · หักมัดจำ/งวดที่ออกใบแจ้งหนี้แล้วตามสัดส่วน (ใบสุดท้ายหักส่วนที่เหลือทั้งหมด)
--          ตัวอย่าง: PO 100,000 · มัดจำ 30% (30,000) + ก่อนส่ง 20% (20,000) → ส่งครึ่งแรก 50,000 หัก 25,000 เหลือ 25,000
--   ง) ใบเสร็จรับเงิน RC-2026-0001 (receipts) ตอนรับเงิน — ตัดได้หลายใบแจ้งหนี้ · ไม่ใช่เอกสารภาษี
--   จ) ใบวางบิล (BN) แบบใหม่ = รวมหลายใบแจ้งหนี้ (billing_note_invoices) · ใบวางบิลเดิมจากใบส่งของยังดู/รับเงินได้ตามเดิม
--   ฉ) ยอดค้างต่อ PO / ลูกค้า (v_customer_po_balances · v_customer_balances) — คำนวณจากใบแจ้งหนี้ + ใบเสร็จเสมอ
--   ช) มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต (การ์ด · ตั้งค่าเปิด/ปิด accounting_settings.deposit_hold_enabled)
--   ซ) ไฟล์ส่งออก FlowAccount รายการขาย: เลขอ้างอิง = ใบแจ้งหนี้ IV (ใบวางบิลเดิมที่ยังไม่ส่งออก ใช้ BN เหมือนเดิม)
-- ถอยกลับ: supabase/rollbacks/202612201000_invoices_receipts_deposits.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ก-1) ใบเสนอราคา: วางแผนไม่เห็นราคา (คำตอบ PR #32 ข้อ 1)
-- ---------------------------------------------------------------------
-- ร่างของวางแผนยังไม่มีราคา → ราคาว่างได้ระหว่างเป็นร่าง (ส่งไม่ได้จนกว่าจะใส่ครบ)
alter table public.quotation_items alter column unit_price drop not null;

-- ตารางรายการ (มีราคา) = ผู้บริหาร/การเงินเท่านั้น · วางแผนอ่านรายการผ่าน quotation_item_lines() ที่ไม่มีราคา
drop policy quotation_items_select on public.quotation_items;
create policy quotation_items_select on public.quotation_items for select to authenticated
  using (public.can_see_billing());

-- รายการในใบ (ใช้ได้ทุกตำแหน่งที่ทำร่างได้) · ตำแหน่งที่ไม่เห็นราคา → คอลัมน์ราคาเป็น null ทั้งหมด
create function public.quotation_item_lines(target_quotation_id uuid)
returns table (
  id uuid, quotation_id uuid, sku_id uuid, sku_code text, sku_name text, quantity integer, packaging_level smallint,
  packaging_unit_name text, base_units integer, requested_delivery_date date, sort_order smallint, notes text,
  price_missing boolean, unit_price numeric, agreed_unit_price numeric, line_amount numeric, unit_price_per_level numeric,
  needs_price_approval boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  show_price boolean := public.can_see_billing();
begin
  perform public.require_quotation_draft_position();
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

-- จำนวนรายการ/รายการที่ยังไม่มีราคา (ไม่มียอดเงิน — ใช้ในรายการใบเสนอราคาของวางแผน + การ์ด "รอใส่ราคา")
create function public.quotation_item_summary(target_quotation_id uuid)
returns table (item_count bigint, missing_price_count bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select count(*), count(*) filter (where item.unit_price is null)
  from public.quotation_items as item
  where item.quotation_id = target_quotation_id
    and (public.can_see_billing() or public.has_position('planner'))
$$;

-- หัวใบ: ยอดเงินแสดงเฉพาะผู้บริหาร/การเงิน (วางแผนเห็น null) · เพิ่ม missing_price_count ท้าย view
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
  case when public.can_see_billing() then totals.subtotal end as subtotal,
  case when public.can_see_billing() then round(totals.subtotal * quotation.vat_percent / 100, 2) end as vat_amount,
  case when public.can_see_billing() then totals.subtotal + round(totals.subtotal * quotation.vat_percent / 100, 2) end
    as total_amount,
  case when public.can_see_billing() then totals.below_agreed_count end as below_agreed_count,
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

-- บันทึกร่าง: วางแผน → ไม่รับราคา (ราคาเดิมของ SKU/หน่วยเดียวกันในใบคงไว้ · รายการใหม่ราคาว่าง)
--             ผู้บริหาร/การเงิน → ต้องกรอกราคาทุกรายการ (เหมือนเดิม)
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
  can_price boolean := public.can_see_billing();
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
    -- วางแผนไม่เห็น/ไม่แก้ VAT และเงื่อนไขชำระ (เป็นเรื่องราคา) → คงค่าเดิม
    update public.quotations
    set customer_id = save_quotation.customer_id, valid_until = save_quotation.valid_until,
        requested_delivery_date = save_quotation.requested_delivery_date,
        vat_percent = case when can_price then coalesce(save_quotation.vat_percent, 7) else saved.vat_percent end,
        payment_terms = case when can_price then nullif(btrim(save_quotation.payment_terms), '') else saved.payment_terms end,
        notes = nullif(btrim(save_quotation.notes), ''),
        -- แก้ราคาหลังอนุมัติ = ต้องอนุมัติใหม่
        price_approval_status = 'not_required', price_decided_at = null, price_decided_by = null,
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

-- ส่ง: ต้องมีราคาครบทุกรายการก่อน (ร่างจากวางแผน → การเงิน/ผู้บริหารใส่ราคา)
create or replace function public.send_quotation(target_quotation_id uuid, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  needs_approval boolean;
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
  select exists (
    select 1 from public.quotation_items as item
    where item.quotation_id = saved.id and (item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price)
  ) into needs_approval;
  if needs_approval and saved.price_approval_status <> 'approved' then
    if public.has_position('executive') then
      update public.quotations
      set price_approval_status = 'approved', price_decided_at = now(), price_decided_by = auth.uid(),
          price_decision_device = left(nullif(btrim(device), ''), 300), price_decision_note = 'ผู้บริหารส่งเอง'
      where id = saved.id;
    else
      update public.quotations set price_approval_status = 'pending' where id = saved.id returning * into saved;
      perform public.enqueue_notification('quotation_price_approval', saved.document_number, '#/quotations/' || saved.id,
        'ใบเสนอราคารออนุมัติราคา · ' || (select name from public.customers where id = saved.customer_id));
      return saved;
    end if;
  end if;
  update public.quotations
  set status = 'sent', sent_at = now(), sent_by = auth.uid(),
      price_approval_status = case when needs_approval then 'approved' else 'not_required' end
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;

-- ราคาตกลง SKU = ราคา → ผู้บริหาร/การเงินเท่านั้น (วางแผนไม่เห็นราคา)
create or replace function public.quotation_sku_prices()
returns table (sku_id uuid, agreed_unit_price numeric)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.require_quotation_position();
  return query
  select sku.id, public.sku_agreed_price_per_base_unit(sku.id) from public.skus as sku where sku.is_active;
end;
$$;

-- ---------------------------------------------------------------------
-- ก-3) R&D: ผู้บริหารเปิดงานที่ปิดแล้วกลับได้ (คำตอบ PR #32 ข้อ 3)
-- ---------------------------------------------------------------------
create table public.rd_project_reopenings (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.rd_projects (id),
  previous_closed_reason text not null,             -- เหตุผลตอนปิด (ก่อนเปิดกลับ)
  reason text not null check (btrim(reason) <> ''), -- เหตุผลที่เปิดกลับ
  reopened_status text not null,                    -- สถานะหลังเปิดกลับ
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.rd_project_reopenings is 'ประวัติผู้บริหารเปิดงาน R&D ที่ปิดแล้วกลับ (เหตุผล ผู้ทำ เวลา อุปกรณ์)';
create index rd_project_reopenings_project_idx on public.rd_project_reopenings (project_id);
alter table public.rd_project_reopenings enable row level security;
create policy rd_project_reopenings_select on public.rd_project_reopenings for select to authenticated
  using (public.can_see_rd());
create trigger rd_project_reopenings_set_audit_columns before insert or update on public.rd_project_reopenings
  for each row execute function public.set_audit_columns();
create trigger rd_project_reopenings_write_audit_log after insert or update or delete on public.rd_project_reopenings
  for each row execute function public.write_audit_log();
revoke all on public.rd_project_reopenings from anon;
revoke insert, update, delete on public.rd_project_reopenings from authenticated;

-- เปิดกลับ → สถานะเดิมโดยประมาณ: อนุมัติสูตรแล้ว = ลูกค้าอนุมัติ · มีรอบทดลอง = ทดลอง · ยังไม่มี = กำลังทำ
create function public.reopen_rd_project(target_project_id uuid, reason text, device text default null)
returns public.rd_projects
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.rd_projects;
  next_status text;
begin
  if not public.has_position('executive') then
    raise exception 'เปิดงานที่ปิดแล้วกลับได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลที่เปิดงานกลับ' using errcode = 'check_violation';
  end if;
  select * into saved from public.rd_projects where id = target_project_id for update;
  if saved.id is null or saved.status <> 'closed' then
    raise exception 'เปิดกลับได้เฉพาะงานที่ปิดแล้ว' using errcode = 'check_violation';
  end if;
  next_status := case
    when saved.approved_trial_id is not null and saved.bom_id is not null then 'customer_approved'
    when exists (select 1 from public.rd_trials where project_id = saved.id) then 'trial'
    else 'in_progress' end;
  insert into public.rd_project_reopenings (project_id, previous_closed_reason, reason, reopened_status, device)
  values (saved.id, saved.closed_reason, btrim(reason), next_status, left(nullif(btrim(device), ''), 300));
  update public.rd_projects set status = next_status, closed_reason = null where id = saved.id returning * into saved;
  return saved;
end;
$$;
revoke all on function public.reopen_rd_project(uuid, text, text) from public, anon;
grant execute on function public.reopen_rd_project(uuid, text, text) to authenticated;
revoke all on function public.quotation_item_lines(uuid), public.quotation_item_summary(uuid) from public, anon;
grant execute on function public.quotation_item_lines(uuid), public.quotation_item_summary(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- ข) เงื่อนไขชำระ: ลูกค้า (ค่าเริ่มต้น) → PO ลูกค้า
-- ---------------------------------------------------------------------
insert into public.document_types (code, name_th, prefix) values
  ('invoice', 'ใบแจ้งหนี้', 'IV'),
  ('receipt', 'ใบเสร็จรับเงิน', 'RC')
on conflict (code) do nothing;

-- งวดก่อนส่ง % ของลูกค้า (ค่าเริ่มต้น 0) · มัดจำ + ก่อนส่ง ≤ 100%
alter table public.customer_finance_terms
  add column pre_delivery_percent numeric(5,2) not null default 0 check (pre_delivery_percent between 0 and 100);
alter table public.customer_finance_terms
  add constraint customer_finance_terms_advance_total_check check (deposit_percent + pre_delivery_percent <= 100);

-- ตั้งค่า: มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต (เปิดเป็นค่าเริ่มต้น · การเงิน/ผู้บริหารปิดได้ที่ ตั้งค่า → บัญชี)
alter table public.accounting_settings add column deposit_hold_enabled boolean not null default true;

create table public.customer_po_payment_terms (
  id uuid primary key default gen_random_uuid(),
  customer_po_id uuid not null unique references public.customer_purchase_orders (id),
  deposit_percent numeric(5,2) not null default 0 check (deposit_percent between 0 and 100),       -- มัดจำตอนสั่ง
  pre_delivery_percent numeric(5,2) not null default 0 check (pre_delivery_percent between 0 and 100), -- งวดก่อนส่ง
  credit_days integer not null default 0 check (credit_days >= 0),                                  -- ส่วนที่เหลือ: เครดิตหลังออกใบแจ้งหนี้
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (deposit_percent + pre_delivery_percent <= 100)
);
comment on table public.customer_po_payment_terms is
  'เงื่อนไขชำระต่อ PO ลูกค้า (มัดจำ % · งวดก่อนส่ง % · เครดิตวัน) — ค่าเริ่มต้นจากลูกค้า · เห็นเฉพาะผู้บริหาร/การเงิน';
alter table public.customer_po_payment_terms enable row level security;
create policy customer_po_payment_terms_select on public.customer_po_payment_terms for select to authenticated
  using (public.can_see_billing());
create trigger customer_po_payment_terms_set_audit_columns before insert or update on public.customer_po_payment_terms
  for each row execute function public.set_audit_columns();
create trigger customer_po_payment_terms_write_audit_log after insert or update or delete on public.customer_po_payment_terms
  for each row execute function public.write_audit_log();

-- PO ใหม่ → ใส่เงื่อนไขจากลูกค้าให้อัตโนมัติ (คนสร้าง PO = วางแผน ไม่ต้องเห็นเงื่อนไข)
create function public.customer_po_default_payment_terms()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.customer_po_payment_terms (customer_po_id, deposit_percent, pre_delivery_percent, credit_days, created_by)
  select new.id, coalesce(terms.deposit_percent, 0), coalesce(terms.pre_delivery_percent, 0), coalesce(terms.credit_days, 0),
         auth.uid()
  from (select 1) as one
  left join public.customer_finance_terms as terms on terms.customer_id = new.customer_id
  on conflict (customer_po_id) do nothing;
  return null;
end;
$$;
revoke all on function public.customer_po_default_payment_terms() from public, anon, authenticated;
create trigger customer_purchase_orders_default_payment_terms after insert on public.customer_purchase_orders
  for each row execute function public.customer_po_default_payment_terms();

-- PO ที่มีอยู่แล้ว: ไม่มีมัดจำ/งวดก่อนส่ง (ไม่ให้งานที่กำลังผลิตติดการ์ด "มัดจำยังไม่เข้า") · เครดิตตามลูกค้า
insert into public.customer_po_payment_terms (customer_po_id, deposit_percent, pre_delivery_percent, credit_days, notes)
select po.id, 0, 0, coalesce(terms.credit_days, 0), 'PO ก่อนมีระบบมัดจำ (ชุด 26)'
from public.customer_purchase_orders as po
left join public.customer_finance_terms as terms on terms.customer_id = po.customer_id
on conflict (customer_po_id) do nothing;

-- ---------------------------------------------------------------------
-- ค) ใบแจ้งหนี้ IV
-- ---------------------------------------------------------------------
create table public.invoices (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,                                -- IV-2026-0001
  customer_id uuid not null references public.customers (id),
  customer_po_id uuid references public.customer_purchase_orders (id), -- งวด = PO เดียวเสมอ · ตามใบส่งของ = ถ้ามาจาก PO เดียว
  invoice_type text not null check (invoice_type in ('deposit', 'pre_delivery', 'delivery')),
  invoiced_on date not null default (now() at time zone 'Asia/Bangkok')::date,
  credit_days integer not null default 0 check (credit_days >= 0),
  due_date date not null,
  vat_percent numeric(5,2) not null check (vat_percent in (0, 7)),
  goods_amount numeric(14,2) not null default 0 check (goods_amount >= 0),         -- ค่าสินค้า / ยอดงวด (ก่อนหัก)
  advance_deduction numeric(14,2) not null default 0 check (advance_deduction >= 0), -- หักมัดจำ/งวดรับล่วงหน้า
  subtotal numeric(14,2) not null default 0,                                        -- ก่อน VAT = ค่าสินค้า − หัก
  vat_amount numeric(14,2) not null default 0,
  total_amount numeric(14,2) not null default 0,
  status text not null default 'issued' check (status in ('issued', 'partially_paid', 'paid', 'cancelled')),
  paid_on date,
  notes text,
  cancel_reason text,
  cancelled_at timestamptz,
  cancelled_by uuid,
  flowaccount_export_id uuid references public.flowaccount_exports (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null),
  check (invoice_type = 'delivery' or customer_po_id is not null),
  check (due_date >= invoiced_on),
  check (advance_deduction <= goods_amount)
);
comment on table public.invoices is
  'ใบแจ้งหนี้ IV (มัดจำ / งวดก่อนส่ง / ตามใบส่งของ) — เอกสารทางการค้า ไม่ใช่ใบกำกับภาษี · ยอดรับคำนวณจาก receipt_allocations';
create index invoices_customer_idx on public.invoices (customer_id, status);
create index invoices_po_idx on public.invoices (customer_po_id);
-- งวดมัดจำ/ก่อนส่ง ออกได้ PO ละ 1 ใบ (ยกเลิกแล้วออกใหม่ได้)
create unique index invoices_one_advance_per_po on public.invoices (customer_po_id, invoice_type)
  where invoice_type in ('deposit', 'pre_delivery') and status <> 'cancelled';

create table public.invoice_items (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices (id),
  line_type text not null check (line_type in ('installment', 'delivery')),
  description text not null,
  delivery_note_item_id uuid references public.delivery_note_items (id),
  delivery_note_id uuid references public.delivery_notes (id),
  customer_po_id uuid references public.customer_purchase_orders (id),
  sku_id uuid references public.skus (id),
  base_units integer,
  unit_price numeric(14,4),
  amount numeric(14,2) not null check (amount >= 0),
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (line_type = 'installment'
         or (delivery_note_item_id is not null and delivery_note_id is not null and sku_id is not null
             and base_units > 0 and unit_price >= 0))
);
create index invoice_items_invoice_idx on public.invoice_items (invoice_id);
create index invoice_items_delivery_item_idx on public.invoice_items (delivery_note_item_id);
create index invoice_items_delivery_note_idx on public.invoice_items (delivery_note_id);

-- หักมัดจำ/งวดรับล่วงหน้า ต่อ PO (แถวต่อ PO ต่อใบแจ้งหนี้)
create table public.invoice_advance_deductions (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices (id),
  customer_po_id uuid not null references public.customer_purchase_orders (id),
  amount numeric(14,2) not null check (amount > 0),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (invoice_id, customer_po_id)
);
create index invoice_advance_deductions_po_idx on public.invoice_advance_deductions (customer_po_id);

-- ---------------------------------------------------------------------
-- ง) ใบเสร็จรับเงิน RC (ตัดได้หลายใบแจ้งหนี้ของลูกค้าเดียวกัน)
-- ---------------------------------------------------------------------
create table public.receipts (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,                       -- RC-2026-0001
  customer_id uuid not null references public.customers (id),
  received_on date not null,
  payment_method text not null check (payment_method in ('transfer', 'cash', 'cheque', 'other')),
  amount numeric(14,2) not null check (amount >= 0),          -- เงินที่ได้รับจริง
  withholding_amount numeric(14,2) not null default 0 check (withholding_amount >= 0), -- ลูกค้าหัก ณ ที่จ่าย
  note text,
  device text,
  voided_at timestamptz,
  voided_by uuid,
  void_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (amount + withholding_amount > 0),
  check (voided_at is null or nullif(btrim(void_reason), '') is not null)
);
comment on table public.receipts is 'ใบเสร็จรับเงิน RC — ออกเมื่อรับเงิน (ไม่ใช่เอกสารภาษี) · ยกเลิกได้ (เหตุผล ไม่ลบ)';
create index receipts_customer_idx on public.receipts (customer_id, received_on);

create table public.receipt_allocations (
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references public.receipts (id),
  invoice_id uuid not null references public.invoices (id),
  amount numeric(14,2) not null check (amount >= 0),
  withholding_amount numeric(14,2) not null default 0 check (withholding_amount >= 0),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (amount + withholding_amount > 0),
  unique (receipt_id, invoice_id)
);
create index receipt_allocations_invoice_idx on public.receipt_allocations (invoice_id);

-- ---------------------------------------------------------------------
-- จ) ใบวางบิลแบบใหม่ = รวมหลายใบแจ้งหนี้
-- ---------------------------------------------------------------------
create table public.billing_note_invoices (
  id uuid primary key default gen_random_uuid(),
  billing_note_id uuid not null references public.billing_notes (id),
  invoice_id uuid not null references public.invoices (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (billing_note_id, invoice_id)
);
create index billing_note_invoices_invoice_idx on public.billing_note_invoices (invoice_id);

-- ---------------------------------------------------------------------
-- RLS + trigger (เห็นเฉพาะผู้บริหาร/การเงิน · เขียนผ่านฟังก์ชันเท่านั้น)
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array['invoices', 'invoice_items', 'invoice_advance_deductions', 'receipts',
                                    'receipt_allocations', 'billing_note_invoices', 'customer_po_payment_terms'] loop
    if table_name <> 'customer_po_payment_terms' then
      execute format('alter table public.%I enable row level security', table_name);
      execute format('create policy %I on public.%I for select to authenticated using (public.can_see_billing())',
                     table_name || '_select', table_name);
      execute format('create trigger %I before insert or update on public.%I for each row execute function public.set_audit_columns()',
                     table_name || '_set_audit_columns', table_name);
      execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.write_audit_log()',
                     table_name || '_write_audit_log', table_name);
    end if;
    execute format('revoke all on public.%I from anon', table_name);
    execute format('revoke insert, update, delete on public.%I from authenticated', table_name);
  end loop;
end;
$$;
create trigger invoices_assign_number before insert or update on public.invoices
  for each row execute function public.assign_document_number('invoice');
create trigger receipts_assign_number before insert or update on public.receipts
  for each row execute function public.assign_document_number('receipt');

-- ล็อกเดือนที่ปิดแล้ว (เหมือนใบวางบิล/งวดรับเงิน)
create function public.lock_closed_month_invoices()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if public.is_month_locked(new.invoiced_on) then perform public.raise_month_locked(new.invoiced_on); end if;
    return new;
  end if;
  -- ส่งออก FlowAccount แล้ว → ยกเลิกไม่ได้ (สำนักงานบัญชีออกใบกำกับไปแล้ว)
  if new.status = 'cancelled' and old.status <> 'cancelled' and old.flowaccount_export_id is not null then
    raise exception 'ส่งออก FlowAccount ไปแล้ว — ให้สำนักงานบัญชียกเลิก/ออกใบลดหนี้ใน FlowAccount' using errcode = 'check_violation';
  end if;
  if (row(new.invoiced_on, new.customer_id, new.vat_percent, new.goods_amount, new.advance_deduction, new.subtotal,
          new.vat_amount, new.total_amount, new.credit_days, new.due_date, new.notes)
      is distinct from
      row(old.invoiced_on, old.customer_id, old.vat_percent, old.goods_amount, old.advance_deduction, old.subtotal,
          old.vat_amount, old.total_amount, old.credit_days, old.due_date, old.notes))
     or (new.status = 'cancelled' and old.status <> 'cancelled') then
    if public.is_month_locked(old.invoiced_on) then perform public.raise_month_locked(old.invoiced_on); end if;
    if public.is_month_locked(new.invoiced_on) then perform public.raise_month_locked(new.invoiced_on); end if;
  end if;
  return new;
end;
$$;
create trigger invoices_lock_closed_month before insert or update on public.invoices
  for each row execute function public.lock_closed_month_invoices();

create function public.lock_closed_month_receipts()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.is_month_locked(new.received_on) then perform public.raise_month_locked(new.received_on); end if;
  if tg_op = 'UPDATE' and public.is_month_locked(old.received_on) then perform public.raise_month_locked(old.received_on); end if;
  return new;
end;
$$;
create trigger receipts_lock_closed_month before insert or update on public.receipts
  for each row execute function public.lock_closed_month_receipts();

-- ---------------------------------------------------------------------
-- ฟังก์ชันช่วย (ไม่ให้เรียกตรงจากแอป)
-- ---------------------------------------------------------------------
-- ยอด PO ก่อน VAT = Σ จำนวน (ซอง) × ราคาต่อซอง · null ถ้ายังมีรายการไม่มีราคา
--   ตัวอย่าง: 20,000 ซอง × 5.00 = 100,000
create function public.customer_po_order_subtotal(target_po_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select case when count(*) = count(price.unit_price) and count(*) > 0
              then round(sum(item.ordered_base_units * price.unit_price), 2) end
  from public.customer_po_items as item
  left join public.customer_po_item_prices as price on price.customer_po_item_id = item.id
  where item.customer_po_id = target_po_id
$$;

-- ยอดรับแล้ว (เงิน + หัก ณ ที่จ่าย) ของใบแจ้งหนี้ จากใบเสร็จที่ไม่ยกเลิก
create function public.invoice_settled_amount(target_invoice_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(allocation.amount + allocation.withholding_amount), 0)
  from public.receipt_allocations as allocation
  join public.receipts as receipt on receipt.id = allocation.receipt_id and receipt.voided_at is null
  where allocation.invoice_id = target_invoice_id
$$;

-- ยอดงวดรับล่วงหน้า (มัดจำ + ก่อนส่ง ก่อน VAT) ที่ออกใบแจ้งหนี้แล้ว และที่หักไปแล้ว ของ PO
create function public.customer_po_advance_balance(target_po_id uuid, excluded_invoice_id uuid default null)
returns table (advance_invoiced numeric, advance_deducted numeric)
language sql
stable
security definer
set search_path = ''
as $$
  select
    coalesce((select sum(invoice.goods_amount) from public.invoices as invoice
              where invoice.customer_po_id = target_po_id and invoice.invoice_type in ('deposit', 'pre_delivery')
                and invoice.status <> 'cancelled'), 0),
    coalesce((select sum(deduction.amount) from public.invoice_advance_deductions as deduction
              join public.invoices as invoice on invoice.id = deduction.invoice_id and invoice.status <> 'cancelled'
              where deduction.customer_po_id = target_po_id
                and deduction.invoice_id is distinct from excluded_invoice_id), 0)
$$;

-- ---------------------------------------------------------------------
-- เงื่อนไขชำระต่อ PO (ผู้บริหาร/การเงิน)
-- ---------------------------------------------------------------------
create function public.set_customer_po_payment_terms(
  target_po_id uuid,
  deposit_percent numeric,
  pre_delivery_percent numeric,
  credit_days integer,
  notes text default null
)
returns public.customer_po_payment_terms
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.customer_po_payment_terms;
begin
  perform public.require_billing_position();
  if not exists (select 1 from public.customer_purchase_orders where id = target_po_id and status <> 'cancelled') then
    raise exception 'ไม่พบ PO ลูกค้า หรือยกเลิกแล้ว' using errcode = 'check_violation';
  end if;
  if coalesce(deposit_percent, -1) not between 0 and 100 or coalesce(pre_delivery_percent, -1) not between 0 and 100
     or deposit_percent + pre_delivery_percent > 100 then
    raise exception 'มัดจำ + งวดก่อนส่ง ต้องอยู่ระหว่าง 0–100%%' using errcode = 'check_violation';
  end if;
  if coalesce(credit_days, -1) < 0 then
    raise exception 'เครดิตต้องไม่ติดลบ' using errcode = 'check_violation';
  end if;
  insert into public.customer_po_payment_terms (customer_po_id, deposit_percent, pre_delivery_percent, credit_days, notes)
  values (target_po_id, set_customer_po_payment_terms.deposit_percent, set_customer_po_payment_terms.pre_delivery_percent,
          set_customer_po_payment_terms.credit_days, nullif(btrim(set_customer_po_payment_terms.notes), ''))
  on conflict (customer_po_id) do update
    set deposit_percent = excluded.deposit_percent, pre_delivery_percent = excluded.pre_delivery_percent,
        credit_days = excluded.credit_days, notes = excluded.notes
  returning * into saved;
  return saved;
end;
$$;

-- ---------------------------------------------------------------------
-- สถานะใบแจ้งหนี้ (เรียกหลังรับเงิน/ยกเลิกใบเสร็จ) → อัปเดตใบวางบิลที่รวมใบนี้ + ลองปิด PO
-- ---------------------------------------------------------------------
create function public.refresh_invoice_status(target_invoice_id uuid)
returns public.invoices
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.invoices;
  settled numeric;
  note_id uuid;
  po_id uuid;
begin
  select * into saved from public.invoices where id = target_invoice_id for update;
  if saved.id is null or saved.status = 'cancelled' then
    return saved;
  end if;
  settled := public.invoice_settled_amount(target_invoice_id);
  update public.invoices
  set status = case when settled >= total_amount and settled > 0 then 'paid'
                    when settled > 0 then 'partially_paid' else 'issued' end,
      paid_on = case when settled >= total_amount and settled > 0 then (
                  select max(receipt.received_on) from public.receipt_allocations as allocation
                  join public.receipts as receipt on receipt.id = allocation.receipt_id and receipt.voided_at is null
                  where allocation.invoice_id = target_invoice_id) end
  where id = target_invoice_id
  returning * into saved;
  for note_id in
    select link.billing_note_id from public.billing_note_invoices as link
    join public.billing_notes as note on note.id = link.billing_note_id and note.status <> 'cancelled'
    where link.invoice_id = target_invoice_id
  loop
    perform public.refresh_billing_note_status(note_id);
  end loop;
  if saved.status = 'paid' then
    for po_id in
      select saved.customer_po_id where saved.customer_po_id is not null
      union
      select item.customer_po_id from public.invoice_items as item
      where item.invoice_id = saved.id and item.customer_po_id is not null
    loop
      perform public.try_close_customer_po(po_id);
    end loop;
    -- มัดจำเข้าครบ → แจ้งวางแผน (เริ่มผลิตได้) · ไม่มียอดเงินในข้อความ
    if saved.invoice_type = 'deposit' then
      perform public.enqueue_notification('customer_deposit_received',
        (select document_number from public.customer_purchase_orders where id = saved.customer_po_id),
        '#/customer-pos/' || saved.customer_po_id,
        'มัดจำเข้าครบแล้ว — เริ่มผลิตได้ · ' || (select name from public.customers where id = saved.customer_id));
    end if;
  end if;
  return saved;
end;
$$;

-- ---------------------------------------------------------------------
-- ออกใบแจ้งหนี้ "ตามงวด": มัดจำ / งวดก่อนส่ง
--   ยอด = ยอด PO ก่อน VAT × % ตามเงื่อนไข (แก้ยอดได้ด้วย amount) · ครบกำหนด = วันออก (หรือกำหนดเอง)
--   ตัวอย่าง: PO 100,000 · มัดจำ 30% → 30,000 + VAT 7% 2,100 = 32,100
-- ---------------------------------------------------------------------
create function public.create_advance_invoice(
  target_po_id uuid,
  invoice_type text,
  vat_percent numeric default 7,
  invoiced_on date default null,
  due_date date default null,
  amount numeric default null,
  notes text default null
)
returns public.invoices
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.invoices;
  customer_po public.customer_purchase_orders;
  terms public.customer_po_payment_terms;
  order_subtotal numeric;
  percent numeric;
  goods numeric;
  balance record;
  invoice_date date := coalesce(invoiced_on, (now() at time zone 'Asia/Bangkok')::date);
  label text;
begin
  perform public.require_billing_position();
  if coalesce(invoice_type, '') not in ('deposit', 'pre_delivery') then
    raise exception 'ชนิดงวดไม่ถูกต้อง (มัดจำ / งวดก่อนส่ง)' using errcode = 'check_violation';
  end if;
  if coalesce(vat_percent, -1) not in (0, 7) then
    raise exception 'VAT ต้องเป็น 7%% หรือ 0%%' using errcode = 'check_violation';
  end if;
  select * into customer_po from public.customer_purchase_orders where id = target_po_id for update;
  if customer_po.id is null or customer_po.status <> 'open' then
    raise exception 'ออกใบแจ้งหนี้งวดได้เฉพาะ PO ลูกค้าที่ยังเปิดอยู่' using errcode = 'check_violation';
  end if;
  select * into terms from public.customer_po_payment_terms where customer_po_id = target_po_id;
  order_subtotal := public.customer_po_order_subtotal(target_po_id);
  if order_subtotal is null then
    raise exception 'ยังมีรายการใน PO ที่ไม่มีราคา — ใส่ราคาที่หน้า PO ลูกค้าก่อน' using errcode = 'check_violation';
  end if;
  percent := case when invoice_type = 'deposit' then coalesce(terms.deposit_percent, 0) else coalesce(terms.pre_delivery_percent, 0) end;
  goods := coalesce(round(amount, 2), round(order_subtotal * percent / 100, 2));
  if goods is null or goods <= 0 then
    raise exception 'PO นี้ไม่มี%ตามเงื่อนไข — ตั้งเงื่อนไขชำระ หรือใส่ยอดเอง',
      case when invoice_type = 'deposit' then 'มัดจำ' else 'งวดก่อนส่ง' end using errcode = 'check_violation';
  end if;
  select * into balance from public.customer_po_advance_balance(target_po_id);
  if balance.advance_invoiced + goods > order_subtotal then
    raise exception 'ยอดงวดรวมเกินยอด PO (%)', trim(to_char(order_subtotal, 'FM999,999,990.00')) using errcode = 'check_violation';
  end if;
  if due_date is not null and due_date < invoice_date then
    raise exception 'วันครบกำหนดต้องไม่ก่อนวันออกใบแจ้งหนี้' using errcode = 'check_violation';
  end if;
  label := case when invoice_type = 'deposit' then 'เงินมัดจำ' else 'งวดก่อนส่งสินค้า' end
    || case when amount is null then ' ' || trim(to_char(percent, 'FM990.##')) || '%' else '' end
    || ' ตาม ' || customer_po.document_number
    || coalesce(' (PO ลูกค้า ' || nullif(btrim(customer_po.customer_reference), '') || ')', '');
  insert into public.invoices (customer_id, customer_po_id, invoice_type, invoiced_on, credit_days, due_date, vat_percent,
                               goods_amount, advance_deduction, subtotal, vat_amount, total_amount, notes)
  values (customer_po.customer_id, target_po_id, create_advance_invoice.invoice_type, invoice_date,
          coalesce(create_advance_invoice.due_date, invoice_date) - invoice_date, coalesce(create_advance_invoice.due_date, invoice_date),
          create_advance_invoice.vat_percent, goods, 0, goods, round(goods * create_advance_invoice.vat_percent / 100, 2),
          goods + round(goods * create_advance_invoice.vat_percent / 100, 2), nullif(btrim(create_advance_invoice.notes), ''))
  returning * into saved;
  insert into public.invoice_items (invoice_id, line_type, description, customer_po_id, amount, sort_order)
  values (saved.id, 'installment', label, target_po_id, goods, 10);
  return saved;
end;
$$;

-- ---------------------------------------------------------------------
-- ออกใบแจ้งหนี้ "ตามใบส่งของ" (หลายใบส่งของของลูกค้าเดียวกัน)
--   ราคา = ราคาต่อซองของรายการ PO ลูกค้า (แก้ได้ด้วย price_overrides {delivery_note_item_id: ราคา})
--   หักงวดรับล่วงหน้าต่อ PO = ค่าสินค้าของ PO นั้นในใบนี้ × (งวดที่ออกใบแล้ว ÷ ยอด PO) ไม่เกินยอดที่ยังไม่ได้หัก
--   ใบที่ทำให้ PO ออกใบแจ้งหนี้ครบทุกรายการ → หักส่วนที่เหลือทั้งหมด (ไม่มีเศษค้าง)
--   ตัวอย่าง: PO 100,000 งวดล่วงหน้า 50,000 · ส่ง 50,000 → หัก 25,000 · ส่งที่เหลือ 50,000 → หัก 25,000 (รวม 50,000)
--   เครดิต: PO เดียว → เครดิตตามเงื่อนไข PO · หลาย PO/ไม่มี PO → เครดิตลูกค้า
-- ---------------------------------------------------------------------
create function public.create_delivery_invoice(
  target_customer_id uuid,
  delivery_note_ids uuid[],
  vat_percent numeric default 7,
  invoiced_on date default null,
  price_overrides jsonb default '{}'::jsonb,
  notes text default null
)
returns public.invoices
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.invoices;
  delivery public.delivery_notes;
  item record;
  price numeric;
  invoice_date date := coalesce(invoiced_on, (now() at time zone 'Asia/Bangkok')::date);
  position_number integer := 0;
  goods numeric;
  deduction_total numeric := 0;
  po record;
  balance record;
  order_subtotal numeric;
  deduction numeric;
  fully_invoiced boolean;
  single_po uuid;
  po_count integer;
  credit integer;
begin
  perform public.require_billing_position();
  if coalesce(vat_percent, -1) not in (0, 7) then
    raise exception 'VAT ต้องเป็น 7%% หรือ 0%%' using errcode = 'check_violation';
  end if;
  if coalesce(array_length(delivery_note_ids, 1), 0) = 0 then
    raise exception 'เลือกใบส่งของอย่างน้อย 1 ใบ' using errcode = 'check_violation';
  end if;
  insert into public.invoices (customer_id, invoice_type, invoiced_on, credit_days, due_date, vat_percent, notes)
  values (target_customer_id, 'delivery', invoice_date, 0, invoice_date, create_delivery_invoice.vat_percent,
          nullif(btrim(create_delivery_invoice.notes), ''))
  returning * into saved;
  for delivery in select * from public.delivery_notes where id = any (delivery_note_ids) order by document_number for update loop
    if delivery.customer_id <> target_customer_id then
      raise exception 'ใบส่งของ % เป็นของลูกค้าอื่น', delivery.document_number using errcode = 'check_violation';
    end if;
    if delivery.status not in ('released', 'in_transit', 'delivered') then
      raise exception 'ใบส่งของ % ยังไม่ได้ปล่อยของ', delivery.document_number using errcode = 'check_violation';
    end if;
    if public.delivery_note_billed(delivery.id) then
      raise exception 'ใบส่งของ % ออกใบแจ้งหนี้/วางบิลไปแล้ว', delivery.document_number using errcode = 'check_violation';
    end if;
    for item in
      select note_item.*, po_price.unit_price as po_unit_price, sku.code as sku_code, sku.name as sku_name,
             lot.lot_number, po_item.customer_po_id
      from public.delivery_note_items as note_item
      join public.skus as sku on sku.id = note_item.sku_id
      join public.lots as lot on lot.id = note_item.lot_id
      left join public.customer_po_items as po_item on po_item.id = note_item.customer_po_item_id
      left join public.customer_po_item_prices as po_price on po_price.customer_po_item_id = note_item.customer_po_item_id
      where note_item.delivery_note_id = delivery.id
      order by sku.code, lot.lot_number
    loop
      price := coalesce((price_overrides ->> item.id::text)::numeric, item.po_unit_price);
      if price is null or price < 0 then
        raise exception 'ยังไม่มีราคา % ในใบส่งของ % — ใส่ราคาที่ PO ลูกค้า หรือกรอกราคา', item.sku_code, delivery.document_number
          using errcode = 'check_violation';
      end if;
      position_number := position_number + 1;
      insert into public.invoice_items (invoice_id, line_type, description, delivery_note_item_id, delivery_note_id,
                                        customer_po_id, sku_id, base_units, unit_price, amount, sort_order)
      values (saved.id, 'delivery', item.sku_name || ' · Lot ' || item.lot_number || ' · ' || delivery.document_number,
              item.id, delivery.id, coalesce(item.customer_po_id, delivery.customer_po_id), item.sku_id, item.base_units,
              price, round(item.base_units * price, 2), position_number * 10);
    end loop;
  end loop;
  if (select count(distinct delivery_note_id) from public.invoice_items where invoice_id = saved.id)
     <> (select count(distinct id) from unnest(delivery_note_ids) as id) then
    raise exception 'ไม่พบใบส่งของบางใบ' using errcode = 'no_data_found';
  end if;
  select coalesce(sum(amount), 0) into goods from public.invoice_items where invoice_id = saved.id;

  -- หักงวดรับล่วงหน้า ต่อ PO
  for po in
    select line.customer_po_id, sum(line.amount) as delivered_goods
    from public.invoice_items as line where line.invoice_id = saved.id and line.customer_po_id is not null
    group by line.customer_po_id
  loop
    select * into balance from public.customer_po_advance_balance(po.customer_po_id, saved.id);
    if balance.advance_invoiced - balance.advance_deducted <= 0 then
      continue;
    end if;
    order_subtotal := public.customer_po_order_subtotal(po.customer_po_id);
    select not exists (
      select 1 from public.customer_po_items as po_item
      where po_item.customer_po_id = po.customer_po_id
        and po_item.ordered_base_units > coalesce((
          select sum(line.base_units) from public.invoice_items as line
          join public.invoices as invoice on invoice.id = line.invoice_id and invoice.status <> 'cancelled'
          join public.delivery_note_items as note_item on note_item.id = line.delivery_note_item_id
          where note_item.customer_po_item_id = po_item.id), 0)
    ) into fully_invoiced;
    deduction := least(balance.advance_invoiced - balance.advance_deducted, po.delivered_goods);
    if not fully_invoiced and order_subtotal > 0 then
      deduction := least(deduction, round(po.delivered_goods * balance.advance_invoiced / order_subtotal, 2));
    end if;
    if deduction > 0 then
      insert into public.invoice_advance_deductions (invoice_id, customer_po_id, amount)
      values (saved.id, po.customer_po_id, deduction);
      deduction_total := deduction_total + deduction;
    end if;
  end loop;

  select count(distinct line.customer_po_id), min(line.customer_po_id::text)::uuid into po_count, single_po
  from public.invoice_items as line where line.invoice_id = saved.id and line.customer_po_id is not null;
  if po_count = 1 and not exists (select 1 from public.invoice_items where invoice_id = saved.id and customer_po_id is null) then
    select terms.credit_days into credit from public.customer_po_payment_terms as terms where terms.customer_po_id = single_po;
  else
    single_po := null;
  end if;
  credit := coalesce(credit, (select terms.credit_days from public.customer_finance_terms as terms
                              where terms.customer_id = target_customer_id), 0);
  update public.invoices
  set customer_po_id = single_po, credit_days = credit, due_date = invoice_date + credit,
      goods_amount = goods, advance_deduction = deduction_total, subtotal = goods - deduction_total,
      vat_amount = round((goods - deduction_total) * create_delivery_invoice.vat_percent / 100, 2),
      total_amount = goods - deduction_total + round((goods - deduction_total) * create_delivery_invoice.vat_percent / 100, 2)
  where id = saved.id
  returning * into saved;
  return saved;
end;
$$;

-- ยกเลิกใบแจ้งหนี้ (ต้องยังไม่รับเงิน · ไม่อยู่ในใบวางบิลที่ยังใช้งาน · ใบงวดของ PO ที่มีการหักงวดแล้ว ยกเลิกไม่ได้)
create function public.cancel_invoice(target_invoice_id uuid, reason text)
returns public.invoices
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.invoices;
  balance record;
begin
  perform public.require_billing_position();
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  select * into saved from public.invoices where id = target_invoice_id for update;
  if saved.id is null or saved.status <> 'issued' then
    raise exception 'ยกเลิกได้เฉพาะใบที่ยังไม่รับเงิน (มีใบเสร็จ → ยกเลิกใบเสร็จก่อน)' using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.billing_note_invoices as link
             join public.billing_notes as note on note.id = link.billing_note_id and note.status <> 'cancelled'
             where link.invoice_id = saved.id) then
    raise exception 'ใบนี้อยู่ในใบวางบิล — ยกเลิกใบวางบิลก่อน' using errcode = 'check_violation';
  end if;
  if saved.invoice_type in ('deposit', 'pre_delivery') then
    select * into balance from public.customer_po_advance_balance(saved.customer_po_id);
    if balance.advance_deducted > 0 then
      raise exception 'มีใบแจ้งหนี้ที่หักงวดนี้ไปแล้ว — ยกเลิกใบนั้นก่อน' using errcode = 'check_violation';
    end if;
  end if;
  update public.invoices
  set status = 'cancelled', cancel_reason = btrim(reason), cancelled_at = now(), cancelled_by = auth.uid()
  where id = target_invoice_id returning * into saved;
  return saved;
end;
$$;

-- ---------------------------------------------------------------------
-- ใบวางบิลจากใบแจ้งหนี้ (ลูกค้าเดียวกัน · ใบที่ยังค้างรับ · ไม่อยู่ในใบวางบิลอื่นที่ยังใช้งาน)
--   ยอด = รวมยอดใบแจ้งหนี้ · นัดชำระ = วันครบกำหนดช้าสุดของใบที่รวม (ไม่ก่อนวันวางบิล)
-- ---------------------------------------------------------------------
create function public.create_billing_note_from_invoices(
  target_customer_id uuid,
  invoice_ids uuid[],
  billed_on date default null,
  notes text default null
)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
  bill_date date := coalesce(billed_on, (now() at time zone 'Asia/Bangkok')::date);
  invoice public.invoices;
  invoice_count integer := 0;
  latest_due date;
begin
  perform public.require_billing_position();
  if coalesce(array_length(invoice_ids, 1), 0) = 0 then
    raise exception 'เลือกใบแจ้งหนี้อย่างน้อย 1 ใบ' using errcode = 'check_violation';
  end if;
  for invoice in select * from public.invoices where id = any (invoice_ids) order by document_number for update loop
    invoice_count := invoice_count + 1;
    if invoice.customer_id <> target_customer_id then
      raise exception 'ใบแจ้งหนี้ % เป็นของลูกค้าอื่น', invoice.document_number using errcode = 'check_violation';
    end if;
    if invoice.status not in ('issued', 'partially_paid') then
      raise exception 'ใบแจ้งหนี้ % ไม่ได้ค้างรับ', invoice.document_number using errcode = 'check_violation';
    end if;
    if exists (select 1 from public.billing_note_invoices as link
               join public.billing_notes as note on note.id = link.billing_note_id and note.status <> 'cancelled'
               where link.invoice_id = invoice.id) then
      raise exception 'ใบแจ้งหนี้ % อยู่ในใบวางบิลอื่นแล้ว', invoice.document_number using errcode = 'check_violation';
    end if;
  end loop;
  if invoice_count <> (select count(distinct id) from unnest(invoice_ids) as id) then
    raise exception 'ไม่พบใบแจ้งหนี้บางใบ' using errcode = 'no_data_found';
  end if;
  select greatest(bill_date, max(due_date)) into latest_due from public.invoices where id = any (invoice_ids);
  insert into public.billing_notes (customer_id, billed_on, credit_days, due_date, vat_percent, subtotal, vat_amount, total_amount,
                                    notes, created_by)
  select target_customer_id, bill_date, latest_due - bill_date, latest_due,
         case when bool_or(vat_percent = 7) then 7 else 0 end,
         sum(subtotal), sum(vat_amount), sum(total_amount), nullif(btrim(create_billing_note_from_invoices.notes), ''), auth.uid()
  from public.invoices where id = any (invoice_ids)
  returning * into saved_note;
  insert into public.billing_note_invoices (billing_note_id, invoice_id)
  select saved_note.id, id from public.invoices where id = any (invoice_ids);
  return public.refresh_billing_note_status(saved_note.id);
end;
$$;

-- สถานะใบวางบิล: แบบใหม่ (มีใบแจ้งหนี้) = ยอดรับของใบแจ้งหนี้ที่รวม · แบบเดิม = งวดรับเงินของใบวางบิล (เหมือนเดิม)
create or replace function public.refresh_billing_note_status(target_note_id uuid)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
  settled numeric;
  last_payment public.billing_payments;
  last_receipt public.receipts;
begin
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.status = 'cancelled' then
    return saved_note;
  end if;
  if exists (select 1 from public.billing_note_invoices where billing_note_id = target_note_id) then
    select coalesce(sum(public.invoice_settled_amount(link.invoice_id)), 0) into settled
    from public.billing_note_invoices as link where link.billing_note_id = target_note_id;
    select receipt.* into last_receipt
    from public.billing_note_invoices as link
    join public.receipt_allocations as allocation on allocation.invoice_id = link.invoice_id
    join public.receipts as receipt on receipt.id = allocation.receipt_id and receipt.voided_at is null
    where link.billing_note_id = target_note_id
    order by receipt.received_on desc, receipt.created_at desc limit 1;
    update public.billing_notes
    set status = case when settled >= total_amount and settled > 0 then 'paid'
                      when settled > 0 then 'partially_paid' else 'billed' end,
        paid_on = case when settled >= total_amount and settled > 0 then last_receipt.received_on end,
        paid_amount = case when settled >= total_amount and settled > 0 then settled end,
        payment_method = case when settled >= total_amount and settled > 0 then last_receipt.payment_method end,
        paid_recorded_at = case when settled >= total_amount and settled > 0 then last_receipt.created_at end,
        paid_recorded_by = case when settled >= total_amount and settled > 0 then last_receipt.created_by end
    where id = target_note_id
    returning * into saved_note;
    return saved_note;
  end if;
  select coalesce(sum(amount + withholding_amount), 0) into settled
  from public.billing_payments where billing_note_id = target_note_id and voided_at is null;
  select * into last_payment from public.billing_payments
  where billing_note_id = target_note_id and voided_at is null order by paid_on desc, created_at desc limit 1;
  update public.billing_notes
  set status = case when settled >= total_amount and settled > 0 then 'paid'
                    when settled > 0 then 'partially_paid' else 'billed' end,
      paid_on = case when settled >= total_amount and settled > 0 then last_payment.paid_on end,
      paid_amount = case when settled >= total_amount and settled > 0 then settled end,
      payment_method = case when settled >= total_amount and settled > 0 then last_payment.payment_method end,
      paid_recorded_at = case when settled >= total_amount and settled > 0 then last_payment.created_at end,
      paid_recorded_by = case when settled >= total_amount and settled > 0 then last_payment.created_by end
  where id = target_note_id
  returning * into saved_note;
  return saved_note;
end;
$$;

-- ใบวางบิลแบบใหม่รับเงินผ่านใบเสร็จ (RC) เท่านั้น
create or replace function public.record_billing_payment(target_note_id uuid, paid_on date, paid_amount numeric, payment_method text, note text DEFAULT NULL::text, withholding_amount numeric DEFAULT 0, device text DEFAULT NULL::text)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
  outstanding numeric;
  withheld numeric := coalesce(withholding_amount, 0);
begin
  perform public.require_billing_position();
  if exists (select 1 from public.billing_note_invoices where billing_note_id = target_note_id) then
    raise exception 'ใบวางบิลนี้รวมใบแจ้งหนี้ — รับเงินโดยออกใบเสร็จ (RC) ที่หน้าใบวางบิล/ใบแจ้งหนี้' using errcode = 'check_violation';
  end if;
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status not in ('billed', 'partially_paid') then
    raise exception 'ใบวางบิลนี้ไม่ได้รอรับเงิน' using errcode = 'check_violation';
  end if;
  if paid_on is null or paid_amount is null or paid_amount < 0 or withheld < 0 or paid_amount + withheld <= 0 then
    raise exception 'กรอกวันที่และยอดรับเงิน' using errcode = 'check_violation';
  end if;
  if coalesce(payment_method, '') not in ('transfer', 'cash', 'cheque', 'other') then
    raise exception 'เลือกวิธีรับเงิน' using errcode = 'check_violation';
  end if;
  if withheld > 0 and nullif(btrim(note), '') is null then
    raise exception 'มีหัก ณ ที่จ่าย — ใส่หมายเหตุ (เช่น เลขหนังสือรับรอง 3%%)' using errcode = 'check_violation';
  end if;
  select saved_note.total_amount - coalesce(sum(payment.amount + payment.withholding_amount), 0) into outstanding
  from public.billing_payments as payment where payment.billing_note_id = target_note_id and payment.voided_at is null;
  if paid_amount + withheld > outstanding then
    raise exception using errcode = 'check_violation',
      message = 'ยอดเกินยอดคงเหลือ (' || trim(to_char(outstanding, 'FM999999990.00')) || ')';
  end if;
  insert into public.billing_payments (billing_note_id, paid_on, amount, withholding_amount, payment_method, note, device, created_by)
  values (target_note_id, record_billing_payment.paid_on, paid_amount, withheld, record_billing_payment.payment_method,
          nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid());
  return public.refresh_billing_note_status(target_note_id);
end;
$$;

-- ---------------------------------------------------------------------
-- ใบเสร็จรับเงิน
--   allocations: [{invoice_id, amount, withholding_amount}] — ใบแจ้งหนี้ของลูกค้าเดียวกันที่ยังค้างรับ
--   ยอดต่อใบ (เงิน + หัก ณ ที่จ่าย) ≤ คงเหลือ · มีหัก ณ ที่จ่ายต้องใส่หมายเหตุ
--   ตัวอย่าง: IV ยอด 32,100 · โอน 31,200 + หัก 3% 900 → RC 31,200 (หัก 900) → IV รับครบ
-- ---------------------------------------------------------------------
create function public.record_receipt(
  target_customer_id uuid,
  received_on date,
  payment_method text,
  allocations jsonb,
  note text default null,
  device text default null
)
returns public.receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.receipts;
  allocation jsonb;
  invoice public.invoices;
  line_amount numeric;
  line_withheld numeric;
  total_amount numeric;
  total_withheld numeric;
  outstanding numeric;
begin
  perform public.require_billing_position();
  if received_on is null then
    raise exception 'กรอกวันที่รับเงิน' using errcode = 'check_violation';
  end if;
  if coalesce(payment_method, '') not in ('transfer', 'cash', 'cheque', 'other') then
    raise exception 'เลือกวิธีรับเงิน' using errcode = 'check_violation';
  end if;
  if jsonb_typeof(allocations) <> 'array' or jsonb_array_length(allocations) = 0 then
    raise exception 'เลือกใบแจ้งหนี้ที่รับเงินอย่างน้อย 1 ใบ' using errcode = 'check_violation';
  end if;
  select coalesce(sum(round(coalesce(nullif(value ->> 'amount', '')::numeric, 0), 2)), 0),
         coalesce(sum(round(coalesce(nullif(value ->> 'withholding_amount', '')::numeric, 0), 2)), 0)
  into total_amount, total_withheld
  from jsonb_array_elements(allocations);
  if total_amount + total_withheld <= 0 then
    raise exception 'กรอกยอดรับมากกว่า 0' using errcode = 'check_violation';
  end if;
  if total_withheld > 0 and nullif(btrim(note), '') is null then
    raise exception 'มีหัก ณ ที่จ่าย — ใส่หมายเหตุ (เช่น เลขหนังสือรับรอง 3%%)' using errcode = 'check_violation';
  end if;
  insert into public.receipts (customer_id, received_on, payment_method, amount, withholding_amount, note, device)
  values (target_customer_id, record_receipt.received_on, record_receipt.payment_method, total_amount, total_withheld,
          nullif(btrim(record_receipt.note), ''), left(nullif(btrim(record_receipt.device), ''), 300))
  returning * into saved;
  for allocation in select value from jsonb_array_elements(allocations) loop
    select * into invoice from public.invoices where id = (allocation ->> 'invoice_id')::uuid for update;
    if invoice.id is null or invoice.customer_id <> target_customer_id then
      raise exception 'ไม่พบใบแจ้งหนี้ของลูกค้านี้' using errcode = 'check_violation';
    end if;
    if invoice.status not in ('issued', 'partially_paid') then
      raise exception 'ใบแจ้งหนี้ % ไม่ได้ค้างรับ', invoice.document_number using errcode = 'check_violation';
    end if;
    line_amount := round(coalesce(nullif(allocation ->> 'amount', '')::numeric, 0), 2);
    line_withheld := round(coalesce(nullif(allocation ->> 'withholding_amount', '')::numeric, 0), 2);
    if line_amount < 0 or line_withheld < 0 or line_amount + line_withheld <= 0 then
      raise exception 'ใบแจ้งหนี้ %: กรอกยอดรับมากกว่า 0', invoice.document_number using errcode = 'check_violation';
    end if;
    outstanding := invoice.total_amount - public.invoice_settled_amount(invoice.id);
    if line_amount + line_withheld > outstanding then
      raise exception using errcode = 'check_violation',
        message = 'ใบแจ้งหนี้ ' || invoice.document_number || ': ยอดเกินคงเหลือ (' || trim(to_char(outstanding, 'FM999999990.00')) || ')';
    end if;
    insert into public.receipt_allocations (receipt_id, invoice_id, amount, withholding_amount)
    values (saved.id, invoice.id, line_amount, line_withheld);
  end loop;
  perform public.refresh_invoice_status(allocation_row.invoice_id)
  from public.receipt_allocations as allocation_row where allocation_row.receipt_id = saved.id;
  return saved;
end;
$$;

-- ยกเลิกใบเสร็จ (เหตุผล · ไม่ลบ) → ใบแจ้งหนี้กลับเป็นค้างรับ
create function public.void_receipt(target_receipt_id uuid, reason text)
returns public.receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.receipts;
begin
  perform public.require_billing_position();
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิกใบเสร็จ' using errcode = 'check_violation';
  end if;
  select * into saved from public.receipts where id = target_receipt_id for update;
  if saved.id is null or saved.voided_at is not null then
    raise exception 'ไม่พบใบเสร็จ หรือยกเลิกไปแล้ว' using errcode = 'check_violation';
  end if;
  update public.receipts set voided_at = now(), voided_by = auth.uid(), void_reason = btrim(reason)
  where id = target_receipt_id returning * into saved;
  perform public.refresh_invoice_status(allocation_row.invoice_id)
  from public.receipt_allocations as allocation_row where allocation_row.receipt_id = saved.id;
  return saved;
end;
$$;

-- ---------------------------------------------------------------------
-- ใบส่งของ "ออกใบแจ้งหนี้/วางบิลแล้ว" = อยู่ในใบวางบิลแบบเดิม หรือใบแจ้งหนี้ที่ไม่ยกเลิก
-- ---------------------------------------------------------------------
create or replace function public.delivery_note_billed(target_note_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.billing_note_items as item
    join public.billing_notes as note on note.id = item.billing_note_id and note.status <> 'cancelled'
    where item.delivery_note_id = target_note_id)
  or exists (
    select 1 from public.invoice_items as item
    join public.invoices as invoice on invoice.id = item.invoice_id and invoice.status <> 'cancelled'
    where item.delivery_note_id = target_note_id)
$$;

-- ใบส่งของ "รับเงินครบ" = อยู่ในใบวางบิลเดิมที่รับครบ หรือทุกใบแจ้งหนี้ที่มีใบส่งของนี้รับครบ
create function public.delivery_note_settled(target_note_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.billing_note_items as item
    join public.billing_notes as note on note.id = item.billing_note_id and note.status = 'paid'
    where item.delivery_note_id = target_note_id)
  or (exists (
        select 1 from public.invoice_items as item
        join public.invoices as invoice on invoice.id = item.invoice_id and invoice.status <> 'cancelled'
        where item.delivery_note_id = target_note_id)
      and not exists (
        select 1 from public.invoice_items as item
        join public.invoices as invoice on invoice.id = item.invoice_id and invoice.status in ('issued', 'partially_paid')
        where item.delivery_note_id = target_note_id))
$$;

-- ปิด PO อัตโนมัติ: ส่งครบ + รับเงินครบ (ใบวางบิลเดิม หรือใบแจ้งหนี้) + ไม่มีใบแจ้งหนี้งวดของ PO ค้างรับ
create or replace function public.try_close_customer_po(target_po_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if target_po_id is null
     or not exists (select 1 from public.customer_purchase_orders where id = target_po_id and status = 'open')
     or exists (
       select 1 from public.customer_po_items as item
       where item.customer_po_id = target_po_id
         and item.ordered_base_units > coalesce((
           select sum(note_item.base_units) from public.delivery_note_items as note_item
           join public.delivery_notes as note on note.id = note_item.delivery_note_id
             and note.status in ('released', 'in_transit', 'delivered')
           where note_item.customer_po_item_id = item.id), 0))
     or exists (
       select 1 from public.delivery_notes as note
       where note.status in ('released', 'in_transit', 'delivered')
         and (note.customer_po_id = target_po_id or exists (
               select 1 from public.delivery_note_items as note_item
               join public.customer_po_items as item on item.id = note_item.customer_po_item_id
               where note_item.delivery_note_id = note.id and item.customer_po_id = target_po_id))
         and not public.delivery_note_settled(note.id))
     or exists (
       select 1 from public.invoices as invoice
       where invoice.customer_po_id = target_po_id and invoice.status in ('issued', 'partially_paid')) then
    return false;
  end if;
  perform set_config('erp.customer_po_transition', 'auto', true);
  update public.customer_purchase_orders set status = 'completed' where id = target_po_id and status = 'open';
  perform set_config('erp.customer_po_transition', '', true);
  insert into public.customer_po_events (customer_po_id, event_type, from_status, to_status, note, created_by)
  values (target_po_id, 'auto_completed', 'open', 'completed', 'ส่งครบ + รับเงินครบ (อัตโนมัติ)', auth.uid());
  return true;
end;
$$;

-- ---------------------------------------------------------------------
-- ช) มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต
--   คืนสถานะอย่างเดียว (ไม่มียอดเงิน) → ทุกตำแหน่งดูได้:
--   disabled (ปิดการเตือน) · not_required (ไม่มีมัดจำ) · not_invoiced (ยังไม่ออกใบแจ้งหนี้มัดจำ) · unpaid · paid
-- ---------------------------------------------------------------------
create function public.customer_po_deposit_state(target_po_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when not coalesce((select deposit_hold_enabled from public.accounting_settings limit 1), true) then 'disabled'
    when coalesce((select deposit_percent from public.customer_po_payment_terms where customer_po_id = target_po_id), 0) = 0
      then 'not_required'
    when not exists (select 1 from public.invoices where customer_po_id = target_po_id and invoice_type = 'deposit'
                     and status <> 'cancelled') then 'not_invoiced'
    when exists (select 1 from public.invoices where customer_po_id = target_po_id and invoice_type = 'deposit'
                 and status = 'paid') then 'paid'
    else 'unpaid' end
  where public.is_active_staff()
$$;

-- แจ้งเตือน LINE: มัดจำเข้าครบ → กลุ่มวางแผน-จัดซื้อ
insert into public.notification_rules (event_type, description, kind, sort_order) values
  ('customer_deposit_received', 'มัดจำลูกค้าเข้าครบ → เริ่มผลิตได้', 'instant', 38)
on conflict (event_type) do nothing;
insert into public.notification_rule_groups (event_type, line_group_id)
select 'customer_deposit_received', id from public.line_groups where code = 'planning_purchasing'
on conflict do nothing;

-- ---------------------------------------------------------------------
-- ซ) ส่งออก FlowAccount: บันทึกว่าส่งแล้ว (ใบแจ้งหนี้ + ใบวางบิลเดิม)
-- ---------------------------------------------------------------------
create function public.record_sales_export_documents(
  document_ids uuid[],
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
  invoice_count integer;
  note_count integer;
begin
  perform public.require_billing_position();
  if coalesce(array_length(document_ids, 1), 0) = 0 then
    raise exception 'ไม่มีเอกสารให้ส่งออก' using errcode = 'check_violation';
  end if;
  select count(*) into invoice_count from public.invoices where id = any (document_ids) and status <> 'cancelled';
  select count(*) into note_count from public.billing_notes where id = any (document_ids) and status <> 'cancelled';
  saved_export := public.record_flowaccount_export('sales', file_name, row_count, '[]'::jsonb, period_start, period_end,
    concat_ws(' · ', nullif(invoice_count, 0) || ' ใบแจ้งหนี้', nullif(note_count, 0) || ' ใบวางบิล'), device);
  update public.invoices set flowaccount_export_id = saved_export.id where id = any (document_ids) and status <> 'cancelled';
  update public.billing_notes set flowaccount_export_id = saved_export.id where id = any (document_ids) and status <> 'cancelled';
  return saved_export;
end;
$$;

-- ยอดค้างรับรวม (ใบแจ้งหนี้ + ใบวางบิลเดิมที่ไม่มีใบแจ้งหนี้) ใช้ในสรุป LINE 08:00 (ไม่ผ่าน RLS)
create function public.receivable_due_dates()
returns table (status text, due_date date)
language sql
stable
security definer
set search_path = ''
as $$
  select note.status, note.due_date from public.billing_notes as note
  where not exists (select 1 from public.billing_note_invoices as link where link.billing_note_id = note.id)
  union all
  select case when invoice.status = 'issued' then 'billed' else invoice.status end, invoice.due_date
  from public.invoices as invoice
$$;

revoke all on function public.customer_po_order_subtotal(uuid), public.invoice_settled_amount(uuid),
  public.customer_po_advance_balance(uuid, uuid), public.refresh_invoice_status(uuid), public.delivery_note_settled(uuid),
  public.receivable_due_dates() from public, anon, authenticated;
revoke all on function public.set_customer_po_payment_terms(uuid, numeric, numeric, integer, text),
  public.create_advance_invoice(uuid, text, numeric, date, date, numeric, text),
  public.create_delivery_invoice(uuid, uuid[], numeric, date, jsonb, text),
  public.cancel_invoice(uuid, text),
  public.create_billing_note_from_invoices(uuid, uuid[], date, text),
  public.record_receipt(uuid, date, text, jsonb, text, text),
  public.void_receipt(uuid, text),
  public.customer_po_deposit_state(uuid),
  public.record_sales_export_documents(uuid[], text, integer, date, date, text) from public, anon;
grant execute on function public.set_customer_po_payment_terms(uuid, numeric, numeric, integer, text),
  public.create_advance_invoice(uuid, text, numeric, date, date, numeric, text),
  public.create_delivery_invoice(uuid, uuid[], numeric, date, jsonb, text),
  public.cancel_invoice(uuid, text),
  public.create_billing_note_from_invoices(uuid, uuid[], date, text),
  public.record_receipt(uuid, date, text, jsonb, text, text),
  public.void_receipt(uuid, text),
  public.customer_po_deposit_state(uuid),
  public.record_sales_export_documents(uuid[], text, integer, date, date, text) to authenticated;

-- ---------------------------------------------------------------------
-- Views (เห็นเฉพาะผู้บริหาร/การเงิน ยกเว้น v_deposit_holds ที่ไม่มียอดเงิน)
-- ---------------------------------------------------------------------
create view public.v_invoices
with (security_invoker = true)
as
with settled as (
  select allocation.invoice_id,
         sum(allocation.amount) as received_amount,
         sum(allocation.withholding_amount) as withheld_amount,
         count(*) as receipt_count,
         max(receipt.received_on) as last_received_on
  from public.receipt_allocations as allocation
  join public.receipts as receipt on receipt.id = allocation.receipt_id and receipt.voided_at is null
  group by allocation.invoice_id
)
select
  invoice.*,
  customer.name as customer_name,
  customer.contact_code as customer_code,
  coalesce(customer.legal_name, customer.name) as customer_legal_name,
  coalesce(nullif(btrim(customer.billing_address), ''), customer.address) as customer_address,
  customer.tax_id as customer_tax_id,
  customer.branch_name as customer_branch_name,
  customer_po.document_number as customer_po_number,
  customer_po.customer_reference,
  invoice.due_date - (now() at time zone 'Asia/Bangkok')::date as days_until_due,
  case
    when invoice.status = 'paid' then 'paid'
    when invoice.status = 'cancelled' then 'cancelled'
    when invoice.due_date < (now() at time zone 'Asia/Bangkok')::date then 'overdue'
    when invoice.due_date <= (now() at time zone 'Asia/Bangkok')::date + 7 then 'due_soon'
    when invoice.status = 'partially_paid' then 'partially_paid'
    else 'issued'
  end as payment_state,
  coalesce(settled.received_amount, 0) as received_amount,
  coalesce(settled.withheld_amount, 0) as withheld_amount,
  case when invoice.status = 'cancelled' then 0
       else invoice.total_amount - coalesce(settled.received_amount, 0) - coalesce(settled.withheld_amount, 0)
  end as outstanding_amount,
  coalesce(settled.receipt_count, 0) as receipt_count,
  settled.last_received_on,
  (select string_agg(distinct delivery.document_number, ', ')
   from public.invoice_items as item join public.delivery_notes as delivery on delivery.id = item.delivery_note_id
   where item.invoice_id = invoice.id) as delivery_note_numbers,
  active_note.id as billing_note_id,
  active_note.document_number as billing_note_number,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name
from public.invoices as invoice
join public.customers as customer on customer.id = invoice.customer_id
left join public.customer_purchase_orders as customer_po on customer_po.id = invoice.customer_po_id
left join settled on settled.invoice_id = invoice.id
left join public.profiles as creator on creator.id = invoice.created_by
left join lateral (
  select note.id, note.document_number from public.billing_note_invoices as link
  join public.billing_notes as note on note.id = link.billing_note_id and note.status <> 'cancelled'
  where link.invoice_id = invoice.id limit 1
) as active_note on true
where public.can_see_billing();

create view public.v_invoice_items
with (security_invoker = true)
as
select
  item.*,
  delivery.document_number as delivery_note_number,
  coalesce(delivery.delivered_at, delivery.dispatched_at, delivery.released_at) as shipped_at,
  lot.lot_number,
  sku.code as sku_code,
  sku.name as sku_name,
  (select level_row.unit_name from public.sku_packaging_levels as level_row
   where level_row.sku_id = item.sku_id and level_row.level = 1) as unit_name,
  customer_po.document_number as customer_po_number,
  customer_po.customer_reference
from public.invoice_items as item
left join public.delivery_notes as delivery on delivery.id = item.delivery_note_id
left join public.delivery_note_items as note_item on note_item.id = item.delivery_note_item_id
left join public.lots as lot on lot.id = note_item.lot_id
left join public.skus as sku on sku.id = item.sku_id
left join public.customer_purchase_orders as customer_po on customer_po.id = item.customer_po_id
where public.can_see_billing();

create view public.v_invoice_advance_deductions
with (security_invoker = true)
as
select deduction.*, customer_po.document_number as customer_po_number, customer_po.customer_reference
from public.invoice_advance_deductions as deduction
join public.customer_purchase_orders as customer_po on customer_po.id = deduction.customer_po_id
where public.can_see_billing();

create view public.v_receipts
with (security_invoker = true)
as
select
  receipt.*,
  customer.name as customer_name,
  customer.contact_code as customer_code,
  coalesce(customer.legal_name, customer.name) as customer_legal_name,
  coalesce(nullif(btrim(customer.billing_address), ''), customer.address) as customer_address,
  customer.tax_id as customer_tax_id,
  customer.branch_name as customer_branch_name,
  (select string_agg(invoice.document_number, ', ' order by invoice.document_number)
   from public.receipt_allocations as allocation join public.invoices as invoice on invoice.id = allocation.invoice_id
   where allocation.receipt_id = receipt.id) as invoice_numbers,
  coalesce(nullif(recorder.nickname, ''), recorder.full_name) as recorded_by_name,
  coalesce(nullif(voider.nickname, ''), voider.full_name) as voided_by_name
from public.receipts as receipt
join public.customers as customer on customer.id = receipt.customer_id
left join public.profiles as recorder on recorder.id = receipt.created_by
left join public.profiles as voider on voider.id = receipt.voided_by
where public.can_see_billing();

create view public.v_receipt_allocations
with (security_invoker = true)
as
select
  allocation.*,
  receipt.document_number as receipt_number,
  receipt.received_on,
  receipt.payment_method,
  receipt.voided_at,
  invoice.document_number as invoice_number,
  invoice.invoice_type,
  invoice.invoiced_on,
  invoice.total_amount as invoice_total_amount,
  invoice.customer_po_id
from public.receipt_allocations as allocation
join public.receipts as receipt on receipt.id = allocation.receipt_id
join public.invoices as invoice on invoice.id = allocation.invoice_id
where public.can_see_billing();

create view public.v_billing_note_invoices
with (security_invoker = true)
as
select link.billing_note_id as linked_billing_note_id, invoice.*
from public.billing_note_invoices as link
join public.v_invoices as invoice on invoice.id = link.invoice_id
where public.can_see_billing();

-- ใบวางบิล: คอลัมน์เดิมครบ + ยอดรับของใบแบบใหม่จากใบเสร็จ + จำนวน/เลขใบแจ้งหนี้ที่รวม
create or replace view public.v_billing_notes
with (security_invoker = true)
as
with settled as (
  select payment.billing_note_id,
         sum(payment.amount) as received_amount,
         sum(payment.withholding_amount) as withheld_amount,
         count(*) as payment_count,
         max(payment.paid_on) as last_paid_on
  from public.billing_payments as payment
  where payment.voided_at is null
  group by payment.billing_note_id
  union all
  select link.billing_note_id,
         sum(allocation.amount), sum(allocation.withholding_amount), count(*), max(receipt.received_on)
  from public.billing_note_invoices as link
  join public.receipt_allocations as allocation on allocation.invoice_id = link.invoice_id
  join public.receipts as receipt on receipt.id = allocation.receipt_id and receipt.voided_at is null
  group by link.billing_note_id
)
select
  note.id, note.document_number, note.customer_id, note.billed_on, note.credit_days, note.due_date, note.vat_percent,
  note.subtotal, note.vat_amount, note.total_amount, note.status, note.paid_on, note.paid_amount, note.payment_method,
  note.payment_note, note.paid_recorded_at, note.paid_recorded_by, note.notes, note.cancel_reason, note.cancelled_at,
  note.cancelled_by, note.created_at, note.created_by, note.updated_at, note.updated_by,
  customer.name as customer_name,
  customer.address as customer_address,
  customer.tax_id as customer_tax_id,
  note.due_date - (now() at time zone 'Asia/Bangkok')::date as days_until_due,
  case
    when note.status = 'paid' then 'paid'
    when note.status = 'cancelled' then 'cancelled'
    when note.due_date < (now() at time zone 'Asia/Bangkok')::date then 'overdue'
    when note.due_date <= (now() at time zone 'Asia/Bangkok')::date + 7 then 'due_soon'
    when note.status = 'partially_paid' then 'partially_paid'
    else 'billed'
  end as payment_state,
  (select string_agg(distinct delivery.document_number, ', ')
   from (select item.delivery_note_id from public.billing_note_items as item where item.billing_note_id = note.id
         union
         select invoice_item.delivery_note_id from public.billing_note_invoices as link
         join public.invoice_items as invoice_item on invoice_item.invoice_id = link.invoice_id
         where link.billing_note_id = note.id) as source
   join public.delivery_notes as delivery on delivery.id = source.delivery_note_id) as delivery_note_numbers,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(receiver.nickname, ''), receiver.full_name) as paid_recorded_by_name,
  coalesce(settled.received_amount, 0) as received_amount,
  coalesce(settled.withheld_amount, 0) as withheld_amount,
  case when note.status = 'cancelled' then 0
       else note.total_amount - coalesce(settled.received_amount, 0) - coalesce(settled.withheld_amount, 0)
  end as outstanding_amount,
  coalesce(settled.payment_count, 0) as payment_count,
  settled.last_paid_on,
  (select count(*) from public.billing_note_invoices as link where link.billing_note_id = note.id) as invoice_count,
  (select string_agg(invoice.document_number, ', ' order by invoice.document_number)
   from public.billing_note_invoices as link join public.invoices as invoice on invoice.id = link.invoice_id
   where link.billing_note_id = note.id) as invoice_numbers
from public.billing_notes as note
join public.customers as customer on customer.id = note.customer_id
left join public.profiles as creator on creator.id = note.created_by
left join public.profiles as receiver on receiver.id = note.paid_recorded_by
left join settled on settled.billing_note_id = note.id
where public.can_see_billing();

-- เอกสารลูกหนี้รวม (Dashboard/อายุหนี้): ใบแจ้งหนี้ + ใบวางบิลเดิมที่ไม่มีใบแจ้งหนี้ (ไม่นับซ้ำ)
--   status ของใบแจ้งหนี้ "ออกแล้ว" แสดงเป็น billed ให้ใช้กติกาเดียวกับใบวางบิล
create view public.v_receivable_documents
with (security_invoker = true)
as
select note.id, 'billing_note'::text as document_kind, note.document_number, note.customer_id, note.customer_name,
       note.billed_on, note.due_date, note.status, note.subtotal, note.vat_amount, note.total_amount,
       note.received_amount, note.withheld_amount, note.outstanding_amount, note.days_until_due, note.payment_state
from public.v_billing_notes as note
where note.invoice_count = 0
union all
select invoice.id, 'invoice'::text, invoice.document_number, invoice.customer_id, invoice.customer_name,
       invoice.invoiced_on, invoice.due_date,
       case when invoice.status = 'issued' then 'billed' else invoice.status end,
       invoice.subtotal, invoice.vat_amount, invoice.total_amount,
       invoice.received_amount, invoice.withheld_amount, invoice.outstanding_amount, invoice.days_until_due,
       case when invoice.payment_state = 'issued' then 'billed' else invoice.payment_state end
from public.v_invoices as invoice;

-- ยอดค้างต่อลูกค้า
create view public.v_customer_balances
with (security_invoker = true)
as
select
  document.customer_id,
  min(document.customer_name) as customer_name,
  count(*) filter (where document.outstanding_amount > 0) as open_document_count,
  coalesce(sum(document.outstanding_amount), 0) as outstanding_amount,
  coalesce(sum(document.outstanding_amount) filter (where document.days_until_due < 0), 0) as overdue_amount,
  min(document.due_date) filter (where document.outstanding_amount > 0) as oldest_due_date
from public.v_receivable_documents as document
where document.status <> 'cancelled'
group by document.customer_id;

-- ยอดต่อ PO ลูกค้า: ยอดสั่ง · งวด · ออกใบแจ้งหนี้แล้ว · รับแล้ว · ค้างรับ · ยังไม่ออกใบแจ้งหนี้
--   ยังไม่ออกใบแจ้งหนี้ (ก่อน VAT) = ยอด PO − (ค่าสินค้าที่ออกใบแล้ว + งวดล่วงหน้า − ที่หักแล้ว)
--   ตัวอย่าง: PO 100,000 · มัดจำ 30,000 · ส่งครึ่งแรก 50,000 หัก 15,000 → ยังไม่ออก 35,000
create view public.v_customer_po_balances
with (security_invoker = true)
as
select
  customer_po.id as customer_po_id,
  customer_po.document_number,
  customer_po.customer_id,
  customer.name as customer_name,
  customer_po.customer_reference,
  customer_po.status,
  customer_po.received_on,
  terms.deposit_percent,
  terms.pre_delivery_percent,
  terms.credit_days,
  terms.notes as terms_notes,
  order_total.order_subtotal,
  order_total.missing_price_count,
  deposit_invoice.id as deposit_invoice_id,
  deposit_invoice.document_number as deposit_invoice_number,
  deposit_invoice.status as deposit_invoice_status,
  pre_invoice.id as pre_delivery_invoice_id,
  pre_invoice.document_number as pre_delivery_invoice_number,
  pre_invoice.status as pre_delivery_invoice_status,
  public.customer_po_deposit_state(customer_po.id) as deposit_state,
  round(order_total.order_subtotal * coalesce(terms.deposit_percent, 0) / 100, 2) as deposit_amount,
  round(order_total.order_subtotal * coalesce(terms.pre_delivery_percent, 0) / 100, 2) as pre_delivery_amount,
  advance.advance_invoiced,
  coalesce(deducted.amount, 0) as advance_deducted,
  coalesce(delivered.goods, 0) as delivery_goods_invoiced,
  invoiced.invoice_count,
  invoiced.invoiced_total,
  invoiced.received_total,
  invoiced.outstanding_total,
  order_total.order_subtotal - (coalesce(delivered.goods, 0) + advance.advance_invoiced - coalesce(deducted.amount, 0))
    as uninvoiced_amount
from public.customer_purchase_orders as customer_po
join public.customers as customer on customer.id = customer_po.customer_id
left join public.customer_po_payment_terms as terms on terms.customer_po_id = customer_po.id
cross join lateral (
  select case when count(*) = count(price.unit_price) and count(*) > 0
              then round(sum(item.ordered_base_units * price.unit_price), 2) end as order_subtotal,
         count(*) - count(price.unit_price) as missing_price_count
  from public.customer_po_items as item
  left join public.customer_po_item_prices as price on price.customer_po_item_id = item.id
  where item.customer_po_id = customer_po.id
) as order_total
left join lateral (
  select invoice.id, invoice.document_number, invoice.status from public.invoices as invoice
  where invoice.customer_po_id = customer_po.id and invoice.invoice_type = 'deposit' and invoice.status <> 'cancelled' limit 1
) as deposit_invoice on true
left join lateral (
  select invoice.id, invoice.document_number, invoice.status from public.invoices as invoice
  where invoice.customer_po_id = customer_po.id and invoice.invoice_type = 'pre_delivery' and invoice.status <> 'cancelled' limit 1
) as pre_invoice on true
cross join lateral (
  select coalesce(sum(invoice.goods_amount), 0) as advance_invoiced from public.invoices as invoice
  where invoice.customer_po_id = customer_po.id and invoice.invoice_type in ('deposit', 'pre_delivery')
    and invoice.status <> 'cancelled'
) as advance
left join lateral (
  select sum(deduction.amount) as amount from public.invoice_advance_deductions as deduction
  join public.invoices as invoice on invoice.id = deduction.invoice_id and invoice.status <> 'cancelled'
  where deduction.customer_po_id = customer_po.id
) as deducted on true
left join lateral (
  select sum(item.amount) as goods from public.invoice_items as item
  join public.invoices as invoice on invoice.id = item.invoice_id and invoice.status <> 'cancelled'
  where item.customer_po_id = customer_po.id and item.line_type = 'delivery'
) as delivered on true
cross join lateral (
  select count(*) as invoice_count,
         coalesce(sum(invoice.total_amount), 0) as invoiced_total,
         coalesce(sum(invoice.received_amount + invoice.withheld_amount), 0) as received_total,
         coalesce(sum(invoice.outstanding_amount), 0) as outstanding_total
  from public.v_invoices as invoice
  where invoice.customer_po_id = customer_po.id and invoice.status <> 'cancelled'
) as invoiced
where public.can_see_billing();

-- มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต (ทุกตำแหน่งเห็น · ไม่มียอดเงิน)
--   แถวต่อ PO ลูกค้าที่ยังเปิด + ต้องมีมัดจำ + ยังไม่ออกใบ/ยังไม่รับครบ · ใบสั่งผลิตที่ยังไม่เริ่มผลิตของ PO นั้น
create view public.v_deposit_holds
with (security_invoker = true)
as
select
  customer_po.id as customer_po_id,
  customer_po.document_number as customer_po_number,
  customer_po.customer_reference,
  customer_po.customer_id,
  customer.name as customer_name,
  customer_po.requested_delivery_date,
  state.deposit_state,
  coalesce(orders.production_order_ids, '{}') as production_order_ids,
  orders.production_order_numbers,
  coalesce(orders.production_order_count, 0) as production_order_count
from public.customer_purchase_orders as customer_po
join public.customers as customer on customer.id = customer_po.customer_id
cross join lateral (select public.customer_po_deposit_state(customer_po.id) as deposit_state) as state
left join lateral (
  select array_agg(production_order.id order by production_order.document_number) as production_order_ids,
         string_agg(production_order.document_number, ', ' order by production_order.document_number) as production_order_numbers,
         count(*) as production_order_count
  from public.production_orders as production_order
  join public.customer_po_items as item on item.id = production_order.customer_po_item_id
  where item.customer_po_id = customer_po.id
    and production_order.status in ('draft', 'waiting_materials', 'ready_to_produce')
) as orders on true
where customer_po.status = 'open' and state.deposit_state in ('not_invoiced', 'unpaid');

-- เงินเข้า-ออก: เพิ่มใบเสร็จรับเงิน (RC)
create or replace view public.v_cash_movements
with (security_invoker = true)
as
select payment.id, 'in'::text as direction, payment.paid_on, payment.amount, payment.withholding_amount, payment.payment_method,
       payment.note, note.id as document_id, note.document_number, customer.contact_code as party_code,
       customer.name as party_name, payment.created_at
from public.billing_payments as payment
join public.billing_notes as note on note.id = payment.billing_note_id
join public.customers as customer on customer.id = note.customer_id
where payment.voided_at is null and public.can_see_billing()
union all
select payment.id, 'out'::text, payment.paid_on, payment.amount, 0, payment.payment_method, payment.note,
       expense.id, expense.document_number, supplier.contact_code, supplier.name, payment.created_at
from public.expense_payments as payment
join public.expenses as expense on expense.id = payment.expense_id
join public.suppliers as supplier on supplier.id = expense.supplier_id
where payment.voided_at is null and public.can_see_billing()
union all
select receipt.id, 'in'::text, receipt.received_on, receipt.amount, receipt.withholding_amount, receipt.payment_method,
       receipt.note, receipt.id, receipt.document_number, customer.contact_code, customer.name, receipt.created_at
from public.receipts as receipt
join public.customers as customer on customer.id = receipt.customer_id
where receipt.voided_at is null and public.can_see_billing();

-- ส่งออกรายการขาย FlowAccount: เลขอ้างอิง = ใบแจ้งหนี้ IV (ใบวางบิลเดิมที่ไม่มีใบแจ้งหนี้ = BN เหมือนเดิม)
--   หักมัดจำ/งวดล่วงหน้า → ช่อง "ส่วนลด (บาท)" กระจายตามสัดส่วนค่าสินค้าแต่ละแถว (แถวสุดท้ายรับเศษ)
--   ตัวอย่าง: 2 แถว 30,000 + 20,000 หัก 25,000 → ส่วนลด 15,000 + 10,000
--   งวดมัดจำ/ก่อนส่ง (ไม่มี SKU) → ชื่อรายการ = คำอธิบายงวด · หน่วย "งวด" · จำนวน 1
drop view public.v_sales_export_rows;
create view public.v_sales_export_rows
with (security_invoker = true)
as
with invoice_lines as (
  select
    item.*,
    invoice.advance_deduction,
    row_number() over (partition by item.invoice_id order by item.sort_order, item.id) as line_number,
    count(*) over (partition by item.invoice_id) as line_total,
    case when invoice.goods_amount > 0 then round(invoice.advance_deduction * item.amount / invoice.goods_amount, 2) else 0 end
      as share
  from public.v_invoice_items as item
  join public.invoices as invoice on invoice.id = item.invoice_id
),
invoice_lines_with_discount as (
  select invoice_lines.*,
         case when line_number = line_total
              then advance_deduction - (sum(share) over (partition by invoice_id) - share)
              else share end as discount
  from invoice_lines
)
select
  'billing_note'::text as source_type,
  note.id as document_id,
  note.id as billing_note_id,
  null::uuid as invoice_id,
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
  item.base_units::numeric as quantity,
  item.unit_price,
  0::numeric as discount,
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
where note.status <> 'cancelled' and note.invoice_count = 0 and public.can_see_billing()
union all
select
  'invoice'::text,
  invoice.id,
  null::uuid,
  invoice.id,
  invoice.document_number,
  invoice.status,
  invoice.invoiced_on,
  invoice.vat_percent,
  invoice.document_number,
  concat_ws(' · ',
    case invoice.invoice_type when 'deposit' then 'ใบแจ้งหนี้เงินมัดจำ' when 'pre_delivery' then 'ใบแจ้งหนี้งวดก่อนส่ง'
         else 'ใบแจ้งหนี้' end,
    invoice.customer_po_number,
    'ใบส่งของ ' || invoice.delivery_note_numbers,
    case when invoice.advance_deduction > 0 then 'หักมัดจำ/งวดล่วงหน้า ' || invoice.advance_deduction || ' บาท' end),
  line.line_number,
  line.sku_code,
  coalesce(line.sku_name, line.description),
  coalesce(line.unit_name, 'งวด'),
  case when line.line_type = 'delivery' then 'Lot ' || line.lot_number || ' · ' || line.delivery_note_number
       else line.description end,
  coalesce(line.base_units, 1)::numeric,
  coalesce(line.unit_price, line.amount),
  line.discount,
  line.amount - line.discount,
  customer.contact_code,
  customer.name,
  customer.tax_id,
  coalesce(nullif(btrim(customer.billing_address), ''), customer.address),
  customer.branch_code,
  exists (select 1 from public.flowaccount_contact_exports as exported
          where exported.contact_kind = 'customer' and exported.contact_id = customer.id),
  case when invoice.status = 'paid' then invoice.last_received_on end,
  case when invoice.status = 'paid' then (
    select case last_receipt.payment_method
             when 'transfer' then settings.channel_transfer when 'cash' then settings.channel_cash
             when 'cheque' then settings.channel_cheque else settings.channel_other end
    from public.receipt_allocations as allocation
    join public.receipts as last_receipt on last_receipt.id = allocation.receipt_id and last_receipt.voided_at is null,
    public.accounting_settings as settings
    where allocation.invoice_id = invoice.id
    order by last_receipt.received_on desc, last_receipt.created_at desc limit 1) end,
  invoice.notes,
  trim(concat_ws(' · ', 'ERP ' || invoice.document_number,
    case when invoice.withheld_amount > 0 then 'ลูกค้าหัก ณ ที่จ่าย ' || invoice.withheld_amount || ' บาท' end,
    case when invoice.status = 'partially_paid' then 'รับแล้วบางส่วน ' || invoice.received_amount || ' บาท' end)),
  invoice.flowaccount_export_id,
  export_row.created_at
from public.v_invoices as invoice
join invoice_lines_with_discount as line on line.invoice_id = invoice.id
join public.customers as customer on customer.id = invoice.customer_id
left join public.flowaccount_exports as export_row on export_row.id = invoice.flowaccount_export_id
where invoice.status <> 'cancelled' and public.can_see_billing();

do $$
declare
  view_name text;
begin
  foreach view_name in array array['v_invoices', 'v_invoice_items', 'v_invoice_advance_deductions', 'v_receipts',
    'v_receipt_allocations', 'v_billing_note_invoices', 'v_billing_notes', 'v_receivable_documents', 'v_customer_balances',
    'v_customer_po_balances', 'v_deposit_holds', 'v_cash_movements', 'v_sales_export_rows'] loop
    execute format('revoke all on public.%I from anon, public', view_name);
    execute format('grant select on public.%I to authenticated', view_name);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------
-- ปรับรายงาน/Dashboard/สรุป LINE ให้นับใบแจ้งหนี้
-- ---------------------------------------------------------------------
-- Dashboard การเงิน: ยอดขาย/ลูกหนี้จากใบแจ้งหนี้ + ใบวางบิลเดิม (ไม่นับซ้ำ)
CREATE OR REPLACE FUNCTION public.dashboard_finance(period_start date, period_end date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with bills as (
    select * from public.v_receivable_documents where status <> 'cancelled'
  ),
  open_expenses as (
    select * from public.v_expenses where status in ('approved', 'partially_paid')
  ),
  previous_month as (
    select (date_trunc('month', public.thai_today()) - interval '1 month')::date as month_start
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'sales', (select coalesce(sum(subtotal), 0) from bills where billed_on between period_start and period_end),
      'receivables', (select coalesce(sum(outstanding_amount), 0) from bills),
      'receivables_overdue', (select coalesce(sum(outstanding_amount), 0) from bills where days_until_due < 0),
      'payables_due_7_days', (select coalesce(sum(outstanding_amount), 0) from open_expenses
                              where due_date <= public.thai_today() + 7),
      'expenses', (select coalesce(sum(total_amount), 0) from public.v_expenses
                   where status not in ('rejected', 'cancelled')
                     and expense_date between period_start and period_end),
      -- ปิดเดือนก่อนแล้วหรือยัง: 1 = ปิดแล้ว · 0 = ยัง (ตัวอย่าง: วันนี้ 2 ธ.ค. → ดูเดือน พ.ย.)
      'previous_month_closed', (select case when exists (
                                  select 1 from public.accounting_periods as period, previous_month
                                  where period.period_month = previous_month.month_start and period.status = 'closed')
                                then 1 else 0 end)
    ),
    'charts', jsonb_build_object(
      -- ยอดขาย 6 เดือนล่าสุดถึงเดือนของวันจบ (ก่อน VAT)
      'sales_by_month', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', to_char(month_start, 'YYYY-MM'), 'value', (
          select coalesce(sum(subtotal), 0) from bills
          where billed_on >= month_start and billed_on < month_start + interval '1 month')) order by month_start)
        from generate_series(date_trunc('month', period_end) - interval '5 months', date_trunc('month', period_end),
                             interval '1 month') as month_start)),
      'receivable_aging', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', bucket, 'value', amount) order by sort_order)
        from (
          select bucket, sort_order, coalesce(sum(outstanding_amount), 0) as amount
          from (values ('not_due', 1), ('1_30', 2), ('31_60', 3), ('61_90', 4), ('over_90', 5)) as buckets(bucket, sort_order)
          left join bills on bills.outstanding_amount > 0 and buckets.bucket = case
              when bills.days_until_due >= 0 then 'not_due'
              when bills.days_until_due >= -30 then '1_30'
              when bills.days_until_due >= -60 then '31_60'
              when bills.days_until_due >= -90 then '61_90'
              else 'over_90' end
          group by bucket, sort_order
        ) as grouped)),
      'expenses_by_category', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', category_name, 'value', amount) order by amount desc)
        from (
          select category_name, sum(amount) as amount from public.v_expense_category_totals
          where month between date_trunc('month', period_start)::date and period_end
          group by category_name
          order by amount desc
          limit 8
        ) as grouped))
    )
  )
$function$;

-- Dashboard ภาพรวม: ยอดขายจากใบแจ้งหนี้ + ใบวางบิลเดิม
CREATE OR REPLACE FUNCTION public.dashboard_overview(period_start date, period_end date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with closed as (
    select * from public.batch_closures
    where (closed_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  ),
  shipped as (
    select item.base_units, (note.dispatched_at at time zone 'Asia/Bangkok')::date as dispatched_on
    from public.delivery_note_items as item
    join public.delivery_notes as note on note.id = item.delivery_note_id
    where note.dispatched_at is not null and note.status in ('in_transit', 'delivered')
      and (note.dispatched_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  )
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'produced_units', (select coalesce(sum(produced_units), 0) from closed),
      'shipped_units', (select coalesce(sum(base_units), 0) from shipped),
      'average_yield', (select round(100.0 * sum(produced_units) / nullif(sum(target_units), 0), 2) from closed),
      'sales', case when public.can_see_billing() then
                 (select coalesce(sum(subtotal), 0) from public.v_receivable_documents
                  where status <> 'cancelled' and billed_on between period_start and period_end) end,
      'gross_profit', case when public.can_see_sales_and_finance() then
                        (select coalesce(sum(gross_profit), 0) from public.finance_sku_margins(period_start, period_end)) end,
      'total_pending',
        (select count(*) from public.purchase_orders where status = 'pending_approval')
        + (select count(*) from public.plan_reschedule_requests where status = 'pending')
        + (select count(*) from public.stock_adjustments where status = 'pending_approval')
        + (select count(*) from public.v_qc_queue)
        + (select count(*) from public.material_requisitions where status = 'requested')
        + (select count(*) from public.delivery_notes where status = 'pending_release')
        + (select count(*) from public.production_issues where status = 'open')
    ),
    'charts', jsonb_build_object(
      'produced_per_day', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select coalesce(sum(produced_units), 0) from closed
          where (closed.closed_at at time zone 'Asia/Bangkok')::date = day::date)) order by day)
        from generate_series(period_start, least(period_end, period_start + 30), interval '1 day') as day)),
      'shipped_per_day', public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', day::date, 'value', (
          select coalesce(sum(base_units), 0) from shipped where shipped.dispatched_on = day::date)) order by day)
        from generate_series(period_start, least(period_end, period_start + 30), interval '1 day') as day)),
      'pending_by_department', jsonb_build_array(
        jsonb_build_object('key', 'purchasing', 'value',
          (select count(*) from public.purchase_orders where status = 'pending_approval')),
        jsonb_build_object('key', 'planner', 'value',
          (select count(*) from public.plan_reschedule_requests where status = 'pending')),
        jsonb_build_object('key', 'warehouse', 'value',
          (select count(*) from public.stock_adjustments where status = 'pending_approval')
          + (select count(*) from public.material_requisitions where status = 'requested')),
        jsonb_build_object('key', 'qc', 'value', (select count(*) from public.v_qc_queue)),
        jsonb_build_object('key', 'production', 'value',
          (select count(*) from public.production_issues where status = 'open')),
        jsonb_build_object('key', 'packing', 'value',
          (select count(*) from public.delivery_notes where status = 'pending_release'))
      ),
      'profit_by_sku', case when public.can_see_sales_and_finance() then public.dashboard_rows((
        select jsonb_agg(jsonb_build_object('key', sku_code, 'value', gross_profit) order by gross_profit desc)
        from (
          select sku_code, gross_profit from public.finance_sku_margins(period_start, period_end)
          where gross_profit is not null
          order by gross_profit desc
          limit 8
        ) as grouped)) else '[]'::jsonb end
    )
  )
$function$;

-- สรุป LINE 08:00: ครบกำหนด/เกินกำหนด นับใบแจ้งหนี้ + ใบวางบิลเดิม
CREATE OR REPLACE FUNCTION public.line_daily_sections(target_date date)
 RETURNS TABLE(event_type text, label text, item_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select * from (values
    ('purchase_order_pending_approval', 'PO ซื้อรออนุมัติ',
      (select count(*) from public.purchase_orders where status = 'pending_approval')),
    ('delivery_today', 'ของเข้าวันนี้ (นัดส่ง)',
      (select count(*) from public.purchase_order_deliveries where status = 'scheduled' and expected_date = target_date)),
    ('goods_received_awaiting_qc', 'Lot รอ QC',
      (select count(*) from public.lots where status = 'hold')),
    ('stock_below_reorder', 'สารต่ำกว่าจุดสั่ง',
      (select count(*) from public.v_material_stock where is_below_reorder)),
    ('requisition_created', 'ใบเบิกรอจ่าย',
      (select count(*) from public.material_requisitions where status = 'requested')),
    ('stock_adjustment_pending', 'ขอปรับยอดสต็อกรออนุมัติ',
      (select count(*) from public.stock_adjustments where status = 'pending_approval')),
    ('non_po_receipt_pending', 'รับเข้าไม่มี PO รออนุมัติ',
      (select count(*) from public.non_po_receipts where status = 'pending_approval')),
    ('fg_dispatch_pending', 'ขอส่งออก FG รออนุมัติ',
      (select count(*) from public.fg_dispatch_requests where status = 'pending_approval')),
    ('batch_step_started', 'Batch กำลังผลิต',
      (select count(*) from public.production_batches where status in ('weighing', 'mixing', 'filling'))),
    ('batch_step_finished', 'ขั้นผลิตรอ QC',
      (select count(*) from public.batch_steps where status = 'qc_pending')),
    ('production_order_completed', 'ใบสั่งผลิตรอแพ็ค',
      (select count(*) from public.v_packing_queue)),
    ('delivery_pending_release', 'ใบส่งของรออนุมัติปล่อย',
      (select count(*) from public.delivery_notes where status = 'pending_release')),
    ('delivery_released', 'ใบส่งของรอออกรถ',
      (select count(*) from public.delivery_notes where status = 'released')),
    ('delivery_released', 'ใบส่งของกำลังส่ง',
      (select count(*) from public.delivery_notes where status = 'in_transit')),
    ('expense_pending_approval', 'ค่าใช้จ่ายรออนุมัติ',
      (select count(*) from public.expenses where status = 'pending_approval')),
    ('payment_due_soon', 'ใบแจ้งหนี้/ใบวางบิลครบกำหนดชำระใน 3 วัน',
      (select count(*) from public.receivable_due_dates() where status in ('billed', 'partially_paid')
         and due_date between target_date and target_date + 3)),
    ('payment_overdue', 'ใบแจ้งหนี้/ใบวางบิลเกินกำหนดชำระ',
      (select count(*) from public.receivable_due_dates() where status in ('billed', 'partially_paid') and due_date < target_date)),
    ('payable_due', 'เจ้าหนี้ครบกำหนดจ่ายใน 7 วัน/เกินกำหนด',
      (select count(*) from public.expenses where status in ('approved', 'partially_paid') and due_date <= target_date + 7)),
    ('accounting_month_reminder', 'ยังไม่ปิดเดือน ' || to_char(date_trunc('month', target_date) - interval '1 month', 'MM/YYYY'),
      (select case when public.is_month_locked((date_trunc('month', target_date) - interval '1 month')::date) then 0 else 1 end)::bigint)
  ) as section (event_type, label, item_count)
$function$;

-- กำไรขั้นต้นต่อ SKU: รวมใบแจ้งหนี้ตามใบส่งของ
CREATE OR REPLACE FUNCTION public.finance_sku_margins(period_start date, period_end date)
 RETURNS TABLE(sku_id uuid, sku_code text, sku_name text, units_sold numeric, sales_amount numeric, average_price numeric, cost_per_unit numeric, cost_amount numeric, units_without_cost numeric, gross_profit numeric, margin_percent numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    union all
    -- ใบแจ้งหนี้ตามใบส่งของ (ชุด 26) · ยอดขาย = ค่าสินค้าก่อนหักมัดจำ (มัดจำเป็นเงินรับล่วงหน้า ไม่ใช่ส่วนลด)
    select item.sku_id, item.base_units, item.amount, order_costs.unit_cost
    from public.invoice_items as item
    join public.invoices as invoice on invoice.id = item.invoice_id
    join public.delivery_note_items as delivery_item on delivery_item.id = item.delivery_note_item_id
    join public.lots as lot on lot.id = delivery_item.lot_id
    left join order_costs on order_costs.production_order_id = lot.production_order_id
    where item.line_type = 'delivery' and invoice.status <> 'cancelled'
      and invoice.invoiced_on between period_start and period_end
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
$function$;

-- ยอดยกมา: ลูกหนี้จากใบแจ้งหนี้ + ใบวางบิลเดิม
CREATE OR REPLACE FUNCTION public.opening_balance_report(as_of date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
      and not exists (select 1 from public.billing_note_invoices as link where link.billing_note_id = note.id)
    union all
    -- ใบแจ้งหนี้ (ชุด 26) · ยอดรับจากใบเสร็จถึงวันที่
    select jsonb_build_object(
      'document_number', invoice.document_number, 'customer_name', customer.name, 'contact_code', customer.contact_code,
      'billed_on', invoice.invoiced_on, 'due_date', invoice.due_date, 'total_amount', invoice.total_amount,
      'settled_amount', coalesce(settled.amount, 0),
      'outstanding_amount', invoice.total_amount - coalesce(settled.amount, 0))
    from public.invoices as invoice
    join public.customers as customer on customer.id = invoice.customer_id
    left join lateral (
      select sum(allocation.amount + allocation.withholding_amount) as amount
      from public.receipt_allocations as allocation
      join public.receipts as receipt on receipt.id = allocation.receipt_id
      where allocation.invoice_id = invoice.id and receipt.received_on <= as_of
        and (receipt.voided_at is null or receipt.voided_at >= cutoff)
    ) as settled on true
    where invoice.invoiced_on <= as_of and (invoice.status <> 'cancelled' or invoice.cancelled_at >= cutoff)
      and invoice.total_amount - coalesce(settled.amount, 0) > 0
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
$function$;

-- ปิดเดือน: ไฟล์ขายตอนนี้มีทั้งใบแจ้งหนี้ (IV) และใบวางบิลเดิม → พารามิเตอร์ billing_note_ids รับ "id เอกสาร" ทั้งสองชนิด
--   (ชื่อพารามิเตอร์คงเดิมเพื่อไม่ให้หน้าจอเดิมพัง) · ทำเครื่องหมายส่งออกผ่าน record_sales_export_documents
--   ตัวอย่าง: เดือน 12/2026 มี IV-2026-0001, IV-2026-0002 และ BN-2026-0010 (ก่อนชุด 26) → ทั้ง 3 ใบถูกผูกกับไฟล์ขายเดียวกัน
create or replace function public.close_accounting_period(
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
  document_ids uuid[] := array_remove(coalesce(billing_note_ids, '{}'), null);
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
  if coalesce(array_length(document_ids, 1), 0) > 0 then
    perform public.record_sales_export_documents(document_ids, 'FlowAccount-Sales-' || to_char(month_start, 'YYYY-MM') || '.xlsx',
      (select count(*)::integer from public.billing_note_items where billing_note_id = any (document_ids))
        + (select count(*)::integer from public.invoice_items where invoice_id = any (document_ids)),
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
  ('202612201000', 'invoices_receipts_deposits')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612201000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
