-- =====================================================================
-- MIGRATIONS-25 — ชุดที่ 25: R&D พัฒนาสูตร (รอบทดลอง · ต้นทุนประมาณการ · อนุมัติ→BOM ร่าง · เบิกสารทดลอง) + วางแผนทำร่าง QT · คัดลอก QT · อัปเดตราคาตกลง · LINE ผู้บริหาร
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → R&D/ผู้บริหาร: เมนู R&D (ตั้งค่า → งานพัฒนาสูตร R&D)
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612191000_rd_projects_quotation_answers.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000')) <> 37 then
    raise exception 'ต้องรัน MIGRATIONS-24-quotations-mg-units.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612191000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612191000_rd_projects_quotation_answers.sql
-- #####################################################################

-- =====================================================================
-- Migration 38 (ชุด 25): R&D พัฒนาสูตร + คำตอบ PR #31 (ใบเสนอราคา)
--   ก) คำตอบ PR #31
--     1) วางแผนทำ/แก้ "ร่าง" ใบเสนอราคาได้ (เห็นใบเสนอราคา + ราคาตกลงเพื่อกรอกราคา) · ส่ง/ยืนยัน/ยกเลิก/อนุมัติ = ผู้บริหาร/การเงินเท่านั้น
--     3) คัดลอกเป็นใบใหม่ (copy_quotation — ใช้กับใบหมดอายุ/ใบเดิม) → ร่างใหม่ ยืนราคา 30 วัน
--     4) ลูกค้ายืนยัน → ผู้บริหารเลือก "อัปเดตราคาตกลง SKU เป็นราคาในใบ" (apply_quotation_prices_to_skus — ไม่อัตโนมัติ)
--     5) LINE กลุ่มผู้บริหาร: ใบเสนอราคารออนุมัติราคา · ลูกค้ายืนยัน
--   ข) R&D (Blueprint 4.12 "เหมือน v1" + โจทย์ PR #32) — เห็นเฉพาะ R&D/ผู้บริหาร (ความลับสูงสุด)
--     rd_projects     งานพัฒนาสูตร RD-2026-0001 ต่อลูกค้า/โปรเจกต์
--                     สถานะ ขอพัฒนา → กำลังทำ → ทดลอง → ส่งตัวอย่าง → ลูกค้าอนุมัติ → ปิด
--     rd_trials       การทดลองหลายรอบ (รอบ 1, 2, …): ผลชิม คะแนน หมายเหตุ รูป · จำนวนที่ทำ + Loss
--     rd_trial_items  สูตรทดลอง: กลุ่ม (Active/Inactive/Flavor) · สาร (ในระบบ หรือชื่อชั่วคราว) · กรัมต่อซอง (% คำนวณ) · ราคา/kg
--     ต้นทุนประมาณการ: Σ กรัม × ราคา/kg ÷ 1,000 ต่อซอง + Markup (แบบ v1)
--     ลูกค้าอนุมัติ → BOM ร่างอัตโนมัติจากรอบที่เลือก + ผูก SKU (มีอยู่ หรือสร้างใหม่) — R&D เปิดใช้ BOM เอง
--     เบิกสารทดลอง → ใบตัดสต็อค (SD) แบบงานด่วน FIFO → ผู้จัดการ/ผู้บริหารอนุมัติ (ใช้ระบบตัดสต็อคเดิม)
-- ถอยกลับ: supabase/rollbacks/202612191000_rd_projects_quotation_answers.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ก) ใบเสนอราคา
-- ---------------------------------------------------------------------
-- ผู้ทำร่างได้: ผู้บริหาร/การเงิน/วางแผน
create function public.require_quotation_draft_position()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not (public.can_see_billing() or public.has_position('planner')) then
    raise exception 'ทำร่างใบเสนอราคาได้เฉพาะผู้บริหาร การเงิน หรือวางแผน' using errcode = 'insufficient_privilege';
  end if;
end;
$$;
revoke all on function public.require_quotation_draft_position() from public, anon, authenticated;

drop policy quotations_select on public.quotations;
drop policy quotation_items_select on public.quotation_items;
create policy quotations_select on public.quotations for select to authenticated
  using (public.can_see_billing() or public.has_position('planner'));
create policy quotation_items_select on public.quotation_items for select to authenticated
  using (public.can_see_billing() or public.has_position('planner'));

insert into public.notification_rules (event_type, description, kind, sort_order) values
  ('quotation_price_approval', 'ใบเสนอราคารออนุมัติราคา (ต่ำกว่าราคาตกลง)', 'instant', 36),
  ('quotation_confirmed', 'ลูกค้ายืนยันใบเสนอราคา → PO ลูกค้า', 'instant', 37)
