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
