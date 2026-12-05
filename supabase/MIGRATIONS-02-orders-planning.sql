-- =====================================================================
-- MIGRATIONS-02 — ชุดที่ 2: PO ลูกค้า · ใบสั่งผลิต · ตารางงานรวม · แผนจองสาร (เฟส 1 ข้อ 4)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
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
-- ประกอบด้วย 4 migration ตามลำดับ:
--   1. 202611241000_document_numbers_and_customer_orders.sql
--   2. 202611241010_production_orders.sql
--   3. 202611241020_planning_activities.sql
--   4. 202611241030_material_reservations.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930')) <> 4 then
    raise exception 'ต้องรัน ALL-MIGRATIONS.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202611241000', '202611241010', '202611241020', '202611241030')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/4: 202611241000_document_numbers_and_customer_orders.sql
-- #####################################################################

-- =====================================================================
-- Migration 5: เลขเอกสารอัตโนมัติ + PO ลูกค้า (Blueprint 4.1)
-- ทำอะไร:
--   1) document_types / document_number_counters / next_document_number()
--      ออกเลขเอกสารแบบ "PREFIX-ปีพ.ศ.-เลขรัน 4 หลัก" เช่น MO-2569-0001 เริ่มนับใหม่ทุกปี
--   2) customer_purchase_orders  หัว PO ลูกค้า (เลขภายใน CPO-2569-0001 + เลขที่ลูกค้าให้มา)
--      customer_po_items         รายการ: SKU × จำนวน (ซอง/กล่อง/ลัง) → แปลงเป็นหน่วยเล็กสุดให้อัตโนมัติ
-- กติกาสำคัญ:
--   - เลขเอกสารออกโดยฐานข้อมูลเท่านั้น (ไม่รับค่าจากผู้ใช้) และแก้ไม่ได้ — กันเลขซ้ำเมื่อหลายคนสร้างพร้อมกัน
--   - ปีใช้เวลาไทย (Asia/Bangkok): บันทึก 31 ธ.ค. 2569 เวลา 23:30 น. ยังเป็นเลข 2569
--   - prefix เปลี่ยนได้ภายหลัง (ผู้บริหาร) ตาม DECISIONS 2569-11-24 · เลขที่ออกไปแล้วไม่เปลี่ยนตาม
--   - PO ลูกค้าไม่มีราคา (ราคาอยู่ sku_prices เฉพาะผู้บริหาร) จึงให้ทุกตำแหน่งเห็นได้
--   - เพิ่ม/แก้ PO ลูกค้า: ผู้บริหาร วางแผน (ค่าเริ่มต้นรอทบทวน — ไม่มีตำแหน่ง "ขาย")
-- Rollback: supabase/rollbacks/202611241000_document_numbers_and_customer_orders.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) เลขเอกสาร
-- ---------------------------------------------------------------------
create table public.document_types (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z][a-z0-9_]*$'),
  name_th text not null,
  prefix text not null check (prefix ~ '^[A-Z]{1,6}$'),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.document_types is 'ชนิดเอกสารที่มีเลขรัน + prefix (เปลี่ยน prefix ได้ เลขเดิมไม่เปลี่ยน)';

insert into public.document_types (code, name_th, prefix) values
  ('customer_po',      'PO ลูกค้า (เลขภายใน)', 'CPO'),
  ('production_order', 'ใบสั่งผลิต',          'MO');

-- เลขล่าสุดต่อชนิดต่อปี — 1 แถวต่อ (ชนิด, ปี) · ระบบเขียนเองผ่าน next_document_number() เท่านั้น
-- หมายเหตุ: ตารางนี้คือ "ตัวนับ" ไม่ใช่ยอดคงเหลือ จึงไม่ขัดกติกา "ห้ามเก็บยอดเป็น field ตายตัว"
create table public.document_number_counters (
  id uuid primary key default gen_random_uuid(),
  document_type_code text not null references public.document_types (code),
  buddhist_year integer not null check (buddhist_year between 2500 and 2700),
  last_number integer not null default 0 check (last_number >= 0),
  updated_at timestamptz not null default now(),
  unique (document_type_code, buddhist_year)
);
comment on table public.document_number_counters is 'ตัวนับเลขเอกสารต่อชนิดต่อปี พ.ศ. (ระบบใช้ภายใน)';