on conflict (event_type) do nothing;
insert into public.notification_rule_groups (event_type, line_group_id)
select event_type, (select id from public.line_groups where code = 'executive')
from (values ('quotation_price_approval'), ('quotation_confirmed')) as rule(event_type)
where exists (select 1 from public.line_groups where code = 'executive')
on conflict do nothing;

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
begin
  -- ร่าง: ผู้บริหาร/การเงิน + วางแผน (คำตอบ PR #31 ข้อ 1) · ส่ง/ยืนยัน/อนุมัติ ยังเฉพาะผู้บริหาร/การเงิน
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
    update public.quotations
    set customer_id = save_quotation.customer_id, valid_until = save_quotation.valid_until,
        requested_delivery_date = save_quotation.requested_delivery_date,
        vat_percent = coalesce(save_quotation.vat_percent, 7),
        payment_terms = nullif(btrim(save_quotation.payment_terms), ''), notes = nullif(btrim(save_quotation.notes), ''),
        -- แก้ราคาหลังอนุมัติ = ต้องอนุมัติใหม่
        price_approval_status = 'not_required', price_decided_at = null, price_decided_by = null,
        price_decision_device = null, price_decision_note = null
    where id = saved.id
    returning * into saved;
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
    if nullif(item ->> 'unit_price', '') is null or (item ->> 'unit_price')::numeric < 0 then
      raise exception 'รายการที่ %: กรอกราคาต่อซอง', position_number using errcode = 'check_violation';
    end if;
    units_per_level := public.sku_base_units_per_level((item ->> 'sku_id')::uuid, coalesce((item ->> 'packaging_level')::smallint, 1::smallint));
    if units_per_level is null then
      raise exception 'รายการที่ %: SKU ยังตั้งหน่วยบรรจุไม่ครบชั้นที่เลือก', position_number using errcode = 'check_violation';
    end if;
    insert into public.quotation_items (quotation_id, sku_id, quantity, packaging_level, base_units, unit_price,
                                        agreed_unit_price, requested_delivery_date, sort_order, notes)
    values (saved.id, (item ->> 'sku_id')::uuid, (item ->> 'quantity')::integer,
            coalesce((item ->> 'packaging_level')::smallint, 1::smallint),
            (item ->> 'quantity')::integer * units_per_level, round((item ->> 'unit_price')::numeric, 4),
            public.sku_agreed_price_per_base_unit((item ->> 'sku_id')::uuid),
            nullif(item ->> 'requested_delivery_date', '')::date, position_number * 10, nullif(btrim(item ->> 'notes'), ''));
  end loop;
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
      -- LINE กลุ่มผู้บริหาร (คำตอบ PR #31 ข้อ 5) · ไม่มียอดเงินในข้อความ
      perform public.enqueue_notification('quotation_price_approval', saved.document_number, '#/quotations/' || saved.id,
        'ใบเสนอราคารออนุมัติราคา · ' || (select name from public.customers where id = saved.customer_id));
      return saved;   -- รอผู้บริหารอนุมัติราคา (ยังเป็นร่าง)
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

create or replace function public.confirm_quotation(target_quotation_id uuid, customer_reference text default null, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  created_po public.customer_purchase_orders;
  item public.quotation_items;
  created_item_id uuid;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'sent' then
    raise exception 'ยืนยันได้เฉพาะใบเสนอราคาที่ส่งแล้ว' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'ใบเสนอราคาหมดอายุแล้ว (ยืนราคาถึง %) — ทำใบใหม่', to_char(saved.valid_until, 'DD/MM/YYYY')
      using errcode = 'check_violation';
  end if;
  insert into public.customer_purchase_orders (customer_id, customer_reference, requested_delivery_date, notes, created_by)
  values (saved.customer_id, nullif(btrim(customer_reference), ''), saved.requested_delivery_date,
          concat_ws(' · ', 'จาก ' || saved.document_number, saved.notes), auth.uid())
  returning * into created_po;
  for item in select * from public.quotation_items where quotation_id = saved.id order by sort_order loop
    insert into public.customer_po_items (customer_po_id, sku_id, ordered_quantity, ordered_packaging_level, ordered_base_units,
                                          requested_delivery_date, sort_order, notes, created_by)
    values (created_po.id, item.sku_id, item.quantity, item.packaging_level, item.base_units,
            coalesce(item.requested_delivery_date, saved.requested_delivery_date), item.sort_order, item.notes, auth.uid())
    returning id into created_item_id;
    insert into public.customer_po_item_prices (customer_po_item_id, unit_price, created_by)
    values (created_item_id, item.unit_price, auth.uid());
  end loop;
  update public.quotations
  set status = 'confirmed', confirmed_at = now(), confirmed_by = auth.uid(), confirm_device = left(nullif(btrim(device), ''), 300),
      customer_reference = nullif(btrim(confirm_quotation.customer_reference), ''), customer_po_id = created_po.id
  where id = saved.id
  returning * into saved;
  perform public.enqueue_notification('quotation_confirmed', saved.document_number, '#/quotations/' || saved.id,
    'ลูกค้ายืนยันใบเสนอราคา → ' || created_po.document_number || ' · '
      || (select name from public.customers where id = saved.customer_id));
  return saved;
end;
$$;

create or replace function public.quotation_sku_prices()
returns table (sku_id uuid, agreed_unit_price numeric)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.require_quotation_draft_position();
  return query
  select sku.id, public.sku_agreed_price_per_base_unit(sku.id) from public.skus as sku where sku.is_active;
end;
$$;

-- คัดลอกเป็นใบใหม่ (ใบหมดอายุ/ใบเดิมทุกสถานะ) → ร่างใหม่ · ยืนราคา 30 วันนับจากวันนี้ · ราคาเดิม (ราคาตกลงดึงใหม่)
create function public.copy_quotation(target_quotation_id uuid)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  source public.quotations;
begin
  perform public.require_quotation_draft_position();
  select * into source from public.quotations where id = target_quotation_id;
  if source.id is null then
    raise exception 'ไม่พบใบเสนอราคา' using errcode = 'no_data_found';
  end if;
  return public.save_quotation(
    null, source.customer_id, (now() at time zone 'Asia/Bangkok')::date + 30,
    (select jsonb_agg(jsonb_build_object('sku_id', item.sku_id, 'quantity', item.quantity, 'packaging_level', item.packaging_level,
                                         'unit_price', item.unit_price, 'notes', item.notes) order by item.sort_order)
     from public.quotation_items as item where item.quotation_id = source.id),
    case when source.requested_delivery_date >= (now() at time zone 'Asia/Bangkok')::date then source.requested_delivery_date end,
    source.vat_percent, source.payment_terms,
    concat_ws(' · ', 'คัดลอกจาก ' || source.document_number, source.notes));
end;
$$;

-- ผู้บริหาร: อัปเดตราคาตกลงของ SKU เป็นราคาในใบที่ลูกค้ายืนยันแล้ว (ราคาต่อซอง · มีผลวันนี้)
--   เฉพาะรายการที่ราคาต่างจากราคาตกลงปัจจุบัน · คืนจำนวน SKU ที่อัปเดต
create function public.apply_quotation_prices_to_skus(target_quotation_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
  updated integer;
begin
  if not public.has_position('executive') then
    raise exception 'อัปเดตราคาตกลงได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved from public.quotations where id = target_quotation_id;
  if saved.id is null or saved.status <> 'confirmed' then
    raise exception 'อัปเดตราคาตกลงได้เฉพาะใบที่ลูกค้ายืนยันแล้ว' using errcode = 'check_violation';
  end if;
  insert into public.sku_prices (sku_id, packaging_level, unit_price, effective_from, notes)
  select distinct on (item.sku_id) item.sku_id, 1, item.unit_price, (now() at time zone 'Asia/Bangkok')::date,
         'ราคาตกลงจาก ' || saved.document_number
  from public.quotation_items as item
  where item.quotation_id = saved.id
    and item.unit_price is distinct from public.sku_agreed_price_per_base_unit(item.sku_id)
  order by item.sku_id, item.sort_order;
  get diagnostics updated = row_count;
  return updated;
end;
$$;
revoke all on function public.copy_quotation(uuid), public.apply_quotation_prices_to_skus(uuid) from public, anon;
grant execute on function public.copy_quotation(uuid), public.apply_quotation_prices_to_skus(uuid) to authenticated;

-- ---------------------------------------------------------------------
-- ข) R&D — ความลับสูงสุด: เห็น/ทำได้เฉพาะ R&D และผู้บริหาร (RLS + ฟังก์ชันตรวจตำแหน่ง)
-- ---------------------------------------------------------------------
insert into public.document_types (code, name_th, prefix) values ('rd_project', 'งานพัฒนาสูตร R&D', 'RD')
on conflict (code) do nothing;

create function public.can_see_rd()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd')
$$;

create function public.require_rd_position()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.can_see_rd() then
    raise exception 'งาน R&D ทำได้เฉพาะ R&D หรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
end;
$$;
revoke all on function public.require_rd_position() from public, anon, authenticated;

create table public.rd_projects (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,                       -- RD-2026-0001
  customer_id uuid references public.customers (id),          -- ว่างได้ (พัฒนาสูตรกลาง/ยังไม่มีลูกค้า)
  project_name text not null check (btrim(project_name) <> ''),
  product_type text,                                          -- เช่น ผงชง · แคปซูล · เม็ด
  target_notes text,                                          -- โจทย์ลูกค้า: รสชาติ สารสำคัญ ราคาเป้าหมาย
  requested_on date not null default (now() at time zone 'Asia/Bangkok')::date,
  due_date date,
  status text not null default 'requested'
    check (status in ('requested', 'in_progress', 'trial', 'sample_sent', 'customer_approved', 'closed')),
  approved_trial_id uuid,                                     -- รอบที่ลูกค้าอนุมัติ (FK เพิ่มหลังสร้าง rd_trials)
  sku_id uuid references public.skus (id),
  bom_id uuid references public.boms (id),
  approved_at timestamptz,
  approved_by uuid,
  approval_device text,
  closed_reason text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'closed' or nullif(btrim(closed_reason), '') is not null),
  check (status <> 'customer_approved' or (approved_trial_id is not null and bom_id is not null))
);
comment on table public.rd_projects is 'งานพัฒนาสูตร R&D ต่อลูกค้า/โปรเจกต์ (ความลับสูงสุด — R&D/ผู้บริหาร)';
create index rd_projects_status_idx on public.rd_projects (status);

create table public.rd_trials (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.rd_projects (id),
  round_number integer not null check (round_number >= 1),   -- รอบ 1, 2, 3 …
  trial_date date not null default (now() at time zone 'Asia/Bangkok')::date,
  sachet_size_g numeric(10, 4) not null check (sachet_size_g > 0),           -- น้ำหนักต่อซอง (กรัม)
  produce_quantity integer not null default 100 check (produce_quantity > 0), -- จำนวนซองที่จะผลิต (คำนวณยอดรวม)
  loss_percent numeric(5, 2) not null default 0 check (loss_percent >= 0 and loss_percent <= 50),
  markup_percent numeric(7, 2) not null default 20 check (markup_percent >= 0 and markup_percent <= 1000),
  tasting_result text,                                        -- ผลชิม
  tasting_score smallint check (tasting_score between 1 and 5),
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (project_id, round_number)
);
comment on table public.rd_trials is 'การทดลองแต่ละรอบของงาน R&D: สูตร % · ผลชิม · หมายเหตุ · รูป (attachments rd_trial)';
alter table public.rd_projects
  add constraint rd_projects_approved_trial_id_fkey foreign key (approved_trial_id) references public.rd_trials (id);

create table public.rd_trial_items (
  id uuid primary key default gen_random_uuid(),
  trial_id uuid not null references public.rd_trials (id),
  group_name text not null default 'Active' check (group_name in ('Active', 'Inactive', 'Flavor')),
  material_id uuid references public.materials (id),         -- สารในระบบ (M-0001)
  free_name text,                                             -- หรือชื่อชั่วคราว (สารที่ยังไม่มีในระบบ — ทำ BOM ไม่ได้จนกว่าจะผูกสาร)
  supplier_name text,
  grams_per_sachet numeric(14, 6) not null check (grams_per_sachet > 0),
  price_per_kg numeric(14, 4) check (price_per_kg >= 0),
  sort_order smallint not null default 100,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (material_id is not null or nullif(btrim(free_name), '') is not null)
);
comment on table public.rd_trial_items is 'สูตรทดลอง: กรัมต่อซอง (% = กรัม ÷ น้ำหนักซอง × 100) · ราคา/kg สำหรับต้นทุนประมาณการ';
create index rd_trials_project_idx on public.rd_trials (project_id);
create index rd_trial_items_trial_idx on public.rd_trial_items (trial_id);

alter table public.rd_projects enable row level security;
alter table public.rd_trials enable row level security;
alter table public.rd_trial_items enable row level security;
create policy rd_projects_select on public.rd_projects for select to authenticated using (public.can_see_rd());
create policy rd_trials_select on public.rd_trials for select to authenticated using (public.can_see_rd());
create policy rd_trial_items_select on public.rd_trial_items for select to authenticated using (public.can_see_rd());

create trigger rd_projects_assign_number before insert or update on public.rd_projects
  for each row execute function public.assign_document_number('rd_project');
create trigger rd_projects_set_audit_columns before insert or update on public.rd_projects
  for each row execute function public.set_audit_columns();
create trigger rd_projects_write_audit_log after insert or update or delete on public.rd_projects
  for each row execute function public.write_audit_log();
create trigger rd_trials_set_audit_columns before insert or update on public.rd_trials
  for each row execute function public.set_audit_columns();
create trigger rd_trials_write_audit_log after insert or update or delete on public.rd_trials
  for each row execute function public.write_audit_log();
create trigger rd_trial_items_set_audit_columns before insert or update on public.rd_trial_items
  for each row execute function public.set_audit_columns();
create trigger rd_trial_items_write_audit_log after insert or update or delete on public.rd_trial_items
  for each row execute function public.write_audit_log();

-- รายการสูตรทดลอง + ชื่อจริงของสาร + % + ต้นทุนต่อซอง
--   ตัวอย่าง: ซอง 10 g · สาร 2.5 g ราคา 800 บาท/kg → 25% · 2.00 บาท/ซอง
create view public.v_rd_trial_items with (security_invoker = true) as
select item.*,
       material.code as material_code,
       material.stock_unit,
       coalesce(secret.name, item.free_name) as display_name,
       round(item.grams_per_sachet / trial.sachet_size_g * 100, 4) as percent,
       round(item.grams_per_sachet * item.price_per_kg / 1000, 4) as cost_per_sachet
from public.rd_trial_items as item
join public.rd_trials as trial on trial.id = item.trial_id
left join public.materials as material on material.id = item.material_id
left join public.material_secrets as secret on secret.material_id = item.material_id;

-- สรุปรอบทดลอง (แบบ v1)
--   ตัวอย่าง: ซอง 10 g · รวม 9.5 g → 95% ขาด 0.5 g · ต้นทุน 3.20 บาท/ซอง · Markup 20% → 3.84 บาท/ซอง
--   ผลิต 1,000 ซอง Loss 2% → ใช้สารรวม 9.5 × 1,000 × 1.02 = 9,690 g
create view public.v_rd_trials with (security_invoker = true) as
select trial.*,
       project.document_number as project_number,
       project.project_name,
       project.status as project_status,
       coalesce(summary.item_count, 0) as item_count,
       coalesce(summary.total_grams, 0) as total_grams,
       round(coalesce(summary.total_grams, 0) / trial.sachet_size_g * 100, 4) as percent_total,
       round(trial.sachet_size_g - coalesce(summary.total_grams, 0), 6) as missing_grams,
       round(coalesce(summary.cost_per_sachet, 0), 4) as cost_per_sachet,
       round(coalesce(summary.cost_per_sachet, 0) * (1 + trial.markup_percent / 100), 4) as price_per_sachet,
       round(coalesce(summary.total_grams, 0) * trial.produce_quantity * (1 + trial.loss_percent / 100), 4) as total_produce_grams,
       round(coalesce(summary.cost_per_sachet, 0) * trial.produce_quantity * (1 + trial.loss_percent / 100), 2) as total_cost,
       coalesce(summary.missing_price_count, 0) as missing_price_count,
       coalesce(summary.unlinked_count, 0) as unlinked_count,
       abs(coalesce(summary.total_grams, 0) / trial.sachet_size_g * 100 - 100) <= 0.01 as is_complete,
       (select count(*) from public.attachments as attachment
        where attachment.entity_type = 'rd_trial' and attachment.entity_id = trial.id) as photo_count,
       trial.id = project.approved_trial_id as is_approved_trial
from public.rd_trials as trial
join public.rd_projects as project on project.id = trial.project_id
left join lateral (
  select count(*) as item_count,
         sum(item.grams_per_sachet) as total_grams,
         sum(item.grams_per_sachet * coalesce(item.price_per_kg, 0) / 1000) as cost_per_sachet,
         count(*) filter (where item.price_per_kg is null) as missing_price_count,
         count(*) filter (where item.material_id is null) as unlinked_count
  from public.rd_trial_items as item
  where item.trial_id = trial.id
) as summary on true;

create view public.v_rd_projects with (security_invoker = true) as
select project.*,
       customer.name as customer_name,
       sku.code as sku_code,
       sku.name as sku_name,
       bom.version as bom_version,
       bom.status as bom_status,
       (select count(*) from public.rd_trials as trial where trial.project_id = project.id) as trial_count,
       (select max(trial.round_number) from public.rd_trials as trial where trial.project_id = project.id) as latest_round,
       approved.round_number as approved_round,
       coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
       coalesce(nullif(approver.nickname, ''), approver.full_name) as approved_by_name
from public.rd_projects as project
left join public.customers as customer on customer.id = project.customer_id
left join public.skus as sku on sku.id = project.sku_id
left join public.boms as bom on bom.id = project.bom_id
left join public.rd_trials as approved on approved.id = project.approved_trial_id
left join public.profiles as creator on creator.id = project.created_by
left join public.profiles as approver on approver.id = project.approved_by;

-- รูปแนบรอบทดลอง: entity_type 'rd_trial' (เก็บใน restricted/ เสมอ) · เห็นเฉพาะ R&D/ผู้บริหาร
alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count',
  'fg_dispatch_request', 'non_po_receipt', 'requisition_pick', 'batch_weighing', 'production_issue', 'batch_waste',
  'delivery_dispatch', 'delivery_arrival', 'expense', 'rd_trial'
));
drop policy attachments_select on public.attachments;
create policy attachments_select on public.attachments for select to authenticated
  using (public.is_active_staff() and (not is_restricted or public.can_see_material_names())
         and (entity_type <> 'rd_trial' or public.can_see_rd()));
