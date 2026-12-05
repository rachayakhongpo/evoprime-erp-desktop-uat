-- =====================================================================
-- MIGRATIONS-17 — ชุดที่ 17: เฟส 4 · ค้นหากลาง · แท็กเอกสาร · ย้อนรอย Lot ไป-กลับ · ข้อความ LINE 100 ตัวอักษร · ผู้จัดการอ่านประวัติ LINE
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → เสร็จ ไม่ต้องทำอะไรต่อ
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612111000_search_tags_trace.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000')) <> 29 then
    raise exception 'ต้องรัน MIGRATIONS-16-line-notifications.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612111000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612111000_search_tags_trace.sql
-- #####################################################################

-- =====================================================================
-- Migration 30 (ชุด 17): ค้นหากลาง · แท็กเอกสาร · ย้อนรอย Lot — เฟส 4 PR #23 (+ คำตอบ PR #22 ข้อ 5-6)
--   1) enqueue_notification(): ตัดข้อความที่ 100 ตัวอักษร (เดิม 300) · ยังปิดชื่อสารจริงเหมือนเดิม
--   2) ผู้จัดการโรงงานอ่านประวัติการแจ้งเตือน LINE ได้ (ตั้งค่ายังเป็นของผู้บริหาร)
--   3) document_tags + can_see_entity(): แท็กตั้งเองบนเอกสาร/Lot — เห็น/ติดแท็กได้เฉพาะเอกสารที่ตัวเองมีสิทธิ์เห็น
--   4) describe_entity() + global_search(): ค้นหาเลขเอกสารทุกชนิด ลูกค้า SKU Lot Supplier ชื่อสาร (ตามสิทธิ์) แท็ก (#แท็ก)
--   5) trace_lot(): ย้อนรอย Lot ไป-กลับ (FG ↔ Batch ↔ Lot วัตถุดิบ ↔ PO/Supplier/ใบรับของ/QC ↔ ใบส่งของ/ลูกค้า) + เส้นเวลา
-- กติกาสำคัญ: ฟังก์ชันค้นหา/ย้อนรอยเป็น security invoker → ใช้สิทธิ์ (RLS) ของผู้ค้นหาเอง
--   ไม่มีสิทธิ์เห็นชื่อสาร = เห็นแค่รหัส M-0001 · ไม่มีสิทธิ์เห็นใบวางบิล/ค่าใช้จ่าย = ค้นไม่เจอ
-- ถอยกลับ: supabase/rollbacks/202612111000_search_tags_trace.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ข้อความ LINE ตัดที่ 100 ตัวอักษร (คำตอบ PR #22 ข้อ 5)
-- ---------------------------------------------------------------------
create or replace function public.enqueue_notification(event_type text, document_number text default null, link text default null,
                                                       message text default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  rule public.notification_rules;
  masked text := public.mask_secret_text(nullif(btrim(message), ''));
  clean_message text;
  clean_document text := left(nullif(btrim(document_number), ''), 60);
  clean_link text := nullif(btrim(link), '');
  saved_id uuid;
begin
  if not public.is_active_staff() then
    raise exception 'เฉพาะพนักงานที่ใช้งานได้' using errcode = 'insufficient_privilege';
  end if;
  select * into rule from public.notification_rules where notification_rules.event_type = enqueue_notification.event_type;
  if rule.event_type is null or rule.kind <> 'instant' then
    raise exception 'ไม่รู้จักเหตุการณ์แจ้งเตือน %', enqueue_notification.event_type using errcode = 'check_violation';
  end if;
  if clean_link is not null and clean_link !~ '^#/' then
    raise exception 'ลิงก์ต้องเป็นลิงก์ในระบบ (#/...)' using errcode = 'check_violation';
  end if;
  if not rule.is_enabled then
    return null;
  end if;
  -- ปิดชื่อสารก่อนแล้วค่อยตัด (กันชื่อสารถูกตัดครึ่งจนหลุดการปิด) · ยาวเกิน 100 → 99 ตัว + …
  clean_message := case when length(masked) > 100 then left(masked, 99) || '…' else masked end;
  insert into public.notifications (event_type, document_number, link, message, dedupe_key, created_by)
  values (rule.event_type, clean_document, clean_link, clean_message,
          rule.event_type || ':' || coalesce(clean_document, '') || ':' || md5(coalesce(clean_message, '') || coalesce(clean_link, ''))
            || ':' || to_char(now() at time zone 'Asia/Bangkok', 'YYYY-MM-DD'),
          auth.uid())
  on conflict (dedupe_key) do nothing
  returning id into saved_id;
  return saved_id;
end;
$$;

-- ---------------------------------------------------------------------
-- 2) ผู้จัดการโรงงานอ่านประวัติ LINE (อ่านอย่างเดียว · คำตอบ PR #22 ข้อ 6)
-- ---------------------------------------------------------------------
create policy notifications_select_manager on public.notifications
  for select to authenticated using (public.has_position('factory_manager'));
create policy notification_deliveries_select_manager on public.notification_deliveries
  for select to authenticated using (public.has_position('factory_manager'));
create policy notification_rules_select_manager on public.notification_rules
  for select to authenticated using (public.has_position('factory_manager'));
-- ชื่อกลุ่มในประวัติ (Group ID ไม่ได้แสดงในหน้าประวัติ — แก้ไม่ได้)
create policy line_groups_select_manager on public.line_groups
  for select to authenticated using (public.has_position('factory_manager'));

-- ---------------------------------------------------------------------
-- 3) แท็กเอกสาร
-- ---------------------------------------------------------------------
-- ชนิดเอกสารที่ติดแท็ก/ค้นหาได้ → ตาราง
create function public.entity_table(entity_type text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case entity_type
    when 'production_order' then 'production_orders'
    when 'customer_po' then 'customer_purchase_orders'
    when 'purchase_request' then 'purchase_requests'
    when 'purchase_order' then 'purchase_orders'
    when 'requisition' then 'material_requisitions'
    when 'batch' then 'production_batches'
    when 'goods_receipt' then 'goods_receipts'
    when 'non_po_receipt' then 'non_po_receipts'
    when 'delivery_note' then 'delivery_notes'
    when 'billing_note' then 'billing_notes'
    when 'expense' then 'expenses'
    when 'lot' then 'lots'
    when 'customer' then 'customers'
    when 'sku' then 'skus'
    when 'material' then 'materials'
    when 'supplier' then 'suppliers'
  end
$$;

-- ผู้ใช้คนนี้เห็นเอกสารนี้ไหม (ตาม RLS ของตารางนั้น — security invoker)
create function public.can_see_entity(entity_type text, entity_id uuid)
returns boolean
language plpgsql
stable
set search_path = ''
as $$
declare
  table_name text := public.entity_table(entity_type);
  visible boolean;
begin
  if table_name is null or entity_id is null then
    return false;
  end if;
  execute format('select exists (select 1 from public.%I where id = $1)', table_name) into visible using entity_id;
  return visible;
end;
$$;

create table public.document_tags (
  id uuid primary key default gen_random_uuid(),
  entity_type text not null check (public.entity_table(entity_type) is not null),
  entity_id uuid not null,
  -- ตั้งเองได้ ≤ 30 ตัวอักษร ไม่มี # และช่องว่างซ้อน · ตัวอย่าง: "ด่วน", "ลูกค้ารายใหญ่", "รอ COA"
  tag text not null check (tag = btrim(tag) and length(tag) between 1 and 30 and tag !~ '[#,]' and tag !~ '\s{2,}'),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.document_tags is 'แท็กที่ผู้ใช้ตั้งเองบนเอกสาร/Lot/ข้อมูลหลัก — เห็นได้เฉพาะเอกสารที่มีสิทธิ์เห็น';
create unique index document_tags_unique_idx on public.document_tags (entity_type, entity_id, lower(tag));
create index document_tags_tag_idx on public.document_tags (lower(tag));
create trigger document_tags_set_audit_columns before insert or update on public.document_tags
  for each row execute function public.set_audit_columns();
create trigger document_tags_write_audit_log after insert or update or delete on public.document_tags
  for each row execute function public.write_audit_log();
alter table public.document_tags enable row level security;
revoke all on public.document_tags from anon;
create policy document_tags_select on public.document_tags for select to authenticated
  using (public.is_active_staff() and public.can_see_entity(entity_type, entity_id));
create policy document_tags_insert on public.document_tags for insert to authenticated
  with check (public.is_active_staff() and public.can_see_entity(entity_type, entity_id));
-- ลบได้: คนติดแท็กเอง หรือผู้บริหาร
create policy document_tags_delete on public.document_tags for delete to authenticated
  using (public.is_active_staff() and (created_by = auth.uid() or public.has_position('executive')));

-- แท็กทั้งหมดที่ผู้ใช้เห็น + จำนวนเอกสาร (หน้าค้นหา · กรองตามแท็ก)
create view public.v_tag_counts
with (security_invoker = true)
as
select min(tag) as tag, count(*) as document_count
from public.document_tags
group by lower(tag);

-- ---------------------------------------------------------------------
-- 4) ค้นหากลาง
-- ---------------------------------------------------------------------
-- หัวเรื่อง/รายละเอียด/ลิงก์ของเอกสาร 1 รายการ (ไม่มีสิทธิ์เห็น = ไม่คืนแถว)
create function public.describe_entity(entity_type text, entity_id uuid)
returns table (title text, subtitle text, link text)
language plpgsql
stable
set search_path = ''
as $$
begin
  case entity_type
    when 'production_order' then
      return query select record.document_number, concat_ws(' · ', 'ใบสั่งผลิต', sku.code || ' ' || sku.name, record.status),
                          '#/production-orders/' || record.id
        from public.production_orders as record left join public.skus as sku on sku.id = record.sku_id where record.id = entity_id;
    when 'customer_po' then
      return query select record.document_number, concat_ws(' · ', 'PO ลูกค้า', customer.name, record.customer_reference),
                          '#/customer-pos/' || record.id
        from public.customer_purchase_orders as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'purchase_request' then
      return query select record.document_number, concat_ws(' · ', 'ใบขอซื้อ', record.status), '#/purchasing/requests/' || record.id
        from public.purchase_requests as record where record.id = entity_id;
    when 'purchase_order' then
      return query select record.document_number, concat_ws(' · ', 'PO ซื้อ', supplier.name, record.status), '#/purchasing/orders/' || record.id
        from public.purchase_orders as record left join public.suppliers as supplier on supplier.id = record.supplier_id
        where record.id = entity_id;
    when 'requisition' then
      return query select record.document_number, concat_ws(' · ', 'ใบเบิก', record.status), '#/requisitions/' || record.id
        from public.material_requisitions as record where record.id = entity_id;
    when 'batch' then
      return query select record.batch_number, concat_ws(' · ', 'Batch', record.status), '#/batches/' || record.id
        from public.production_batches as record where record.id = entity_id;
    when 'goods_receipt' then
      return query select record.document_number, concat_ws(' · ', 'ใบรับของ', purchase_order.document_number, record.status),
                          '#/purchasing/orders/' || record.purchase_order_id
        from public.goods_receipts as record left join public.purchase_orders as purchase_order on purchase_order.id = record.purchase_order_id
        where record.id = entity_id;
    when 'non_po_receipt' then
      return query select record.document_number, concat_ws(' · ', 'รับเข้าไม่มี PO', record.status), '#/warehouse/non-po/' || record.id
        from public.non_po_receipts as record where record.id = entity_id;
    when 'delivery_note' then
      return query select record.document_number, concat_ws(' · ', 'ใบส่งของ', customer.name, record.status), '#/shipping/' || record.id
        from public.delivery_notes as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'billing_note' then
      return query select record.document_number, concat_ws(' · ', 'ใบวางบิล', customer.name, record.status), '#/billing/' || record.id
        from public.billing_notes as record left join public.customers as customer on customer.id = record.customer_id
        where record.id = entity_id;
    when 'expense' then
      return query select record.document_number, concat_ws(' · ', 'ค่าใช้จ่าย', supplier.name, record.status), '#/expenses/' || record.id
        from public.expenses as record left join public.suppliers as supplier on supplier.id = record.supplier_id
        where record.id = entity_id;
    when 'lot' then
      return query select record.lot_number,
                          concat_ws(' · ', case record.lot_kind when 'fg' then 'Lot FG' else 'Lot วัตถุดิบ' end,
                                    coalesce(material.code || coalesce(' ' || secret.name, ''), sku.code || ' ' || sku.name), record.status),
                          '#/stock/lots/' || record.id
        from public.lots as record
        left join public.materials as material on material.id = record.material_id
        left join public.material_secrets as secret on secret.material_id = record.material_id
        left join public.skus as sku on sku.id = record.sku_id
        where record.id = entity_id;
    when 'customer' then
      return query select record.name, concat_ws(' · ', 'ลูกค้า', record.contact_code), '#/settings/data/customers/' || record.id
        from public.customers as record where record.id = entity_id;
    when 'sku' then
      return query select record.code || ' ' || record.name, 'SKU', '#/settings/data/skus/' || record.id
        from public.skus as record where record.id = entity_id;
    when 'material' then
      return query select record.code || coalesce(' ' || secret.name, ''), 'สาร/วัสดุ', '#/settings/data/materials/' || record.id
        from public.materials as record left join public.material_secrets as secret on secret.material_id = record.id
        where record.id = entity_id;
    when 'supplier' then
      return query select record.name, concat_ws(' · ', 'Supplier', record.contact_code), '#/settings/data/suppliers/' || record.id
        from public.suppliers as record where record.id = entity_id;
    else
      return;
  end case;
end;
$$;

-- ค้นหากลาง · ตัวอย่าง: 'BN-2026-0003' · 'ฟิตไลฟ์' · 'M-0017' · 'วิตามิน' (ผู้เห็นชื่อสารเท่านั้น) · '#ด่วน' (แท็ก)
--   ตรงทั้งคำมาก่อน → ขึ้นต้นด้วย → มีคำนั้นอยู่ · สูงสุด 50 รายการ (ชนิดละ 8)
create function public.global_search(search_text text)
returns table (entity_type text, entity_id uuid, title text, subtitle text, link text, match_rank integer)
language plpgsql
stable
set search_path = ''
as $$
declare
  query text := btrim(coalesce(search_text, ''));
  pattern text;
begin
  if length(query) < 2 then
    return;
  end if;
  if left(query, 1) = '#' then
    return query
      select tag_row.entity_type, tag_row.entity_id, described.title, described.subtitle, described.link, 0
      from public.document_tags as tag_row
      cross join lateral public.describe_entity(tag_row.entity_type, tag_row.entity_id) as described
      where lower(tag_row.tag) = lower(btrim(substr(query, 2)))
      order by tag_row.created_at desc
      limit 50;
    return;
  end if;
  pattern := '%' || replace(replace(replace(query, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  return query
  with candidates (entity_type, entity_id, matched) as (
    (select 'production_order', id, document_number from public.production_orders where document_number ilike pattern limit 8)
    union all (select 'customer_po', id, coalesce(document_number || ' ' || customer_reference, document_number) from public.customer_purchase_orders
               where document_number ilike pattern or customer_reference ilike pattern limit 8)
    union all (select 'purchase_request', id, document_number from public.purchase_requests where document_number ilike pattern limit 8)
    union all (select 'purchase_order', id, document_number from public.purchase_orders where document_number ilike pattern limit 8)
    union all (select 'requisition', id, document_number from public.material_requisitions where document_number ilike pattern limit 8)
    union all (select 'batch', id, batch_number from public.production_batches where batch_number ilike pattern limit 8)
    union all (select 'goods_receipt', id, document_number from public.goods_receipts where document_number ilike pattern limit 8)
    union all (select 'non_po_receipt', id, document_number from public.non_po_receipts where document_number ilike pattern limit 8)
    union all (select 'delivery_note', id, document_number from public.delivery_notes where document_number ilike pattern limit 8)
    union all (select 'billing_note', id, document_number from public.billing_notes where document_number ilike pattern limit 8)
    union all (select 'expense', id, document_number from public.expenses where document_number ilike pattern limit 8)
    union all (select 'lot', id, lot_number from public.lots where lot_number ilike pattern or supplier_lot_number ilike pattern limit 8)
    union all (select 'customer', id, name from public.customers where name ilike pattern or contact_code ilike pattern limit 8)
    union all (select 'sku', id, code from public.skus where code ilike pattern or name ilike pattern limit 8)
    union all (select 'material', material.id, material.code from public.materials as material
               left join public.material_secrets as secret on secret.material_id = material.id
               where material.code ilike pattern or secret.name ilike pattern limit 8)
    union all (select 'supplier', id, name from public.suppliers where name ilike pattern or contact_code ilike pattern limit 8)
  )
  select candidate.entity_type, candidate.entity_id, described.title, described.subtitle, described.link,
         case when lower(candidate.matched) = lower(query) then 0
              when candidate.matched ilike replace(replace(replace(query, '\', '\\'), '%', '\%'), '_', '\_') || '%' then 1
              else 2 end as match_rank
  from candidates as candidate
  cross join lateral public.describe_entity(candidate.entity_type, candidate.entity_id) as described
  order by 6, 3
  limit 50;
end;
$$;

-- ---------------------------------------------------------------------
-- 5) ย้อนรอย Lot (ไป-กลับ) + เส้นเวลา
-- ---------------------------------------------------------------------
-- คืน JSON: lot · origin (PO/Supplier/ใบรับของ หรือ ใบสั่งผลิต) · qc · inputs (Lot ที่ใช้ทำ Lot นี้) ·
--          outputs (Lot ที่ทำจาก Lot นี้) · deliveries (ส่งลูกค้าไหน) · timeline (เรียงเวลา)
--   วัตถุดิบ → ไป: Batch ที่ใช้ → Lot WIP-FG → Lot FG (แพ็ค) → ใบส่งของ/ลูกค้า
--   FG → กลับ: แพ็คจาก Lot WIP-FG → Batch → Lot วัตถุดิบ/บรรจุภัณฑ์ที่ชั่ง/ใช้ → PO/Supplier/QC ของ Lot นั้น
create function public.trace_lot(target_lot_id uuid)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  lot_row record;
  related_batches uuid[];
  fg_lots uuid[];
  result jsonb;
begin
  select lot.*, material.code as material_code, secret.name as material_name, material.stock_unit,
         sku.code as sku_code, sku.name as sku_name
  into lot_row
  from public.lots as lot
  left join public.materials as material on material.id = lot.material_id
  left join public.material_secrets as secret on secret.material_id = lot.material_id
  left join public.skus as sku on sku.id = lot.sku_id
  where lot.id = target_lot_id;
  if lot_row.id is null then
    raise exception 'ไม่พบ Lot (หรือไม่มีสิทธิ์ดู)' using errcode = 'no_data_found';
  end if;

  -- Batch ที่เกี่ยวข้อง: Lot วัตถุดิบ → Batch ที่ชั่ง/ใช้ · Lot WIP-FG → Batch ของมัน · Lot FG → Batch ของ WIP-FG ที่แพ็คเข้า
  select array_agg(distinct batch_id) into related_batches from (
    select step.batch_id from public.batch_weighings as weighing join public.batch_steps as step on step.id = weighing.batch_step_id
    where weighing.lot_id = target_lot_id
    union
    select step.batch_id from public.batch_packaging_uses as use_row join public.batch_steps as step on step.id = use_row.batch_step_id
    where use_row.lot_id = target_lot_id
    union
    select lot_row.production_batch_id where lot_row.production_batch_id is not null
    union
    select wip.production_batch_id from public.packing_runs as run
    join public.packing_run_sources as source on source.packing_run_id = run.id
    join public.lots as wip on wip.id = source.wip_fg_lot_id
    where run.fg_lot_id = target_lot_id and wip.production_batch_id is not null
  ) as batches;

  -- Lot FG ที่เกี่ยวข้อง: ตัวเอง (FG) หรือ FG ที่แพ็คจาก WIP-FG ของ Batch ที่เกี่ยวข้อง
  select array_agg(distinct fg_lot_id) into fg_lots from (
    select target_lot_id as fg_lot_id where lot_row.lot_kind = 'fg' and lot_row.production_batch_id is null
    union
    select run.fg_lot_id from public.packing_runs as run
    join public.packing_run_sources as source on source.packing_run_id = run.id
    join public.lots as wip on wip.id = source.wip_fg_lot_id
    where wip.production_batch_id = any (coalesce(related_batches, '{}')) and run.fg_lot_id is not null
  ) as fg;

  select jsonb_build_object(
    'lot', jsonb_build_object(
      'id', lot_row.id, 'lot_number', lot_row.lot_number, 'lot_kind', lot_row.lot_kind, 'status', lot_row.status,
      'item_code', coalesce(lot_row.material_code, lot_row.sku_code), 'item_name', coalesce(lot_row.material_name, lot_row.sku_name),
      'unit', coalesce(lot_row.stock_unit, 'ซอง'), 'received_at', lot_row.received_at, 'expiry_date', lot_row.expiry_date,
      'supplier_lot_number', lot_row.supplier_lot_number,
      'is_wip_fg', lot_row.production_batch_id is not null),
    'origin', (
      select jsonb_build_object(
        'purchase_order_id', purchase_order.id, 'purchase_order_number', purchase_order.document_number,
        'supplier_name', supplier.name, 'goods_receipt_number', receipt.document_number,
        'production_order_id', production_order.id, 'production_order_number', production_order.document_number)
      from (select 1) as anchor
      left join public.purchase_order_items as item on item.id = lot_row.purchase_order_item_id
      left join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
      left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
      left join public.goods_receipts as receipt on receipt.id = lot_row.goods_receipt_id
      left join public.production_orders as production_order on production_order.id = lot_row.production_order_id),
    'qc', coalesce((
      select jsonb_agg(jsonb_build_object('result', inspection.result, 'note', inspection.note, 'at', inspection.created_at,
                                          'by', coalesce(nullif(inspector.nickname, ''), inspector.full_name))
                       order by inspection.created_at)
      from public.qc_inspections as inspection
      left join public.profiles as inspector on inspector.id = inspection.created_by
      where inspection.lot_id = target_lot_id), '[]'::jsonb),
    'batches', coalesce((
      select jsonb_agg(jsonb_build_object('id', batch.id, 'batch_number', batch.batch_number, 'status', batch.status,
                                          'production_order_id', production_order.id,
                                          'production_order_number', production_order.document_number,
                                          'produced_units', closure.produced_units, 'yield_percent', closure.yield_percent,
                                          'closed_at', closure.closed_at)
                       order by batch.batch_number)
      from public.production_batches as batch
      join public.production_orders as production_order on production_order.id = batch.production_order_id
      left join public.batch_closures as closure on closure.batch_id = batch.id
      where batch.id = any (coalesce(related_batches, '{}'))), '[]'::jsonb),
    -- Lot วัตถุดิบ/บรรจุภัณฑ์ที่ใช้ใน Batch ที่เกี่ยวข้อง (ย้อนกลับ) — ไม่แสดงเมื่อเริ่มจาก Lot วัตถุดิบ
    'inputs', case when lot_row.lot_kind = 'material' then '[]'::jsonb else coalesce((
      select jsonb_agg(row_data order by row_data ->> 'batch_number', row_data ->> 'usage_kind', row_data ->> 'material_code')
      from (
        select jsonb_build_object('batch_number', batch.batch_number, 'usage_kind', usage_row.usage_kind,
                                  'lot_id', input_lot.id, 'lot_number', input_lot.lot_number,
                                  'material_code', material.code, 'material_name', secret.name, 'unit', material.stock_unit,
                                  'quantity', usage_row.quantity, 'supplier_name', supplier.name,
                                  'purchase_order_number', purchase_order.document_number,
                                  'goods_receipt_number', receipt.document_number,
                                  'qc_result', (select inspection.result from public.qc_inspections as inspection
                                                where inspection.lot_id = input_lot.id order by inspection.created_at desc limit 1)) as row_data
        from (
          select step.batch_id, 'สูตร'::text as usage_kind, weighing.lot_id, weighing.material_id, sum(weighing.weighed_quantity) as quantity
          from public.batch_weighings as weighing join public.batch_steps as step on step.id = weighing.batch_step_id
          where step.batch_id = any (coalesce(related_batches, '{}'))
          group by step.batch_id, weighing.lot_id, weighing.material_id
          union all
          select step.batch_id, 'บรรจุภัณฑ์', use_row.lot_id, use_row.material_id, sum(use_row.quantity)
          from public.batch_packaging_uses as use_row join public.batch_steps as step on step.id = use_row.batch_step_id
          where step.batch_id = any (coalesce(related_batches, '{}'))
          group by step.batch_id, use_row.lot_id, use_row.material_id
        ) as usage_row
        join public.production_batches as batch on batch.id = usage_row.batch_id
        left join public.lots as input_lot on input_lot.id = usage_row.lot_id
        left join public.materials as material on material.id = usage_row.material_id
        left join public.material_secrets as secret on secret.material_id = usage_row.material_id
        left join public.purchase_order_items as item on item.id = input_lot.purchase_order_item_id
        left join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
        left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
        left join public.goods_receipts as receipt on receipt.id = input_lot.goods_receipt_id
      ) as inputs), '[]'::jsonb) end,
    -- Lot FG ที่ทำจาก Lot นี้ (ไปข้างหน้า) — ไม่รวมตัวเอง
    'outputs', coalesce((
      select jsonb_agg(jsonb_build_object('lot_id', fg_lot.id, 'lot_number', fg_lot.lot_number, 'status', fg_lot.status,
                                          'sku_code', sku.code, 'sku_name', sku.name, 'received_at', fg_lot.received_at)
                       order by fg_lot.lot_number)
      from public.lots as fg_lot left join public.skus as sku on sku.id = fg_lot.sku_id
      where fg_lot.id = any (coalesce(fg_lots, '{}')) and fg_lot.id <> target_lot_id), '[]'::jsonb),
    -- ส่งลูกค้าไหน: ใบส่งของของ Lot FG ที่เกี่ยวข้อง
    'deliveries', coalesce((
      select jsonb_agg(jsonb_build_object('delivery_note_id', note.id, 'document_number', note.document_number,
                                          'customer_name', customer.name, 'status', note.status, 'lot_number', fg_lot.lot_number,
                                          'base_units', item.base_units, 'dispatched_at', note.dispatched_at,
                                          'delivered_at', note.delivered_at)
                       order by coalesce(note.dispatched_at, note.created_at))
      from public.delivery_note_items as item
      join public.delivery_notes as note on note.id = item.delivery_note_id and note.status <> 'cancelled'
      join public.lots as fg_lot on fg_lot.id = item.lot_id
      left join public.customers as customer on customer.id = note.customer_id
      where item.lot_id = any (coalesce(fg_lots, '{}'))), '[]'::jsonb),
    'timeline', coalesce((
      select jsonb_agg(event order by event ->> 'at')
      from (
        select jsonb_build_object('at', movement.created_at, 'kind', movement.movement_type,
                                  'text', case movement.movement_type
                                    when 'receive' then 'รับเข้า'
                                    when 'qc_release' then 'QC ผ่าน → คลังหลัก'
                                    when 'return_to_supplier' then 'ส่งคืน Supplier'
                                    when 'transfer' then 'ย้ายห้อง'
                                    when 'issue' then 'จ่ายเข้า WIP'
                                    when 'return' then 'คืนจาก WIP'
                                    when 'production_loss' then 'สูญเสียระหว่างผลิต'
                                    when 'adjust_in' then 'ปรับยอดเพิ่ม'
                                    when 'adjust_out' then 'ปรับยอดลด'
                                    when 'scrap' then 'ทิ้ง/ของเสีย'
                                    when 'fg_receive' then 'รับเข้าคลัง FG'
                                    when 'fg_dispatch' then 'ส่งออก FG'
                                    else movement.movement_type end
                                    || ' ' || trim(to_char(movement.quantity, 'FM999999990.####')) || ' '
                                    || coalesce(lot_row.stock_unit, 'ซอง')
                                    || coalesce(' · ' || nullif(btrim(movement.reason), ''), '')) as event
        from public.stock_movements as movement where movement.lot_id = target_lot_id
        union all
        select jsonb_build_object('at', inspection.created_at, 'kind', 'qc',
                                  'text', 'ตรวจ QC: ' || case inspection.result when 'passed' then 'ผ่าน' else 'ไม่ผ่าน' end
                                    || coalesce(' · ' || nullif(btrim(inspection.note), ''), ''))
        from public.qc_inspections as inspection where inspection.lot_id = target_lot_id
        union all
        select jsonb_build_object('at', closure.closed_at, 'kind', 'batch_closed',
                                  'text', 'ปิด Batch ' || batch.batch_number || ' · Yield ' || closure.yield_percent || '%')
        from public.batch_closures as closure join public.production_batches as batch on batch.id = closure.batch_id
        where closure.batch_id = any (coalesce(related_batches, '{}')) and closure.closed_at is not null
        union all
        select jsonb_build_object('at', run.created_at, 'kind', 'packed',
                                  'text', 'แพ็คเป็น ' || fg_lot.lot_number || ' (' || run.base_units || ' ซอง)')
        from public.packing_runs as run join public.lots as fg_lot on fg_lot.id = run.fg_lot_id
        where run.fg_lot_id = any (coalesce(fg_lots, '{}'))
        union all
        select jsonb_build_object('at', coalesce(note.delivered_at, note.dispatched_at), 'kind', 'delivered',
                                  'text', case when note.delivered_at is not null then 'ส่งถึง ' else 'ออกรถ ' end
                                    || coalesce(customer.name, '') || ' · ' || note.document_number)
        from public.delivery_note_items as item
        join public.delivery_notes as note on note.id = item.delivery_note_id
        left join public.customers as customer on customer.id = note.customer_id
        where item.lot_id = any (coalesce(fg_lots, '{}')) and coalesce(note.delivered_at, note.dispatched_at) is not null
      ) as events), '[]'::jsonb)
  ) into result;
  return result;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.can_see_entity(text, uuid)',
    'public.describe_entity(text, uuid)',
    'public.global_search(text)',
    'public.trace_lot(uuid)'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;
revoke all on public.v_tag_counts from anon, public;
grant select on public.v_tag_counts to authenticated;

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
  ('202612111000', 'search_tags_trace')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612111000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