-- ตัวอย่าง: ('production_order') ครั้งแรกของปี 2569 → 'MO-2569-0001' · ครั้งที่ 10000 → 'MO-2569-10000'
-- ปลอดภัยเมื่อหลายคนสร้างพร้อมกัน: insert ... on conflict do update ล็อกแถวตัวนับจนจบ transaction
create function public.next_document_number(target_document_type text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  thai_buddhist_year integer := extract(year from (now() at time zone 'Asia/Bangkok'))::integer + 543;
  document_prefix text;
  running_number integer;
begin
  select prefix into document_prefix from public.document_types where code = target_document_type;
  if document_prefix is null then
    raise exception 'ไม่รู้จักชนิดเอกสาร %', target_document_type;
  end if;

  insert into public.document_number_counters (document_type_code, buddhist_year, last_number)
  values (target_document_type, thai_buddhist_year, 1)
  on conflict (document_type_code, buddhist_year)
  do update set last_number = public.document_number_counters.last_number + 1, updated_at = now()
  returning last_number into running_number;

  return document_prefix || '-' || thai_buddhist_year || '-' || case
    when running_number < 10000 then lpad(running_number::text, 4, '0')
    else running_number::text
  end;
end;
$$;
-- เรียกจากหน้าเว็บตรง ๆ ไม่ได้ (กันกดเลขทิ้ง) — trigger ของแต่ละตารางเรียกให้
revoke all on function public.next_document_number(text) from public, anon, authenticated;

-- trigger ใช้ร่วม: ออกเลขตอนเพิ่ม · ห้ามแก้เลขภายหลัง
-- ใช้: ... execute function public.assign_document_number('production_order')
create function public.assign_document_number()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.document_number := public.next_document_number(tg_argv[0]);
  elsif new.document_number is distinct from old.document_number then
    raise exception 'ห้ามแก้เลขเอกสาร (% → %)', old.document_number, new.document_number
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

-- ---------------------------------------------------------------------
-- 2) PO ลูกค้า
-- ---------------------------------------------------------------------
create table public.customer_purchase_orders (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,             -- CPO-2569-0001 (ระบบออกให้)
  customer_id uuid not null references public.customers (id),
  customer_reference text,                          -- เลข PO ที่ลูกค้าให้มา (ถ้ามี)
  received_on date not null default (now() at time zone 'Asia/Bangkok')::date,
  requested_delivery_date date,                     -- กำหนดส่งที่ลูกค้าขอ
  -- open = ยังทำไม่ครบ · completed = ส่งครบแล้ว · cancelled = ลูกค้ายกเลิก (ต้องมีเหตุผล)
  status text not null default 'open' check (status in ('open', 'completed', 'cancelled')),
  cancel_reason text,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.customer_purchase_orders is 'PO ลูกค้า (หัว) — 1 PO สร้างใบสั่งผลิตได้หลายใบ (Blueprint 4.2)';
comment on column public.customer_purchase_orders.customer_reference is 'เลข PO ของลูกค้าเอง ใช้ค้นหา/อ้างอิงกับลูกค้า';

create index customer_purchase_orders_customer_idx on public.customer_purchase_orders (customer_id);
create index customer_purchase_orders_status_idx on public.customer_purchase_orders (status);

create trigger customer_purchase_orders_assign_number
  before insert or update on public.customer_purchase_orders
  for each row execute function public.assign_document_number('customer_po');

-- รายการใน PO ลูกค้า
-- ตัวอย่าง: SKU คอลลาเจน 50 ลัง (ชั้น 3) · 1 ลัง = 30 กล่อง × 30 ซอง → ordered_base_units = 45,000 ซอง
create table public.customer_po_items (
  id uuid primary key default gen_random_uuid(),
  customer_po_id uuid not null references public.customer_purchase_orders (id),
  sku_id uuid not null references public.skus (id),
  ordered_quantity integer not null check (ordered_quantity > 0),
  ordered_packaging_level smallint not null check (ordered_packaging_level between 1 and 3),
  -- จำนวนหน่วยเล็กสุด (ซอง) ระบบคำนวณให้จากหน่วยบรรจุของ SKU — ผู้ใช้ส่งมาเองไม่ได้
  ordered_base_units integer not null check (ordered_base_units > 0),
  requested_delivery_date date,                     -- ถ้าว่าง ใช้กำหนดส่งของหัว PO
  sort_order smallint not null default 100,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.customer_po_items is 'รายการ PO ลูกค้า: SKU × จำนวนตามหน่วยที่ลูกค้าสั่ง + แปลงเป็นหน่วยเล็กสุด';

create index customer_po_items_po_idx on public.customer_po_items (customer_po_id);
create index customer_po_items_sku_idx on public.customer_po_items (sku_id);

-- คำนวณ ordered_base_units ทุกครั้งที่เพิ่ม/แก้ (ไม่เชื่อค่าที่ส่งมา)
-- SKU ที่ยังตั้งหน่วยบรรจุไม่ครบชั้นที่สั่ง → ปฏิเสธพร้อมบอกวิธีแก้
create function public.calculate_customer_po_item_base_units()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  base_units_per_unit numeric;
begin
  base_units_per_unit := public.sku_base_units_per_level(new.sku_id, new.ordered_packaging_level);
  if base_units_per_unit is null then
    raise exception 'SKU นี้ยังตั้งหน่วยบรรจุไม่ครบถึงชั้น % — ตั้งหน่วยบรรจุก่อน', new.ordered_packaging_level
      using errcode = 'check_violation';
  end if;
  new.ordered_base_units := new.ordered_quantity * base_units_per_unit;
  return new;
end;
$$;

create trigger customer_po_items_calculate_base_units
  before insert or update on public.customer_po_items
  for each row execute function public.calculate_customer_po_item_base_units();

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array['document_types', 'customer_purchase_orders', 'customer_po_items'] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
  end loop;
end;
$$;

alter table public.document_types enable row level security;
alter table public.document_number_counters enable row level security;
alter table public.customer_purchase_orders enable row level security;
alter table public.customer_po_items enable row level security;
revoke all on public.document_types, public.document_number_counters,
  public.customer_purchase_orders, public.customer_po_items from anon;

-- ชนิดเอกสาร: ทุกคนอ่านได้ · เปลี่ยน prefix: ผู้บริหาร
create policy document_types_select on public.document_types
  for select to authenticated using (public.is_active_staff());
create policy document_types_update on public.document_types
  for update to authenticated
  using (public.has_position('executive')) with check (public.has_position('executive'));

-- ตัวนับ: ผู้บริหารดูได้ (ตรวจสอบ) · ไม่มีใครเขียนผ่านแอป (ฟังก์ชันเขียนเอง)
create policy document_number_counters_select on public.document_number_counters
  for select to authenticated using (public.has_position('executive'));

create policy customer_purchase_orders_select on public.customer_purchase_orders
  for select to authenticated using (public.is_active_staff());
create policy customer_purchase_orders_insert on public.customer_purchase_orders
  for insert to authenticated with check (public.has_position('executive', 'planner'));
create policy customer_purchase_orders_update on public.customer_purchase_orders
  for update to authenticated
  using (public.has_position('executive', 'planner'))
  with check (public.has_position('executive', 'planner'));

create policy customer_po_items_select on public.customer_po_items
  for select to authenticated using (public.is_active_staff());
create policy customer_po_items_insert on public.customer_po_items
  for insert to authenticated with check (public.has_position('executive', 'planner'));
create policy customer_po_items_update on public.customer_po_items
  for update to authenticated
  using (public.has_position('executive', 'planner'))
  with check (public.has_position('executive', 'planner'));

-- #####################################################################
-- ส่วนที่ 2/4: 202611241010_production_orders.sql
-- #####################################################################

-- =====================================================================
-- Migration 6: ใบสั่งผลิต (แกนกลาง) + สถานะ + ไทม์ไลน์ (Blueprint 4.2)
-- ทำอะไร:
--   production_orders        ใบสั่งผลิต MO-2569-0001 · 1 ใบ = 1 SKU = 1 BOM (เวอร์ชันที่ใช้งานตอนสร้าง) = 1 ลูกค้า
--   production_order_events  ไทม์ไลน์: สร้าง · เปลี่ยนสถานะ · ยกเลิก · หมายเหตุ (รูปแนบจะผูกเพิ่มเมื่อมีตาราง attachments)
--   change_production_order_status()  เปลี่ยนสถานะได้ทางเดียว ตรวจลำดับ + สิทธิ์ + บันทึกไทม์ไลน์
--   v_production_orders      ใบสั่งผลิต + ข้อมูลที่หน้าจอใช้ (เลข PO ลูกค้า, SKU, จำนวนตามทฤษฎี)
-- ลำดับสถานะ (Blueprint 4.2 + ยกเลิก ตาม DECISIONS 2569-11-24):
--   draft ร่าง → waiting_materials รอวัตถุดิบ → ready_to_produce พร้อมผลิต → in_production กำลังผลิต
--   → awaiting_packing รอแพ็ค → packed แพ็คแล้ว/FG → shipped_closed ส่งแล้ว/ปิดงาน
--   cancelled ยกเลิก: ได้เฉพาะก่อนเริ่มผลิต ต้องใส่เหตุผล · ผู้บริหาร/ผู้จัดการโรงงานเท่านั้น
-- กติกาสำคัญ:
--   - customer_id ว่าง = "ผลิตเก็บ" (Blueprint 10) · ถ้าผูกรายการ PO ลูกค้า ลูกค้าและ SKU ต้องตรงกับ PO
--   - BOM ต้องเป็นเวอร์ชันที่ใช้งาน (active) ตอนสร้าง แล้วตรึงไว้ — เปลี่ยนสูตรภายหลังไม่กระทบใบเดิม
--   - คอลัมน์ status แก้ตรง ๆ ไม่ได้ (ถอนสิทธิ์ระดับคอลัมน์) ต้องผ่าน change_production_order_status()
--   - เริ่มผลิตแล้ว แก้ SKU / BOM / จำนวน Batch ไม่ได้
--   - ไม่มีการลบ ใช้สถานะยกเลิก
-- Rollback: supabase/rollbacks/202611241010_production_orders.rollback.sql
-- =====================================================================

create table public.production_orders (
  id uuid primary key default gen_random_uuid(),
  document_number text not null unique,             -- MO-2569-0001 (ระบบออกให้)
  customer_po_item_id uuid references public.customer_po_items (id),
  customer_id uuid references public.customers (id),  -- null = ผลิตเก็บ
  sku_id uuid not null references public.skus (id),
  bom_id uuid not null references public.boms (id),
  planned_batch_count integer not null check (planned_batch_count > 0),
  due_date date,                                    -- วันที่ต้องเสร็จ (ส่ง/เข้า FG)
  status text not null default 'draft' check (status in (
    'draft', 'waiting_materials', 'ready_to_produce', 'in_production',
    'awaiting_packing', 'packed', 'shipped_closed', 'cancelled'
  )),
  cancel_reason text,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.production_orders is 'ใบสั่งผลิต — แกนที่ทุกรายการ (ใบเบิก Batch QC แพ็ค ส่ง) เกาะเพื่อย้อนรอย';
comment on column public.production_orders.customer_id is 'null = ผลิตเก็บ (ไม่ผูกลูกค้า)';
comment on column public.production_orders.bom_id is 'BOM เวอร์ชันที่ใช้ ตรึงตั้งแต่สร้าง';

create index production_orders_status_idx on public.production_orders (status);
create index production_orders_customer_po_item_idx on public.production_orders (customer_po_item_id);
create index production_orders_sku_idx on public.production_orders (sku_id);

create trigger production_orders_assign_number
  before insert or update on public.production_orders
  for each row execute function public.assign_document_number('production_order');

-- ---------------------------------------------------------------------
-- ตรวจความถูกต้องตอนเพิ่ม/แก้
-- ---------------------------------------------------------------------
create function public.validate_production_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  po_item record;
  bom_row record;
begin
  -- ผูก PO ลูกค้า → ลูกค้า/SKU มาจาก PO เสมอ (กันกรอกไม่ตรงกัน)
  if new.customer_po_item_id is not null then
    select item.sku_id, po.customer_id, po.status
      into po_item
    from public.customer_po_items as item
    join public.customer_purchase_orders as po on po.id = item.customer_po_id
    where item.id = new.customer_po_item_id;
    if po_item.sku_id is distinct from new.sku_id then
      raise exception 'SKU ของใบสั่งผลิตต้องตรงกับรายการใน PO ลูกค้า' using errcode = 'check_violation';
    end if;
    if tg_op = 'INSERT' and po_item.status <> 'open' then
      raise exception 'PO ลูกค้านี้ปิดหรือยกเลิกแล้ว สร้างใบสั่งผลิตเพิ่มไม่ได้' using errcode = 'check_violation';
    end if;
    new.customer_id := po_item.customer_id;
  end if;

  select bom.sku_id, bom.status into bom_row from public.boms as bom where bom.id = new.bom_id;
  if bom_row.sku_id is distinct from new.sku_id then
    raise exception 'BOM ที่เลือกไม่ใช่ของ SKU นี้' using errcode = 'check_violation';
  end if;

  if tg_op = 'INSERT' then
    if bom_row.status <> 'active' then
      raise exception 'ต้องใช้ BOM เวอร์ชันที่ใช้งานอยู่ (active)' using errcode = 'check_violation';
    end if;
    new.status := 'draft';           -- ใบใหม่เริ่มที่ร่างเสมอ
    new.cancel_reason := null;
  else
    -- เริ่มผลิตแล้ว: แก้สิ่งที่กระทบการเบิก/ผลิตไม่ได้
    if old.status in ('in_production', 'awaiting_packing', 'packed', 'shipped_closed', 'cancelled')
       and (new.sku_id is distinct from old.sku_id
            or new.bom_id is distinct from old.bom_id
            or new.planned_batch_count is distinct from old.planned_batch_count
            or new.customer_po_item_id is distinct from old.customer_po_item_id) then
      raise exception 'ใบสั่งผลิตสถานะ % แก้ SKU/BOM/จำนวน Batch ไม่ได้', old.status
        using errcode = 'check_violation';
    end if;
  end if;
  return new;
end;
$$;

create trigger production_orders_validate
  before insert or update on public.production_orders
  for each row execute function public.validate_production_order();

-- ---------------------------------------------------------------------
-- ไทม์ไลน์
-- ---------------------------------------------------------------------
create table public.production_order_events (
  id uuid primary key default gen_random_uuid(),
  production_order_id uuid not null references public.production_orders (id),
  event_type text not null check (event_type in ('created', 'status_changed', 'cancelled', 'note')),
  from_status text,
  to_status text,
  note text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  -- หมายเหตุต้องมีข้อความ และไม่ใส่สถานะ (กันพนักงานเพิ่ม "เหตุการณ์เปลี่ยนสถานะ" ปลอมในไทม์ไลน์)
  check (event_type <> 'note' or (nullif(btrim(note), '') is not null and from_status is null and to_status is null))
);
comment on table public.production_order_events is 'ไทม์ไลน์ใบสั่งผลิต (ใคร ทำอะไร เมื่อไร) — เพิ่มอย่างเดียว ไม่แก้ ไม่ลบ';

create index production_order_events_order_idx
  on public.production_order_events (production_order_id, created_at);

-- สร้างใบสั่งผลิต → บันทึกเหตุการณ์ "สร้าง" อัตโนมัติ
create function public.log_production_order_created()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.production_order_events (production_order_id, event_type, to_status, created_by)
  values (new.id, 'created', new.status, auth.uid());
  return new;
end;
$$;

create trigger production_orders_log_created
  after insert on public.production_orders
  for each row execute function public.log_production_order_created();

-- ---------------------------------------------------------------------
-- เปลี่ยนสถานะ (ทางเดียวที่เปลี่ยนได้)
-- ลำดับที่อนุญาต:
--   draft             → waiting_materials, ready_to_produce, cancelled
--   waiting_materials → ready_to_produce, cancelled
--   ready_to_produce  → waiting_materials (สารถูกดึงไปใช้งานอื่น), in_production, cancelled
--   in_production     → awaiting_packing
--   awaiting_packing  → packed
--   packed            → shipped_closed
--   shipped_closed / cancelled → (จบ ไม่เปลี่ยนอีก)
-- ใครเปลี่ยนได้ (ค่าเริ่มต้นเฟส 1 รอทบทวน — เฟส 2-3 ระบบจะเปลี่ยนอัตโนมัติจากใบเบิก/ผลิต/แพ็ค/ส่ง):
--   ยกเลิก = ผู้บริหาร ผู้จัดการโรงงาน · อื่น ๆ = ผู้บริหาร ผู้จัดการโรงงาน วางแผน
-- ---------------------------------------------------------------------
create function public.allowed_next_production_statuses(current_status text)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select case current_status
    when 'draft' then array['waiting_materials', 'ready_to_produce', 'cancelled']
    when 'waiting_materials' then array['ready_to_produce', 'cancelled']
    when 'ready_to_produce' then array['waiting_materials', 'in_production', 'cancelled']
    when 'in_production' then array['awaiting_packing']
    when 'awaiting_packing' then array['packed']
    when 'packed' then array['shipped_closed']
    else array[]::text[]
  end
$$;

create function public.change_production_order_status(
  target_order_id uuid,
  new_status text,
  reason text default null
)
returns public.production_orders
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_order public.production_orders;
  previous_status text;
begin
  if new_status = 'cancelled' then
    if not public.has_position('executive', 'factory_manager') then
      raise exception 'ยกเลิกใบสั่งผลิตได้เฉพาะผู้บริหารหรือผู้จัดการโรงงาน'
        using errcode = 'insufficient_privilege';
    end if;
    if nullif(btrim(reason), '') is null then
      raise exception 'กรุณาใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
    end if;
  elsif not public.has_position('executive', 'factory_manager', 'planner') then
    raise exception 'ตำแหน่งของคุณเปลี่ยนสถานะใบสั่งผลิตไม่ได้' using errcode = 'insufficient_privilege';
  end if;

  select * into current_order from public.production_orders where id = target_order_id for update;
  if current_order.id is null then
    raise exception 'ไม่พบใบสั่งผลิต' using errcode = 'no_data_found';
  end if;
  if not new_status = any (public.allowed_next_production_statuses(current_order.status)) then
    raise exception 'เปลี่ยนสถานะจาก % เป็น % ไม่ได้', current_order.status, new_status
      using errcode = 'check_violation';
  end if;
  previous_status := current_order.status;

  update public.production_orders
  set status = new_status,
      cancel_reason = case when new_status = 'cancelled' then btrim(reason) else cancel_reason end
  where id = target_order_id
  returning * into current_order;

  insert into public.production_order_events
    (production_order_id, event_type, from_status, to_status, note, created_by)
  values (
    target_order_id,
    case when new_status = 'cancelled' then 'cancelled' else 'status_changed' end,
    previous_status,
    new_status,
    nullif(btrim(reason), ''),
    auth.uid()
  );
  return current_order;
end;
$$;
revoke all on function public.change_production_order_status(uuid, text, text) from public, anon;
grant execute on function public.change_production_order_status(uuid, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- View สำหรับหน้าจอ
-- จำนวนตามทฤษฎี = จำนวน Batch × ซองต่อ Batch ของ BOM
-- ตัวอย่าง: 5 Batch × 9,000 ซอง = 45,000 ซอง (= 50 ลัง ของ SKU ที่ 1 ลัง 900 ซอง)
-- ---------------------------------------------------------------------
create view public.v_production_orders
with (security_invoker = true)
as
select
  production_order.*,
  production_order.customer_id is null as is_make_to_stock,
  customer.name as customer_name,
  customer_po.document_number as customer_po_number,
  customer_po.customer_reference,
  sku.code as sku_code,
  sku.name as sku_name,
  bom.version as bom_version,
  production_order.planned_batch_count * bom.output_base_units_per_batch as planned_base_units
from public.production_orders as production_order
join public.skus as sku on sku.id = production_order.sku_id
join public.boms as bom on bom.id = production_order.bom_id
left join public.customers as customer on customer.id = production_order.customer_id
left join public.customer_po_items as po_item on po_item.id = production_order.customer_po_item_id
left join public.customer_purchase_orders as customer_po on customer_po.id = po_item.customer_po_id;
comment on view public.v_production_orders is 'ใบสั่งผลิต + ชื่อลูกค้า/SKU/เลข PO + จำนวนตามทฤษฎี';

-- ความคืบหน้าต่อรายการ PO ลูกค้า: สั่งเท่าไร วางแผนผลิตไปแล้วเท่าไร (ไม่นับใบที่ยกเลิก)
-- ตัวอย่าง: สั่ง 45,000 ซอง · มีใบสั่งผลิต 3 Batch × 9,000 = 27,000 → ยังต้องวางแผนอีก 18,000
create view public.v_customer_po_item_progress
with (security_invoker = true)
as
select
  item.id as customer_po_item_id,
  item.customer_po_id,
  item.sku_id,
  item.ordered_base_units,
  coalesce(sum(production_order.planned_batch_count * bom.output_base_units_per_batch)
    filter (where production_order.status <> 'cancelled'), 0) as planned_base_units,
  item.ordered_base_units - coalesce(sum(production_order.planned_batch_count * bom.output_base_units_per_batch)
    filter (where production_order.status <> 'cancelled'), 0) as remaining_base_units
from public.customer_po_items as item
left join public.production_orders as production_order on production_order.customer_po_item_id = item.id
left join public.boms as bom on bom.id = production_order.bom_id
group by item.id;
comment on view public.v_customer_po_item_progress is 'ยอดสั่ง vs ยอดที่มีใบสั่งผลิตแล้ว ต่อรายการ PO ลูกค้า';

revoke all on public.v_production_orders, public.v_customer_po_item_progress from anon, public;
grant select on public.v_production_orders, public.v_customer_po_item_progress to authenticated;

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array['production_orders', 'production_order_events'] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
  end loop;
end;
$$;

alter table public.production_orders enable row level security;
alter table public.production_order_events enable row level security;
revoke all on public.production_orders, public.production_order_events from anon;

-- สถานะแก้ตรงไม่ได้: ถอนสิทธิ์ update ทั้งตาราง แล้วให้คืนเฉพาะคอลัมน์ที่แก้ได้
revoke update on public.production_orders from authenticated;
grant update (customer_po_item_id, sku_id, bom_id, planned_batch_count, due_date, notes)
  on public.production_orders to authenticated;

create policy production_orders_select on public.production_orders
  for select to authenticated using (public.is_active_staff());
create policy production_orders_insert on public.production_orders
  for insert to authenticated with check (public.has_position('executive', 'factory_manager', 'planner'));
create policy production_orders_update on public.production_orders
  for update to authenticated
  using (public.has_position('executive', 'factory_manager', 'planner'))
  with check (public.has_position('executive', 'factory_manager', 'planner'));

-- ไทม์ไลน์: ทุกคนอ่านได้ · พนักงานเพิ่มได้เฉพาะ "หมายเหตุ" (เหตุการณ์อื่นระบบบันทึกเอง) · แก้/ลบไม่ได้
create policy production_order_events_select on public.production_order_events
  for select to authenticated using (public.is_active_staff());
create policy production_order_events_insert_note on public.production_order_events
  for insert to authenticated
  with check (public.is_active_staff() and event_type = 'note');

-- #####################################################################
-- ส่วนที่ 3/4: 202611241020_planning_activities.sql
-- #####################################################################

-- =====================================================================
-- Migration 7: กิจกรรมบนกระดานแผนผลิต / ตารางงานรวม (Blueprint 4.3)
-- ทำอะไร:
--   plan_activities              การ์ด 1 ใบ = 1 กิจกรรมของใบสั่งผลิต (เบิก-ชั่ง ผสม บรรจุ แพ็ค ส่ง) + ห้อง + ช่วงเวลา
--   v_master_schedule            ตารางงานรวม (หน้าจอกรองช่วง 3/7/15 วันเอง) พร้อมเลขใบสั่ง/SKU/ห้อง
--   v_room_schedule_conflicts    คู่การ์ดที่ใช้ห้องเดียวกันเวลาซ้อนกัน (คิวชนห้อง) — แสดงเตือน ไม่บล็อก
--   shift_production_order_activities()  เลื่อนทุกการ์ดที่ยังไม่เสร็จของใบสั่งผลิตทีเดียว ("เลื่อนทั้งชุดคลิกเดียว")
-- กติกาสำคัญ:
--   - วางแผนเป็นเจ้าของวันที่ (Blueprint 4.3): เพิ่ม/แก้/เลื่อนการ์ด = วางแผน ผู้บริหาร
--     ฝ่ายอื่น "ขอเลื่อน" — ตารางคำขอจะทำพร้อมหน้าจอ (รอ mockup)
--   - การ์ด "สารเข้า" มาจากนัดของเข้า (ข้อ 5 จัดซื้อ) จะรวมเข้า v_master_schedule ภายหลัง
--   - คิวชนห้อง = เตือนเท่านั้น (ค่าเริ่มต้นรอทบทวน) เพราะบางงานใช้ห้องร่วมกันได้จริง
--   - ใบสั่งผลิตที่ยกเลิกแล้ว ไม่นับในตารางและการชนห้อง
-- Rollback: supabase/rollbacks/202611241020_planning_activities.rollback.sql
-- =====================================================================

create table public.plan_activities (
  id uuid primary key default gen_random_uuid(),
  production_order_id uuid not null references public.production_orders (id),
  -- dispense_weigh เบิก-ชั่ง · mixing ผสม · filling บรรจุ · packing แพ็ค · shipping ส่ง
  activity_type text not null
    check (activity_type in ('dispense_weigh', 'mixing', 'filling', 'packing', 'shipping')),
  production_room_id uuid references public.production_rooms (id),  -- แพ็ค/ส่ง อาจไม่ใช้ห้องผลิต
  planned_start timestamptz not null,
  planned_end timestamptz not null,
  status text not null default 'planned' check (status in ('planned', 'in_progress', 'done', 'cancelled')),
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (planned_end > planned_start)
);
comment on table public.plan_activities is 'การ์ดกิจกรรมบนกระดานแผนผลิต (ห้อง × ช่วงเวลา) ต่อใบสั่งผลิต';

create index plan_activities_time_idx on public.plan_activities (planned_start, planned_end);
create index plan_activities_room_idx on public.plan_activities (production_room_id, planned_start);
create index plan_activities_order_idx on public.plan_activities (production_order_id);

-- ห้องที่ปิดใช้งาน หรือใบสั่งผลิตที่จบ/ยกเลิกแล้ว ลงการ์ดใหม่ไม่ได้
create function public.validate_plan_activity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_status text;
  room_changed boolean := true;
begin
  if tg_op = 'UPDATE' then
    room_changed := new.production_room_id is distinct from old.production_room_id;
    if new.production_order_id is distinct from old.production_order_id then
      raise exception 'ย้ายการ์ดไปใบสั่งผลิตอื่นไม่ได้' using errcode = 'check_violation';
    end if;
  end if;

  select status into order_status from public.production_orders where id = new.production_order_id;
  if tg_op = 'INSERT' and order_status in ('shipped_closed', 'cancelled') then
    raise exception 'ใบสั่งผลิตนี้ปิดงานหรือยกเลิกแล้ว ลงแผนเพิ่มไม่ได้' using errcode = 'check_violation';
  end if;

  if room_changed and new.production_room_id is not null and not exists (
    select 1 from public.production_rooms where id = new.production_room_id and is_active
  ) then
    raise exception 'ห้องผลิตนี้ปิดใช้งานอยู่' using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create trigger plan_activities_validate
  before insert or update on public.plan_activities
  for each row execute function public.validate_plan_activity();

-- ---------------------------------------------------------------------
-- ตารางงานรวม (ไม่รวมการ์ดที่ยกเลิก และใบสั่งผลิตที่ยกเลิก)
-- หน้าจอกรองช่วงวันเอง เช่น 7 วัน: where planned_start < วันนี้ + 7 and planned_end > วันนี้
-- ---------------------------------------------------------------------
create view public.v_master_schedule
with (security_invoker = true)
as
select
  activity.id,
  activity.production_order_id,
  production_order.document_number as production_order_number,
  production_order.status as production_order_status,
  production_order.due_date,
  sku.code as sku_code,
  sku.name as sku_name,
  activity.activity_type,
  activity.production_room_id,
  room.code as room_code,
  activity.planned_start,
  activity.planned_end,
  activity.status,
  activity.notes
from public.plan_activities as activity
join public.production_orders as production_order on production_order.id = activity.production_order_id
join public.skus as sku on sku.id = production_order.sku_id
left join public.production_rooms as room on room.id = activity.production_room_id
where activity.status <> 'cancelled'
  and production_order.status <> 'cancelled';
comment on view public.v_master_schedule is 'ตารางงานรวม / กระดานแผน (Blueprint 4.3)';

-- คิวชนห้อง: ห้องเดียวกัน ช่วงเวลาซ้อนกัน (เริ่มก่อนอีกใบจบ และจบหลังอีกใบเริ่ม)
-- ตัวอย่าง: L1 08:00-12:00 กับ L1 11:00-15:00 → ชน · L1 08:00-12:00 กับ L1 12:00-15:00 → ไม่ชน (ต่อกันพอดี)
-- นับเฉพาะการ์ดที่ยังไม่เสร็จ/ไม่ยกเลิก · แต่ละคู่แสดงครั้งเดียว
create view public.v_room_schedule_conflicts
with (security_invoker = true)
as
select
  first_activity.production_room_id,
  first_activity.room_code,
  first_activity.id as first_activity_id,
  first_activity.production_order_number as first_production_order_number,
  first_activity.planned_start as first_start,
  first_activity.planned_end as first_end,
  second_activity.id as second_activity_id,
  second_activity.production_order_number as second_production_order_number,
  second_activity.planned_start as second_start,
  second_activity.planned_end as second_end
from public.v_master_schedule as first_activity
join public.v_master_schedule as second_activity
  on second_activity.production_room_id = first_activity.production_room_id
  and first_activity.id < second_activity.id
  and first_activity.planned_start < second_activity.planned_end
  and second_activity.planned_start < first_activity.planned_end
where first_activity.status in ('planned', 'in_progress')
  and second_activity.status in ('planned', 'in_progress');
comment on view public.v_room_schedule_conflicts is 'คู่การ์ดที่ใช้ห้องเดียวกันเวลาซ้อนกัน (เตือนวางแผน)';

revoke all on public.v_master_schedule, public.v_room_schedule_conflicts from anon, public;
grant select on public.v_master_schedule, public.v_room_schedule_conflicts to authenticated;

-- ---------------------------------------------------------------------
-- เลื่อนทั้งชุด: ขั้นล่าช้า → เลื่อนทุกการ์ดที่ยังไม่เสร็จของใบสั่งผลิตเดียวกันเท่ากัน (Blueprint 4.3)
-- ตัวอย่าง: ผสมล่าช้า 1 วัน → shift_production_order_activities(<id>, interval '1 day')
--          การ์ดบรรจุ แพ็ค ส่ง ที่ยัง planned เลื่อนตาม +1 วัน · การ์ดที่ done แล้วไม่ขยับ
-- ใช้สิทธิ์ของผู้เรียก (RLS: วางแผน/ผู้บริหาร) · คืนจำนวนการ์ดที่เลื่อน
-- ---------------------------------------------------------------------
create function public.shift_production_order_activities(
  target_order_id uuid,
  shift_by interval,
  from_time timestamptz default null   -- เลื่อนเฉพาะการ์ดที่เริ่มตั้งแต่เวลานี้ (ว่าง = ทุกการ์ดที่ยังไม่เสร็จ)
)
returns integer
language plpgsql
set search_path = ''
as $$
declare
  shifted_count integer;
begin
  update public.plan_activities
  set planned_start = planned_start + shift_by,
      planned_end = planned_end + shift_by
  where production_order_id = target_order_id
    and status = 'planned'
    and (from_time is null or planned_start >= from_time);
  get diagnostics shifted_count = row_count;
  return shifted_count;
end;
$$;
revoke all on function public.shift_production_order_activities(uuid, interval, timestamptz) from public, anon;
grant execute on function public.shift_production_order_activities(uuid, interval, timestamptz) to authenticated;

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
create trigger plan_activities_set_audit_columns
  before insert or update on public.plan_activities
  for each row execute function public.set_audit_columns();
create trigger plan_activities_write_audit_log
  after insert or update or delete on public.plan_activities
  for each row execute function public.write_audit_log();

alter table public.plan_activities enable row level security;
revoke all on public.plan_activities from anon;

create policy plan_activities_select on public.plan_activities
  for select to authenticated using (public.is_active_staff());
create policy plan_activities_insert on public.plan_activities
  for insert to authenticated with check (public.has_position('executive', 'planner'));
create policy plan_activities_update on public.plan_activities
  for update to authenticated
  using (public.has_position('executive', 'planner'))
  with check (public.has_position('executive', 'planner'));

-- #####################################################################
-- ส่วนที่ 4/4: 202611241030_material_reservations.sql
-- #####################################################################

-- =====================================================================
-- Migration 8: แผนจองสาร — วางแผนใช้สารหลายรอบ (Blueprint 4.4)
-- ทำอะไร:
--   v_bom_item_quantities          ปริมาณสารต่อ 1 Batch ของทุกรายการ BOM (ไม่มีราคา — ทุกตำแหน่งเห็น)
--   material_reservations          การจอง: SKU × BOM × จำนวน Batch ในรอบที่ 1, 2, 3 ...
--   v_reservation_material_requirements  สารที่การจองแต่ละใบต้องใช้
--   v_material_planning_requirements     ยอดสารที่ "ถูกกันไว้แล้ว" ต่อสาร = จองอยู่ + ใบสั่งผลิตที่ยังไม่เริ่มผลิต
--   convert_reservation_to_production_order()  แปลงการจองเป็นใบสั่งผลิต
-- สูตร (Blueprint 4.4): ยอดพร้อมวางแผน = สต็อกใช้ได้ − ยอดที่ถูกกันไว้แล้ว
--   ส่วน "สต็อกใช้ได้" มาจาก stock_movements ในเฟส 2 → ตอนนี้ view ให้เฉพาะยอดที่ถูกกันไว้
--   ตัวอย่าง: สาร M-0001 สต็อก 100 kg (เฟส 2) · รอบ 1 จอง 2 Batch × 25 = 50 kg · ใบสั่งผลิตร่าง 1 Batch = 25 kg
--            → กันไว้ 75 kg → พร้อมวางแผนรอบ 2 = 25 kg
-- กติกาสำคัญ:
--   - สถานะ: reserved จองอยู่ → converted แปลงเป็นใบสั่งผลิตแล้ว / cancelled ยกเลิกการจอง (จบ ไม่ย้อน)
--   - ใบสั่งผลิตนับเป็นยอดกันไว้จนเริ่มผลิต (in_production) เพราะหลังจากนั้นสารถูกเบิกออกจากคลังจริงแล้ว (เฟส 2)
--   - เพิ่ม/แก้/ยกเลิกการจอง: วางแผน ผู้บริหาร
-- Rollback: supabase/rollbacks/202611241030_material_reservations.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ปริมาณต่อ Batch (สูตรเดียวกับ v_bom_item_costs แต่ไม่มีราคา จึงให้ทุกตำแหน่งเห็น)
-- per_batch → quantity · per_packaging_level → quantity × (ซองต่อ Batch ÷ ซองต่อหน่วยของชั้นนั้น)
-- ตัวอย่าง: กล่อง 1 ใบ/กล่อง · Batch 9,000 ซอง · กล่อง = 30 ซอง → 300 ใบ/Batch
-- ---------------------------------------------------------------------
create view public.v_bom_item_quantities
with (security_invoker = true)
as
select
  item.id as bom_item_id,
  item.bom_id,
  item.material_id,
  material.code as material_code,
  material.stock_unit,
  case
    when item.usage_basis = 'per_batch' then item.quantity
    else item.quantity * bom.output_base_units_per_batch
      / nullif(public.sku_base_units_per_level(bom.sku_id, item.packaging_level), 0)
  end as quantity_per_batch
from public.bom_items as item
join public.boms as bom on bom.id = item.bom_id
join public.materials as material on material.id = item.material_id;
comment on view public.v_bom_item_quantities is 'ปริมาณสารต่อ 1 Batch (Code + จำนวน ไม่มีชื่อจริง/ราคา)';

-- ---------------------------------------------------------------------
-- การจอง
-- ---------------------------------------------------------------------
create table public.material_reservations (
  id uuid primary key default gen_random_uuid(),
  reservation_round smallint not null check (reservation_round >= 1),   -- รอบที่ 1, 2, 3 ...
  sku_id uuid not null references public.skus (id),
  bom_id uuid not null references public.boms (id),
  planned_batch_count integer not null check (planned_batch_count > 0),
  needed_by date,                                   -- ต้องใช้สารภายในวันที่
  status text not null default 'reserved' check (status in ('reserved', 'converted', 'cancelled')),
  converted_production_order_id uuid references public.production_orders (id),
  cancel_reason text,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (status <> 'converted' or converted_production_order_id is not null),
  check (status <> 'cancelled' or nullif(btrim(cancel_reason), '') is not null)
);
comment on table public.material_reservations is 'แผนจองสาร (Blueprint 4.4) — จองสารล่วงหน้าเป็นรอบ แล้วแปลงเป็นใบสั่งผลิต/ยกเลิก';

create index material_reservations_status_idx on public.material_reservations (status, reservation_round);

-- ตรวจ: BOM ต้องเป็นของ SKU และใช้งานอยู่ตอนจอง · จองที่จบแล้ว (แปลง/ยกเลิก) แก้ไม่ได้
create function public.validate_material_reservation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  bom_row record;
begin
  if tg_op = 'UPDATE' and old.status <> 'reserved' then
    raise exception 'การจองนี้ % แล้ว แก้ไม่ได้', case old.status when 'converted' then 'แปลงเป็นใบสั่งผลิต' else 'ยกเลิก' end
      using errcode = 'check_violation';
  end if;

  select bom.sku_id, bom.status into bom_row from public.boms as bom where bom.id = new.bom_id;
  if bom_row.sku_id is distinct from new.sku_id then
    raise exception 'BOM ที่เลือกไม่ใช่ของ SKU นี้' using errcode = 'check_violation';
  end if;
  if tg_op = 'INSERT' then
    if bom_row.status <> 'active' then
      raise exception 'ต้องจองด้วย BOM เวอร์ชันที่ใช้งานอยู่ (active)' using errcode = 'check_violation';
    end if;
    new.status := 'reserved';
    new.converted_production_order_id := null;
  end if;
  return new;
end;
$$;

create trigger material_reservations_validate
  before insert or update on public.material_reservations
  for each row execute function public.validate_material_reservation();

-- ---------------------------------------------------------------------
-- สารที่การจองแต่ละใบต้องใช้ = ปริมาณต่อ Batch × จำนวน Batch
-- ตัวอย่าง: จอง 2 Batch · M-0001 25 kg/Batch → 50 kg
-- ---------------------------------------------------------------------
create view public.v_reservation_material_requirements
with (security_invoker = true)
as
select
  reservation.id as reservation_id,
  reservation.reservation_round,
  reservation.status,
  reservation.needed_by,
  quantity.material_id,
  quantity.material_code,
  quantity.stock_unit,
  quantity.quantity_per_batch * reservation.planned_batch_count as required_quantity
from public.material_reservations as reservation
join public.v_bom_item_quantities as quantity on quantity.bom_id = reservation.bom_id;
comment on view public.v_reservation_material_requirements is 'สารที่การจองแต่ละใบต้องใช้ (Code + จำนวน)';

-- ยอดที่ถูกกันไว้แล้วต่อสาร (ใช้คำนวณยอดพร้อมวางแผนรอบถัดไป)
--   reserved_quantity          จากการจองที่ยัง reserved
--   production_order_quantity  จากใบสั่งผลิตที่ยังไม่เริ่มผลิต (ร่าง/รอวัตถุดิบ/พร้อมผลิต)
--   earliest_needed_by         วันที่ต้องใช้เร็วที่สุด (ช่วยดูวันคาดหมด)
create view public.v_material_planning_requirements
with (security_invoker = true)
as
with committed_quantities as (
  select
    requirement.material_id,
    requirement.required_quantity as reserved_quantity,
    0::numeric as production_order_quantity,
    requirement.needed_by
  from public.v_reservation_material_requirements as requirement
  where requirement.status = 'reserved'
  union all
  select
    quantity.material_id,
    0,
    quantity.quantity_per_batch * production_order.planned_batch_count,
    production_order.due_date
  from public.production_orders as production_order
  join public.v_bom_item_quantities as quantity on quantity.bom_id = production_order.bom_id
  where production_order.status in ('draft', 'waiting_materials', 'ready_to_produce')
)
select
  material.id as material_id,
  material.code as material_code,
  material.stock_unit,
  sum(committed.reserved_quantity) as reserved_quantity,
  sum(committed.production_order_quantity) as production_order_quantity,
  sum(committed.reserved_quantity + committed.production_order_quantity) as total_committed_quantity,
  min(committed.needed_by) as earliest_needed_by
from committed_quantities as committed
join public.materials as material on material.id = committed.material_id
group by material.id;
comment on view public.v_material_planning_requirements is 'ยอดสารที่ถูกกันไว้ต่อสาร (จอง + ใบสั่งผลิตที่ยังไม่ผลิต) — ลบจากสต็อกเฟส 2 = ยอดพร้อมวางแผน';

revoke all on public.v_bom_item_quantities, public.v_reservation_material_requirements,
  public.v_material_planning_requirements from anon, public;
grant select on public.v_bom_item_quantities, public.v_reservation_material_requirements,
  public.v_material_planning_requirements to authenticated;

-- ---------------------------------------------------------------------
-- แปลงการจองเป็นใบสั่งผลิต (SKU/BOM/จำนวน Batch เดียวกัน) ในคำสั่งเดียว
-- ใช้สิทธิ์ผู้เรียก: ต้องสร้างใบสั่งผลิตได้ (RLS) และแก้การจองได้
-- ---------------------------------------------------------------------
create function public.convert_reservation_to_production_order(
  target_reservation_id uuid,
  due_date date default null,
  customer_po_item_id uuid default null
)
returns public.production_orders
language plpgsql
set search_path = ''
as $$
declare
  reservation public.material_reservations;
  new_order public.production_orders;
begin
  select * into reservation from public.material_reservations
  where id = target_reservation_id and status = 'reserved'
  for update;
  if reservation.id is null then
    raise exception 'ไม่พบการจองที่ยังจองอยู่ หรือไม่มีสิทธิ์' using errcode = 'no_data_found';
  end if;

  insert into public.production_orders (customer_po_item_id, sku_id, bom_id, planned_batch_count, due_date, notes)
  values (customer_po_item_id, reservation.sku_id, reservation.bom_id, reservation.planned_batch_count,
          coalesce(due_date, reservation.needed_by),
          'แปลงจากแผนจองรอบ ' || reservation.reservation_round)
  returning * into new_order;

  update public.material_reservations
  set status = 'converted', converted_production_order_id = new_order.id
  where id = target_reservation_id;
  if not found then
    raise exception 'ไม่มีสิทธิ์แก้การจอง' using errcode = 'insufficient_privilege';
  end if;
  return new_order;
end;
$$;
revoke all on function public.convert_reservation_to_production_order(uuid, date, uuid) from public, anon;
grant execute on function public.convert_reservation_to_production_order(uuid, date, uuid) to authenticated;

-- ---------------------------------------------------------------------
-- audit + RLS
-- ---------------------------------------------------------------------
create trigger material_reservations_set_audit_columns
  before insert or update on public.material_reservations
  for each row execute function public.set_audit_columns();
create trigger material_reservations_write_audit_log
  after insert or update or delete on public.material_reservations
  for each row execute function public.write_audit_log();

alter table public.material_reservations enable row level security;
revoke all on public.material_reservations from anon;

create policy material_reservations_select on public.material_reservations
  for select to authenticated using (public.is_active_staff());
create policy material_reservations_insert on public.material_reservations
  for insert to authenticated with check (public.has_position('executive', 'planner'));
create policy material_reservations_update on public.material_reservations
  for update to authenticated
  using (public.has_position('executive', 'planner'))
  with check (public.has_position('executive', 'planner'));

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
  ('202611241000', 'document_numbers_and_customer_orders'),
  ('202611241010', 'production_orders'),
  ('202611241020', 'planning_activities'),
  ('202611241030', 'material_reservations')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202611241000', '202611241010', '202611241020', '202611241030')) <> 4 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