-- ไฟล์ใน restricted/rd_trial/… อ่านได้เฉพาะ R&D/ผู้บริหาร (บน Supabase จริง)
do $$
begin
  if to_regclass('storage.objects') is not null then
    drop policy if exists erp_attachments_select on storage.objects;
    execute $policy$
      create policy erp_attachments_select on storage.objects for select to authenticated
      using (bucket_id = 'erp-attachments' and public.is_active_staff()
             and ((storage.foldername(name))[1] = 'general' or public.can_see_material_names())
             and ((storage.foldername(name))[2] is distinct from 'rd_trial' or public.can_see_rd()))
    $policy$;
  end if;
end;
$$;

-- แปลงกิโลกรัม → หน่วยสต็อกของสาร (ของเหลวใช้ความหนาแน่น · ชิ้น = แปลงไม่ได้ → null)
--   ตัวอย่าง: 0.25 kg → g = 250 · mg = 250,000 · L (ความหนาแน่น 1.25) = 0.2
create function public.rd_kilograms_to_stock_unit(kilograms numeric, target_material_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select kilograms * case material.stock_unit
           when 'kg' then 1 when 'g' then 1000 when 'mg' then 1000000
           when 'l' then 1 / material.density_kg_per_l when 'ml' then 1000 / material.density_kg_per_l
         end
  from public.materials as material
  where material.id = target_material_id
$$;
revoke all on function public.rd_kilograms_to_stock_unit(numeric, uuid) from public, anon, authenticated;

-- ราคาต่อ kg เริ่มต้นจากราคาล่าสุดในระบบ (ซื้อล่าสุด → มาตรฐาน)
--   ตัวอย่าง: ราคา 0.80 บาท/g → 800 บาท/kg
create function public.rd_default_price_per_kg(target_material_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select round(price.unit_price * public.rd_kilograms_to_stock_unit(1, target_material_id), 4)
  from public.material_prices as price
  where price.material_id = target_material_id
    and price.effective_from <= (now() at time zone 'Asia/Bangkok')::date
  order by price.price_type = 'last_purchase' desc, price.effective_from desc, price.created_at desc
  limit 1
$$;
revoke all on function public.rd_default_price_per_kg(uuid) from public, anon, authenticated;
revoke all on public.rd_projects, public.rd_trials, public.rd_trial_items from anon;
revoke insert, update, delete on public.rd_projects, public.rd_trials, public.rd_trial_items from authenticated;
revoke all on public.v_rd_projects, public.v_rd_trials, public.v_rd_trial_items from anon, public;
grant select on public.v_rd_projects, public.v_rd_trials, public.v_rd_trial_items to authenticated;

-- บันทึก/แก้งาน R&D (แก้ไม่ได้เมื่อปิดแล้ว)
create function public.save_rd_project(
  target_project_id uuid,
  customer_id uuid,
  project_name text,
  product_type text default null,
  target_notes text default null,
  due_date date default null
)
returns public.rd_projects
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.rd_projects;
begin
  perform public.require_rd_position();
  if nullif(btrim(project_name), '') is null then
    raise exception 'ใส่ชื่องาน/โปรเจกต์' using errcode = 'check_violation';
  end if;
  if save_rd_project.customer_id is not null
     and not exists (select 1 from public.customers where id = save_rd_project.customer_id) then
    raise exception 'ไม่พบลูกค้า' using errcode = 'check_violation';
  end if;
  if target_project_id is null then
    insert into public.rd_projects (customer_id, project_name, product_type, target_notes, due_date)
    values (save_rd_project.customer_id, btrim(project_name), nullif(btrim(product_type), ''),
            nullif(btrim(target_notes), ''), save_rd_project.due_date)
    returning * into saved;
  else
    select * into saved from public.rd_projects where id = target_project_id for update;
    if saved.id is null then
      raise exception 'ไม่พบงาน R&D' using errcode = 'no_data_found';
    end if;
    if saved.status = 'closed' then
      raise exception 'งานนี้ปิดแล้ว แก้ไม่ได้' using errcode = 'check_violation';
    end if;
    update public.rd_projects
    set customer_id = save_rd_project.customer_id, project_name = btrim(save_rd_project.project_name),
        product_type = nullif(btrim(save_rd_project.product_type), ''),
        target_notes = nullif(btrim(save_rd_project.target_notes), ''), due_date = save_rd_project.due_date
    where id = saved.id
    returning * into saved;
  end if;
  return saved;
end;
$$;

-- เปลี่ยนสถานะ: ขอพัฒนา ↔ กำลังทำ ↔ ทดลอง ↔ ส่งตัวอย่าง (เลือกได้อิสระ) · ปิด = ต้องใส่เหตุผล
--   "ลูกค้าอนุมัติ" ผ่าน approve_rd_project() เท่านั้น (สร้าง BOM ร่างพร้อมกัน) · งานที่ปิดแล้วเปิดกลับไม่ได้
create function public.set_rd_project_status(target_project_id uuid, new_status text, reason text default null)
returns public.rd_projects
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.rd_projects;
begin
  perform public.require_rd_position();
  select * into saved from public.rd_projects where id = target_project_id for update;
  if saved.id is null then
    raise exception 'ไม่พบงาน R&D' using errcode = 'no_data_found';
  end if;
  if saved.status = 'closed' then
    raise exception 'งานนี้ปิดแล้ว' using errcode = 'check_violation';
  end if;
  if new_status = 'closed' then
    if nullif(btrim(reason), '') is null then
      raise exception 'ปิดงานต้องใส่เหตุผล' using errcode = 'check_violation';
    end if;
    update public.rd_projects set status = 'closed', closed_reason = btrim(reason) where id = saved.id returning * into saved;
    return saved;
  end if;
  if coalesce(new_status, '') not in ('requested', 'in_progress', 'trial', 'sample_sent') then
    raise exception 'สถานะไม่ถูกต้อง (ลูกค้าอนุมัติ ใช้ปุ่ม "ลูกค้าอนุมัติสูตร")' using errcode = 'check_violation';
  end if;
  if saved.status = 'customer_approved' then
    raise exception 'ลูกค้าอนุมัติแล้ว — ปิดงานได้อย่างเดียว' using errcode = 'check_violation';
  end if;
  update public.rd_projects set status = new_status where id = saved.id returning * into saved;
  return saved;
end;
$$;

-- บันทึกรอบทดลอง (ใหม่ = รอบถัดไป · แก้ = แทนรายการทั้งหมด)
--   trial: {trial_date, sachet_size_g, produce_quantity, loss_percent, markup_percent, tasting_result, tasting_score, notes}
--   items: [{group_name, material_id | free_name, supplier_name, grams_per_sachet, price_per_kg, notes}]
--   ราคา/kg ว่าง + มีสารในระบบ → ใช้ราคาล่าสุด · รูป: photo_paths ใน restricted/rd_trial/…
--   บันทึกรอบแรก ขณะสถานะ ขอพัฒนา/กำลังทำ → เปลี่ยนเป็น "ทดลอง" ให้อัตโนมัติ
create function public.save_rd_trial(
  target_project_id uuid,
  target_trial_id uuid,
  trial jsonb,
  items jsonb,
  photo_paths text[] default null
)
returns public.rd_trials
language plpgsql
security definer
set search_path = ''
as $$
declare
  project public.rd_projects;
  saved public.rd_trials;
  item jsonb;
  position_number integer := 0;
  item_material uuid;
  item_grams numeric;
  item_price numeric;
  item_group text;
begin
  perform public.require_rd_position();
  select * into project from public.rd_projects where id = target_project_id for update;
  if project.id is null then
    raise exception 'ไม่พบงาน R&D' using errcode = 'no_data_found';
  end if;
  if project.status in ('customer_approved', 'closed') then
    raise exception 'งานนี้ลูกค้าอนุมัติ/ปิดแล้ว เพิ่มหรือแก้รอบทดลองไม่ได้' using errcode = 'check_violation';
  end if;
  if coalesce((trial ->> 'sachet_size_g')::numeric, 0) <= 0 then
    raise exception 'กรอกน้ำหนักต่อซอง (กรัม)' using errcode = 'check_violation';
  end if;
  if jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'เพิ่มสารอย่างน้อย 1 รายการ' using errcode = 'check_violation';
  end if;

  if target_trial_id is null then
    insert into public.rd_trials (project_id, round_number, trial_date, sachet_size_g, produce_quantity, loss_percent,
                                  markup_percent, tasting_result, tasting_score, notes)
    values (project.id,
            coalesce((select max(round_number) from public.rd_trials where project_id = project.id), 0) + 1,
            coalesce((trial ->> 'trial_date')::date, (now() at time zone 'Asia/Bangkok')::date),
            (trial ->> 'sachet_size_g')::numeric,
            coalesce((trial ->> 'produce_quantity')::integer, 100),
            coalesce((trial ->> 'loss_percent')::numeric, 0),
            coalesce((trial ->> 'markup_percent')::numeric, 20),
            nullif(btrim(trial ->> 'tasting_result'), ''),
            (trial ->> 'tasting_score')::smallint,
            nullif(btrim(trial ->> 'notes'), ''))
    returning * into saved;
    if project.status in ('requested', 'in_progress') then
      update public.rd_projects set status = 'trial' where id = project.id;
    end if;
  else
    select * into saved from public.rd_trials where id = target_trial_id and project_id = project.id for update;
    if saved.id is null then
      raise exception 'ไม่พบรอบทดลอง' using errcode = 'no_data_found';
    end if;
    update public.rd_trials
    set trial_date = coalesce((trial ->> 'trial_date')::date, saved.trial_date),
        sachet_size_g = (trial ->> 'sachet_size_g')::numeric,
        produce_quantity = coalesce((trial ->> 'produce_quantity')::integer, 100),
        loss_percent = coalesce((trial ->> 'loss_percent')::numeric, 0),
        markup_percent = coalesce((trial ->> 'markup_percent')::numeric, 20),
        tasting_result = nullif(btrim(trial ->> 'tasting_result'), ''),
        tasting_score = (trial ->> 'tasting_score')::smallint,
        notes = nullif(btrim(trial ->> 'notes'), '')
    where id = saved.id
    returning * into saved;
    delete from public.rd_trial_items where trial_id = saved.id;
  end if;

  for item in select value from jsonb_array_elements(items) loop
    position_number := position_number + 1;
    item_material := nullif(item ->> 'material_id', '')::uuid;
    item_grams := nullif(item ->> 'grams_per_sachet', '')::numeric;
    item_price := nullif(item ->> 'price_per_kg', '')::numeric;
    item_group := coalesce(nullif(item ->> 'group_name', ''), 'Active');
    if item_material is null and nullif(btrim(item ->> 'free_name'), '') is null then
      raise exception 'รายการที่ %: เลือกสาร หรือพิมพ์ชื่อชั่วคราว', position_number using errcode = 'check_violation';
    end if;
    if item_material is not null and not exists (select 1 from public.materials where id = item_material) then
      raise exception 'รายการที่ %: ไม่พบสาร', position_number using errcode = 'check_violation';
    end if;
    if coalesce(item_grams, 0) <= 0 then
      raise exception 'รายการที่ %: กรัมต่อซองต้องมากกว่า 0', position_number using errcode = 'check_violation';
    end if;
    if item_group not in ('Active', 'Inactive', 'Flavor') then
      raise exception 'รายการที่ %: กลุ่มต้องเป็น Active/Inactive/Flavor', position_number using errcode = 'check_violation';
    end if;
    if item_price is null and item_material is not null then
      item_price := public.rd_default_price_per_kg(item_material);
    end if;
    insert into public.rd_trial_items (trial_id, group_name, material_id, free_name, supplier_name, grams_per_sachet,
                                       price_per_kg, sort_order, notes)
    values (saved.id, item_group, item_material,
            case when item_material is null then btrim(item ->> 'free_name') end,
            nullif(btrim(item ->> 'supplier_name'), ''), item_grams, item_price, position_number,
            nullif(btrim(item ->> 'notes'), ''));
  end loop;

  if coalesce(array_length(photo_paths, 1), 0) > 0 then
    perform public.attach_files('rd_trial', saved.id, photo_paths, true, 'รอบทดลอง ' || saved.round_number);
  end if;
  return saved;
end;
$$;

-- ตรวจรอบทดลองก่อนทำ BOM/เบิกสาร: ทุกรายการผูกสารในระบบ + หน่วยสต็อกแปลงจากน้ำหนักได้
create function public.require_rd_trial_materials(target_trial_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  problem text;
begin
  select coalesce(item.free_name, '') into problem
  from public.rd_trial_items as item
  where item.trial_id = target_trial_id and item.material_id is null
  limit 1;
  if found then
    raise exception 'สาร "%" ยังไม่ได้ผูกกับสารในระบบ (M-xxxx) — แก้รอบทดลองก่อน', problem using errcode = 'check_violation';
  end if;
  select material.code into problem
  from public.rd_trial_items as item
  join public.materials as material on material.id = item.material_id
  where item.trial_id = target_trial_id and material.stock_unit not in ('kg', 'g', 'mg', 'l', 'ml')
  limit 1;
  if found then
    raise exception '% หน่วยสต็อกเป็นชิ้น แปลงจากกรัมไม่ได้ — ใส่ใน BOM เองที่หน้า BOM', problem using errcode = 'check_violation';
  end if;
end;
$$;
revoke all on function public.require_rd_trial_materials(uuid) from public, anon, authenticated;

-- ลูกค้าอนุมัติสูตร → สร้าง BOM ร่างจากรอบที่เลือก + ผูก SKU (มีอยู่แล้ว หรือสร้างใหม่ หน่วย ซอง)
--   ต้องครบ 100% (±0.01) · BOM: ขนาด Batch (kg) · ผลผลิต = Batch ÷ น้ำหนักซอง · Loss = Loss ของรอบทดลอง
--   ตัวอย่าง: Batch 100 kg · ซอง 10 g → 10,000 ซอง · สาร 25% → 25 kg (หน่วยสต็อก g = 25,000 g)
--   BOM เป็น "ร่าง" — R&D ตรวจแล้วเปิดใช้เองที่หน้า BOM (ตามขั้นตอนเดิม)
create function public.approve_rd_project(
  target_project_id uuid,
  target_trial_id uuid,
  target_sku_id uuid default null,
  new_sku_code text default null,
  new_sku_name text default null,
  batch_size_kg numeric default 100,
  device text default null
)
returns public.rd_projects
language plpgsql
security definer
set search_path = ''
as $$
declare
  project public.rd_projects;
  chosen public.rd_trials;
  sku public.skus;
  new_bom public.boms;
  percent_sum numeric;
  output_units integer;
  line record;
  saved_item public.bom_items;
begin
  perform public.require_rd_position();
  select * into project from public.rd_projects where id = target_project_id for update;
  if project.id is null then
    raise exception 'ไม่พบงาน R&D' using errcode = 'no_data_found';
  end if;
  if project.status in ('customer_approved', 'closed') then
    raise exception 'งานนี้ลูกค้าอนุมัติ/ปิดแล้ว' using errcode = 'check_violation';
  end if;
  select * into chosen from public.rd_trials where id = target_trial_id and project_id = project.id;
  if chosen.id is null then
    raise exception 'เลือกรอบทดลองที่ลูกค้าอนุมัติ' using errcode = 'check_violation';
  end if;
  perform public.require_rd_trial_materials(chosen.id);
  select sum(grams_per_sachet) / chosen.sachet_size_g * 100 into percent_sum from public.rd_trial_items where trial_id = chosen.id;
  if percent_sum is null or abs(percent_sum - 100) > 0.01 then
    raise exception 'สูตรรอบนี้รวม % %% — ต้องครบ 100%% ก่อนทำ BOM', round(coalesce(percent_sum, 0), 2) using errcode = 'check_violation';
  end if;
  if coalesce(batch_size_kg, 0) <= 0 then
    raise exception 'กรอกขนาด Batch (kg)' using errcode = 'check_violation';
  end if;
  output_units := floor(batch_size_kg * 1000 / chosen.sachet_size_g);
  if output_units <= 0 then
    raise exception 'ขนาด Batch เล็กกว่าน้ำหนัก 1 ซอง' using errcode = 'check_violation';
  end if;

  if target_sku_id is not null then
    select * into sku from public.skus where id = target_sku_id and is_active;
    if sku.id is null then
      raise exception 'ไม่พบ SKU' using errcode = 'check_violation';
    end if;
    if project.customer_id is not null and sku.customer_id is not null and sku.customer_id <> project.customer_id then
      raise exception 'SKU นี้เป็นของลูกค้าอื่น' using errcode = 'check_violation';
    end if;
  else
    if nullif(btrim(new_sku_code), '') is null or nullif(btrim(new_sku_name), '') is null then
      raise exception 'เลือก SKU เดิม หรือกรอกรหัส+ชื่อ SKU ใหม่' using errcode = 'check_violation';
    end if;
    if exists (select 1 from public.skus where code = btrim(new_sku_code)) then
      raise exception 'รหัส SKU % มีอยู่แล้ว — เลือกจากรายการแทน', btrim(new_sku_code) using errcode = 'unique_violation';
    end if;
    insert into public.skus (code, name, customer_id, bom_recipe_name)
    values (btrim(new_sku_code), btrim(new_sku_name), project.customer_id, project.project_name)
    returning * into sku;
    insert into public.sku_packaging_levels (sku_id, level, unit_name, units_per_level_below)
    values (sku.id, 1, 'ซอง', 1);
  end if;

  insert into public.boms (sku_id, version, status, batch_size, batch_unit, output_base_units_per_batch, unit_weight_grams,
                           loss_allowance_percent, notes)
  values (sku.id, coalesce((select max(version) from public.boms where sku_id = sku.id), 0) + 1, 'draft',
          batch_size_kg, 'kg', output_units, chosen.sachet_size_g, chosen.loss_percent,
          'สร้างจาก R&D ' || project.document_number || ' รอบ ' || chosen.round_number)
  returning * into new_bom;

  for line in
    select item.material_id,
           sum(item.grams_per_sachet) / chosen.sachet_size_g * 100 as percent,
           min(item.sort_order) as sort_order
    from public.rd_trial_items as item
    where item.trial_id = chosen.id
    group by item.material_id
    order by min(item.sort_order)
  loop
    insert into public.bom_items (bom_id, material_id, usage_basis, quantity, sort_order)
    values (new_bom.id, line.material_id, 'per_batch',
            round(public.rd_kilograms_to_stock_unit(batch_size_kg * line.percent / 100, line.material_id), 6), line.sort_order)
    returning * into saved_item;
    insert into public.bom_item_formula_percentages (bom_item_id, percentage)
    values (saved_item.id, round(line.percent, 6));
  end loop;

  update public.rd_projects
  set status = 'customer_approved', approved_trial_id = chosen.id, sku_id = sku.id, bom_id = new_bom.id,
      approved_at = now(), approved_by = auth.uid(), approval_device = left(nullif(btrim(device), ''), 300)
  where id = project.id
  returning * into project;
  return project;
end;
$$;

-- ---------------------------------------------------------------------
-- เบิกสารสำหรับทดลอง → ใบตัดสต็อค (SD) แบบงานด่วน: FIFO จากคลังหลัก · ผู้จัดการ/ผู้บริหารอนุมัติ (คนละคนกับผู้ขอ)
-- ---------------------------------------------------------------------
-- (ถ้าเคยถอยชุดนี้แล้วรันใหม่: เอากติกาแบบ NOT VALID จาก rollback ออกก่อน)
alter table public.bom_stock_deductions drop constraint if exists bom_stock_deductions_requires_sku_bom;
alter table public.bom_stock_deductions alter column sku_id drop not null;
alter table public.bom_stock_deductions alter column bom_id drop not null;
alter table public.bom_stock_deductions add column rd_trial_id uuid references public.rd_trials (id);
alter table public.bom_stock_deductions add constraint bom_stock_deductions_source_check
  check ((sku_id is not null and bom_id is not null) or rd_trial_id is not null);
comment on column public.bom_stock_deductions.rd_trial_id is 'เบิกสารทดลอง R&D (ไม่มี SKU/BOM) — ชุด 25';

-- จำนวนสารที่ต้องเบิก = กรัมต่อซอง × จำนวนซอง × (1 + Loss%) แปลงเป็นหน่วยสต็อก
--   ตัวอย่าง: 2.5 g × 200 ซอง × 1.02 = 510 g → สารหน่วย kg = 0.51 kg
create function public.request_rd_trial_deduction(
  target_trial_id uuid,
  sachets integer,
  reason text,
  destination_location_id uuid default null,
  device text default null
)
returns public.bom_stock_deductions
language plpgsql
security definer
set search_path = ''
as $$
declare
  chosen public.rd_trials;
  project public.rd_projects;
  destination_type text;
  saved_row public.bom_stock_deductions;
begin
  perform public.require_rd_position();
  select * into chosen from public.rd_trials where id = target_trial_id;
  if chosen.id is null then
    raise exception 'ไม่พบรอบทดลอง' using errcode = 'no_data_found';
  end if;
  select * into project from public.rd_projects where id = chosen.project_id;
  if project.status = 'closed' then
    raise exception 'งานนี้ปิดแล้ว' using errcode = 'check_violation';
  end if;
  if coalesce(sachets, 0) <= 0 then
    raise exception 'กรอกจำนวนซองที่จะทดลองมากกว่า 0' using errcode = 'check_violation';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผล (บังคับ)' using errcode = 'check_violation';
  end if;
  perform public.require_rd_trial_materials(chosen.id);
  if destination_location_id is not null then
    select location_type into destination_type from public.storage_locations where id = destination_location_id and is_active;
    if destination_type is distinct from 'wip' then
      raise exception 'ปลายทางต้องเป็นห้อง WIP (หรือ "ใช้ไปเลย")' using errcode = 'check_violation';
    end if;
  end if;
  insert into public.bom_stock_deductions (rd_trial_id, quantity_unit, requested_quantity, batch_factor, purpose, reason,
                                           destination_location_id, request_device, created_by)
  values (chosen.id, 'base_units', sachets, 1, 'rd',
          project.document_number || ' รอบ ' || chosen.round_number || ' · ' || btrim(reason),
          destination_location_id, left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_row;
  insert into public.bom_stock_deduction_lines (deduction_id, material_id, required_quantity, created_by)
  select saved_row.id, item.material_id,
         round(public.rd_kilograms_to_stock_unit(
           sum(item.grams_per_sachet) * sachets * (1 + chosen.loss_percent / 100) / 1000, item.material_id), 4),
         auth.uid()
  from public.rd_trial_items as item
  where item.trial_id = chosen.id
  group by item.material_id;
  if exists (select 1 from public.bom_stock_deduction_lines where deduction_id = saved_row.id and required_quantity <= 0) then
    raise exception 'จำนวนที่ต้องเบิกน้อยเกินไป (ปัดแล้วเป็น 0)' using errcode = 'check_violation';
  end if;
  return saved_row;
end;
$$;

-- ข้อมูลอ้างอิงของรอบทดลองที่เปิดเผยได้ (เลขงาน · รอบ · Loss) — ให้คลัง/ผู้จัดการเห็นในใบตัดสต็อค
--   ไม่มีชื่องาน ชื่อลูกค้า หรือสูตร (ตาราง R&D อ่านได้เฉพาะ R&D/ผู้บริหาร)
create function public.rd_trial_reference(target_trial_id uuid)
returns table (project_number text, round_number integer, loss_percent numeric)
language sql
stable
security definer
set search_path = ''
as $$
  select project.document_number, trial.round_number, trial.loss_percent
  from public.rd_trials as trial
  join public.rd_projects as project on project.id = trial.project_id
  where trial.id = target_trial_id and public.is_active_staff()
$$;
revoke all on function public.rd_trial_reference(uuid) from public, anon;
grant execute on function public.rd_trial_reference(uuid) to authenticated;

-- รายการใบตัดสต็อค: เพิ่มงาน R&D (ไม่มี SKU) — คอลัมน์เดิมคงเดิม เพิ่มต่อท้าย
drop view public.v_bom_stock_deductions;
create view public.v_bom_stock_deductions with (security_invoker = true) as
select deduction.id, deduction.document_number, deduction.sku_id, deduction.bom_id, deduction.quantity_unit,
       deduction.requested_quantity, deduction.batch_factor, deduction.purpose, deduction.reason,
       deduction.destination_location_id, deduction.status, deduction.request_device, deduction.decided_at,
       deduction.decided_by, deduction.decision_device, deduction.decision_note, deduction.created_at,
       deduction.created_by, deduction.updated_at, deduction.updated_by,
       sku.code as sku_code,
       sku.name as sku_name,
       bom.version as bom_version,
       coalesce(bom.loss_allowance_percent, rd_info.loss_percent) as loss_allowance_percent,
       bom.output_base_units_per_batch,
       case when deduction.rd_trial_id is not null then deduction.requested_quantity
            else round(deduction.batch_factor * bom.output_base_units_per_batch) end as base_units,
       location.code as destination_code,
       (select count(*) from public.bom_stock_deduction_lines as line where line.deduction_id = deduction.id) as line_count,
       coalesce(nullif(requester.nickname, ''), requester.full_name) as created_by_name,
       coalesce(nullif(decider.nickname, ''), decider.full_name) as decided_by_name,
       deduction.rd_trial_id,
       rd_info.round_number as rd_round_number,
       rd_info.project_number as rd_project_number
from public.bom_stock_deductions as deduction
left join public.skus as sku on sku.id = deduction.sku_id
left join public.boms as bom on bom.id = deduction.bom_id
left join lateral public.rd_trial_reference(deduction.rd_trial_id) as rd_info on deduction.rd_trial_id is not null
left join public.storage_locations as location on location.id = deduction.destination_location_id
left join public.profiles as requester on requester.id = deduction.created_by
left join public.profiles as decider on decider.id = deduction.decided_by;
revoke all on public.v_bom_stock_deductions from anon, public;
grant select on public.v_bom_stock_deductions to authenticated;

revoke all on function public.can_see_rd(), public.save_rd_project(uuid, uuid, text, text, text, date),
  public.set_rd_project_status(uuid, text, text), public.save_rd_trial(uuid, uuid, jsonb, jsonb, text[]),
  public.approve_rd_project(uuid, uuid, uuid, text, text, numeric, text),
  public.request_rd_trial_deduction(uuid, integer, text, uuid, text) from public, anon;
grant execute on function public.can_see_rd(), public.save_rd_project(uuid, uuid, text, text, text, date),
  public.set_rd_project_status(uuid, text, text), public.save_rd_trial(uuid, uuid, jsonb, jsonb, text[]),
  public.approve_rd_project(uuid, uuid, uuid, text, text, numeric, text),
  public.request_rd_trial_deduction(uuid, integer, text, uuid, text) to authenticated;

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
  ('202612191000', 'rd_projects_quotation_answers')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612191000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
