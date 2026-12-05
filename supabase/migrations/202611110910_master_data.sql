-- =====================================================================
-- Migration 2/4: ข้อมูลหลัก (Blueprint หัวข้อ 7)
-- ทำอะไร: สร้างตาราง
--   ประเภทสาร · กลุ่มสาร · สาร (Code M-xxxx) + ชื่อจริงแยกตารางลับ · Supplier · สาร↔Supplier · ราคาสาร
--   ลูกค้า + เงื่อนไขการเงินลูกค้า · SKU + หน่วยบรรจุ + ราคาขาย · ห้องผลิต · ห้องคลัง
-- กติกาสำคัญ:
--   - ข้อมูลลับแยกเป็นตารางของตัวเอง (material_secrets, material_prices, sku_prices ฯลฯ)
--     แล้วล็อกด้วย RLS ใน migration 4/4 → ตำแหน่งที่ไม่มีสิทธิ์ "ไม่ได้รับข้อมูลเลย" ไม่ใช่แค่ซ่อนใน UI
--   - Code สาร = M-0001 เลขรันจากฐานข้อมูลเท่านั้น ผู้ใช้กำหนดเอง/แก้ไขไม่ได้ (CLAUDE.md ข้อ 4)
--   - ราคาเก็บเป็นประวัติแถวต่อแถว (เพิ่มแถวใหม่ทุกครั้งที่ราคาเปลี่ยน ไม่แก้ทับ) ราคาล่าสุดดูจาก view
--   - ไม่มีการลบข้อมูลหลัก ให้ใช้ is_active = false
--   - เปิด RLS ทันทีที่สร้างตาราง (ระหว่างนี้ไม่มี policy = ไม่มีใครเห็น) policy อยู่ใน migration 4/4
-- Rollback: supabase/rollbacks/202611110910_master_data.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ประเภทสาร = ประเภทรายการใน BOM (Blueprint 11.3: วัตถุดิบ บรรจุภัณฑ์ กันชื้น ฉลาก อื่นๆ เพิ่มได้)
-- ---------------------------------------------------------------------
create table public.material_categories (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[a-z][a-z0-9_]*$'),
  name_th text not null unique,
  sort_order smallint not null default 100,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.material_categories is 'ประเภทสาร/รายการ BOM เช่น วัตถุดิบ บรรจุภัณฑ์ กันชื้น ฉลาก (เพิ่มได้)';

insert into public.material_categories (code, name_th, sort_order) values
  ('raw_material', 'วัตถุดิบ',     1),
  ('packaging',    'บรรจุภัณฑ์',   2),
  ('desiccant',    'กันชื้น',      3),
  ('label',        'ฉลาก',        4),
  ('other',        'อื่นๆ',        99);

-- ---------------------------------------------------------------------
-- กลุ่มสาร (เช่น "วิตามิน", "สารให้ความหวาน") — ชื่อกลุ่มบอกใบ้สูตรได้ จึงเห็นเฉพาะคนที่เห็นชื่อสาร
-- ---------------------------------------------------------------------
create table public.material_groups (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.material_groups is 'กลุ่มสาร — ลับ เห็นเฉพาะตำแหน่งที่เห็นชื่อสารจริง (Blueprint 11.2)';

-- ---------------------------------------------------------------------
-- สาร (วัตถุดิบ/บรรจุภัณฑ์/ฉลาก ฯลฯ) — ส่วน "ไม่ลับ" ทุกตำแหน่งเห็นได้
-- ---------------------------------------------------------------------
create sequence public.material_code_seq as integer start with 1 minvalue 1;
comment on sequence public.material_code_seq is 'เลขรัน Code สาร (เลขที่ข้ามไปเพราะยกเลิกการบันทึก จะไม่ถูกใช้ซ้ำ)';

-- หน่วยสต็อกที่รองรับ — เพิ่มได้ผ่าน migration (ต้นทุน/ใบเบิกคิดตามหน่วยนี้ จึงต้องควบคุม)
-- ตัวอย่าง: วัตถุดิบ = kg, ซองฟอยล์/กล่อง/ลัง/ฉลาก = pcs
create table public.materials (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^M-[0-9]{4,}$'),
  category_code text not null references public.material_categories (code),
  material_group_id uuid references public.material_groups (id),
  stock_unit text not null check (stock_unit in ('kg', 'g', 'l', 'ml', 'pcs')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.materials is 'สาร/วัสดุ ส่วนที่ทุกตำแหน่งเห็น (Code, ประเภท, หน่วย) — ชื่อจริงอยู่ที่ material_secrets';
comment on column public.materials.code is 'M-0001 เลขรันล้วน ไม่สื่อความ ระบบออกให้เอง แก้ไม่ได้';
comment on column public.materials.stock_unit is 'หน่วยนับสต็อก/ราคา/BOM ของสารนี้ เช่น kg หรือ pcs';

create index materials_category_code_idx on public.materials (category_code);

-- ออก Code ใหม่ทุกครั้งที่เพิ่มสาร (ไม่สนค่าที่ผู้ใช้ส่งมา) และห้ามแก้ Code ภายหลัง
-- ตัวอย่าง: เลข 1 → M-0001 · 10000 → M-10000 (lpad จะตัดเลขเกิน 4 หลัก จึงต้องแยกกรณี)
create function public.assign_material_code()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  running_number integer;
begin
  if tg_op = 'INSERT' then
    running_number := nextval('public.material_code_seq');
    new.code := 'M-' || case
      when running_number < 10000 then lpad(running_number::text, 4, '0')
      else running_number::text
    end;
  elsif new.code is distinct from old.code then
    raise exception 'ห้ามแก้ Code สาร (% → %)', old.code, new.code
      using errcode = 'check_violation';
  end if;
  return new;
end;
$$;

create trigger materials_assign_code
  before insert or update on public.materials
  for each row execute function public.assign_material_code();

-- ---------------------------------------------------------------------
-- ชื่อสารจริง (ลับ) — 1 แถวต่อ 1 สาร
-- ---------------------------------------------------------------------
create table public.material_secrets (
  id uuid primary key default gen_random_uuid(),
  material_id uuid not null unique references public.materials (id),
  name text not null check (btrim(name) <> ''),
  notes text,                          -- หมายเหตุอาจบอกชื่อสาร จึงเก็บในตารางลับ
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.material_secrets is 'ชื่อสารจริง — ลับ Blueprint 11.2 (เห็น: ผู้บริหาร R&D จัดซื้อ คลัง QC)';

-- กันสร้างสารซ้ำ: ชื่อเดียวกัน (ไม่สนตัวพิมพ์เล็ก/ใหญ่ และช่องว่างหัวท้าย) มีได้ 1 Code
create unique index material_secrets_name_unique_idx on public.material_secrets (lower(btrim(name)));

-- ---------------------------------------------------------------------
-- Supplier
-- ---------------------------------------------------------------------
create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  contact_name text,
  phone text,
  email text,
  line_id text,
  address text,
  tax_id text,
  payment_terms_days integer check (payment_terms_days >= 0),  -- เครดิตกี่วัน
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.suppliers is 'ผู้ขายวัตถุดิบ/บรรจุภัณฑ์ (PO Supplier ใช้ชื่อสารจริง ตาม 11.2)';

create unique index suppliers_name_unique_idx on public.suppliers (lower(btrim(name)));

-- สารนี้ซื้อจาก Supplier ไหน ใช้ชื่อ/รหัสสินค้าของ Supplier ว่าอะไร — ลับ (ชื่อสินค้า Supplier = ชื่อสารจริง)
create table public.material_suppliers (
  id uuid primary key default gen_random_uuid(),
  material_id uuid not null references public.materials (id),
  supplier_id uuid not null references public.suppliers (id),
  supplier_item_name text,
  supplier_item_code text,
  is_preferred boolean not null default false,
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (material_id, supplier_id)
);
comment on table public.material_suppliers is 'สาร ↔ Supplier — ลับ (เห็นเหมือนชื่อสารจริง)';

-- ---------------------------------------------------------------------
-- ราคาสาร (ประวัติ) — ใช้คิดต้นทุน BOM 2 แบบ (Blueprint 11.3)
--   standard      = ต้นทุนมาตรฐาน (ผู้บริหาร/จัดซื้อตั้ง)
--   last_purchase = ราคาซื้อล่าสุด (เฟส 1 ข้อ 5 จะเพิ่มอัตโนมัติจาก PO)
-- ราคาเป็น "บาทต่อ stock_unit ของสาร" เช่น วัตถุดิบ 120 บาท/kg, กล่อง 3 บาท/pcs
-- ---------------------------------------------------------------------
create table public.material_prices (
  id uuid primary key default gen_random_uuid(),
  material_id uuid not null references public.materials (id),
  supplier_id uuid references public.suppliers (id),
  price_type text not null check (price_type in ('standard', 'last_purchase')),
  unit_price numeric(14, 4) not null check (unit_price >= 0),
  effective_from date not null default current_date,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.material_prices is 'ประวัติราคาสาร (บาท/หน่วยสต็อก) — เพิ่มแถวใหม่เมื่อเปลี่ยน ไม่แก้ทับ · ลับ: ผู้บริหาร R&D จัดซื้อ';

create index material_prices_latest_idx
  on public.material_prices (material_id, price_type, effective_from desc, created_at desc);

-- ---------------------------------------------------------------------
-- ลูกค้า
-- ---------------------------------------------------------------------
create table public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  contact_name text,
  phone text,
  email text,
  line_id text,
  address text,
  tax_id text,
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.customers is 'ลูกค้า OEM (ข้อมูลติดต่อ) — เงื่อนไขเครดิต/มัดจำอยู่ที่ customer_finance_terms';

create unique index customers_name_unique_idx on public.customers (lower(btrim(name)));

-- เงื่อนไขการเงินลูกค้า (Blueprint 4.1 เครดิต มัดจำ · 10: การเงินเฉพาะผู้บริหาร)
-- ตัวอย่าง: เครดิต 30 วัน มัดจำ 50% → PO 100,000 บาท จ่ายมัดจำ 50,000 ก่อนผลิต
create table public.customer_finance_terms (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null unique references public.customers (id),
  credit_days integer not null default 0 check (credit_days >= 0),
  deposit_percent numeric(5, 2) not null default 0 check (deposit_percent between 0 and 100),
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.customer_finance_terms is 'เครดิต/มัดจำของลูกค้า — เฉพาะผู้บริหาร';

-- ---------------------------------------------------------------------
-- SKU (สินค้าที่ผลิตให้ลูกค้า) — ผูก BOM ใน migration 3/4
-- ---------------------------------------------------------------------
create table public.skus (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (btrim(code) <> ''),
  name text not null,
  customer_id uuid references public.customers (id),   -- null = สินค้าไม่ผูกลูกค้า (เช่น ผลิตเก็บ)
  description text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.skus is 'สินค้า (SKU) — รูปสินค้าจะเก็บในตาราง attachments (เฟสถัดไป)';

create index skus_customer_id_idx on public.skus (customer_id);

-- หน่วยบรรจุของ SKU (Blueprint 4.1 ซอง→กล่อง→ลัง ตั้งได้ · 10: บรรจุ 3 ชั้น)
-- ตัวอย่าง: ชั้น 1 ซอง (1) · ชั้น 2 กล่อง (30 ซอง) · ชั้น 3 ลัง (30 กล่อง) → 1 ลัง = 900 ซอง
--          50 ลัง = 50 × 30 × 30 = 45,000 ซอง
create table public.sku_packaging_levels (
  id uuid primary key default gen_random_uuid(),
  sku_id uuid not null references public.skus (id),
  level smallint not null check (level between 1 and 3),
  unit_name text not null check (btrim(unit_name) <> ''),
  units_per_level_below integer not null check (units_per_level_below >= 1),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (sku_id, level),
  -- ชั้น 1 คือหน่วยเล็กสุด จึงต้องเป็น 1 เสมอ
  check (level <> 1 or units_per_level_below = 1)
);
comment on table public.sku_packaging_levels is 'ชั้นบรรจุของ SKU: units_per_level_below = มีกี่หน่วยของชั้นก่อนหน้า';

-- ราคาขาย/ราคาตกลงของ SKU (ประวัติ) — เฉพาะผู้บริหาร (Blueprint 3, 4.1)
-- ตัวอย่าง: ราคา 2.50 บาทต่อหน่วยชั้น 1 (ซอง) หรือ 2,250 บาทต่อชั้น 3 (ลัง)
create table public.sku_prices (
  id uuid primary key default gen_random_uuid(),
  sku_id uuid not null references public.skus (id),
  packaging_level smallint not null check (packaging_level between 1 and 3),
  unit_price numeric(14, 4) not null check (unit_price >= 0),
  effective_from date not null default current_date,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.sku_prices is 'ราคาขายที่ตกลงกับลูกค้า (ประวัติ) — เฉพาะผู้บริหาร';

create index sku_prices_latest_idx
  on public.sku_prices (sku_id, effective_from desc, created_at desc);

-- ---------------------------------------------------------------------
-- ห้องผลิต (Blueprint 4.3: 8 ห้อง L1-L4 ใหญ่, S1-S4 เล็ก แก้ได้ · DECISIONS: วางแผนตั้ง ID เอง)
-- ---------------------------------------------------------------------
create table public.production_rooms (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (btrim(code) <> ''),
  name text not null,
  room_size text not null check (room_size in ('large', 'small')),
  sort_order smallint not null default 100,
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.production_rooms is 'ห้องผลิต ใช้บนกระดานแผนผลิต (เช็คคิวชนห้อง)';

insert into public.production_rooms (code, name, room_size, sort_order) values
  ('L1', 'ห้องใหญ่ 1', 'large', 1),
  ('L2', 'ห้องใหญ่ 2', 'large', 2),
  ('L3', 'ห้องใหญ่ 3', 'large', 3),
  ('L4', 'ห้องใหญ่ 4', 'large', 4),
  ('S1', 'ห้องเล็ก 1', 'small', 5),
  ('S2', 'ห้องเล็ก 2', 'small', 6),
  ('S3', 'ห้องเล็ก 3', 'small', 7),
  ('S4', 'ห้องเล็ก 4', 'small', 8);

-- ---------------------------------------------------------------------
-- ห้องคลัง / ตำแหน่งเก็บ (from_location / to_location ของ stock_movements ในเฟส 2)
--   main             คลังหลัก (Lot + FIFO)
--   wip              WIP — สร้างเองได้หลายห้อง (เฟส 2 จะผูกสินค้า/ใบสั่งผลิต)
--   awaiting_packing รอแพ็ค
--   fg               สินค้าสำเร็จรูป (นับเป็นลัง)
--   quarantine       กักกัน (QC ไม่ผ่าน) — ยังไม่สร้างห้องเริ่มต้น รอยืนยันว่าเป็นห้องหรือเป็นสถานะ Lot
-- ---------------------------------------------------------------------
create table public.storage_locations (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (btrim(code) <> ''),
  name text not null,
  location_type text not null
    check (location_type in ('main', 'wip', 'awaiting_packing', 'fg', 'quarantine')),
  sort_order smallint not null default 100,
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.storage_locations is 'ห้องคลัง/ตำแหน่งเก็บ: คลังหลัก WIP รอแพ็ค FG กักกัน';

insert into public.storage_locations (code, name, location_type, sort_order) values
  ('MAIN',     'คลังหลัก', 'main',             1),
  ('PACK-WAIT', 'รอแพ็ค',  'awaiting_packing', 2),
  ('FG',       'คลัง FG',  'fg',               3);

-- ---------------------------------------------------------------------
-- trigger ผู้ทำ+เวลา และ audit_log ทุกตารางในไฟล์นี้ · เปิด RLS ทันที
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'material_categories', 'material_groups', 'materials', 'material_secrets',
    'suppliers', 'material_suppliers', 'material_prices',
    'customers', 'customer_finance_terms', 'skus', 'sku_packaging_levels', 'sku_prices',
    'production_rooms', 'storage_locations'
  ] loop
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
