-- =====================================================================
-- ALL-MIGRATIONS.sql — รวม migration ทั้งหมดของ ERP 2.0 เป็นไฟล์เดียว
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ต่อด้วย supabase/FIRST-ADMIN.sql
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 4 migration ตามลำดับ:
--   1. 202611110900_users_and_positions.sql
--   2. 202611110910_master_data.sql
--   3. 202611110920_bom_and_costs.sql
--   4. 202611110930_formula_secrecy_rls.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('public.positions') is not null then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว (พบตาราง public.positions) — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/4: 202611110900_users_and_positions.sql
-- #####################################################################

-- =====================================================================
-- Migration 1/4: ผู้ใช้ ตำแหน่ง และระบบ audit พื้นฐาน
-- ทำอะไร:
--   1) ตาราง positions  = ตำแหน่งงาน 10 ตำแหน่ง (Blueprint หัวข้อ 3)
--   2) ตาราง profiles   = ข้อมูลพนักงาน 1 แถวต่อ 1 login (ผูกกับ auth.users ของ Supabase)
--   3) ฟังก์ชันเช็คสิทธิ์ตามตำแหน่ง ที่ RLS ทุกตารางใช้ (รวมความลับสูตร Blueprint 11.2)
--   4) trigger เติมผู้ทำ+เวลา (created_by/updated_by) อัตโนมัติ และตาราง audit_log
-- กติกาสำคัญ:
--   - สิทธิ์ทั้งหมดอิง position ของผู้ใช้ · ผู้ใช้ที่ยังไม่มีตำแหน่ง หรือถูกปิดใช้งาน = ไม่เห็นข้อมูลใดเลย
--   - เปลี่ยนตำแหน่งผู้ใช้ได้เฉพาะผู้บริหาร (กันพนักงานยกระดับสิทธิ์ตัวเอง)
--   - ไม่มีการลบผู้ใช้ ให้ปิดใช้งาน (is_active = false) เพื่อให้ประวัติ "ใครทำ" ยังอ่านได้
-- Rollback: supabase/rollbacks/202611110900_users_and_positions.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ตำแหน่งงาน (ข้อมูลอ้างอิง เปลี่ยนผ่าน migration เท่านั้น เพราะผูกกับสิทธิ์ในฟังก์ชันด้านล่าง)
-- ---------------------------------------------------------------------
create table public.positions (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,           -- รหัสที่โค้ดใช้ เช่น 'executive' ต้องตรง src/shared/constants/positions.js
  name_th text not null unique,        -- ชื่อที่แสดง เช่น 'ผู้บริหาร'
  sort_order smallint not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.positions is 'ตำแหน่งงาน (Blueprint 3) — สิทธิ์ทุกอย่างอิง code ของตารางนี้';

insert into public.positions (code, name_th, sort_order) values
  ('executive',       'ผู้บริหาร',       1),
  ('factory_manager', 'ผู้จัดการโรงงาน',  2),
  ('planner',         'วางแผนผลิต',     3),
  ('purchasing',      'จัดซื้อ',          4),
  ('warehouse',       'คลังสินค้า',       5),
  ('qc',              'QC',             6),
  ('production',      'ผลิต',           7),
  ('packing',         'แพ็ค',           8),
  ('assistant',       'ผู้ช่วยทั่วไป',     9),
  ('rd',              'R&D',            10);

-- ---------------------------------------------------------------------
-- ข้อมูลพนักงาน
-- ---------------------------------------------------------------------
create table public.profiles (
  -- id เดียวกับ auth.users · on delete restrict = ห้ามลบ login ที่มีประวัติ ให้ปิดใช้งานแทน
  id uuid primary key references auth.users (id) on delete restrict,
  full_name text not null,
  nickname text,
  phone text,
  -- null = เพิ่งสมัคร รอผู้บริหารกำหนดตำแหน่ง (ระหว่างนี้ไม่เห็นข้อมูลใด ๆ)
  position_code text references public.positions (code),
  is_active boolean not null default true,
  line_user_id text,                   -- เผื่อส่ง LINE รายบุคคลในเฟส 4
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.profiles is 'พนักงาน 1 คน = 1 login · ตำแหน่ง (position_code) กำหนดสิทธิ์ทั้งหมด';
comment on column public.profiles.position_code is 'null = ยังไม่ได้รับตำแหน่ง ไม่มีสิทธิ์เห็นข้อมูล';

create index profiles_position_code_idx on public.profiles (position_code);

-- ---------------------------------------------------------------------
-- ฟังก์ชันเช็คสิทธิ์ (security definer เพื่ออ่าน profiles ได้โดยไม่ติด RLS ของ profiles เอง)
-- ทุกฟังก์ชันคืน false เมื่อไม่ได้ login / ไม่มีตำแหน่ง / ถูกปิดใช้งาน
-- ---------------------------------------------------------------------
create function public.current_position_code()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select profile.position_code
  from public.profiles as profile
  where profile.id = auth.uid()
    and profile.is_active
$$;
comment on function public.current_position_code() is 'ตำแหน่งของผู้ใช้ที่ login อยู่ (null ถ้าไม่มีสิทธิ์)';

-- ตัวอย่าง: has_position('executive', 'rd') → true ถ้าผู้ใช้เป็นผู้บริหารหรือ R&D
create function public.has_position(variadic allowed_position_codes text[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.current_position_code() = any (allowed_position_codes), false)
$$;

-- พนักงานที่ใช้งานได้ (มีตำแหน่งและยังไม่ถูกปิด) — เงื่อนไขขั้นต่ำของการเห็นข้อมูลทั่วไป
create function public.is_active_staff()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.current_position_code() is not null
$$;

-- ความลับสูตร Blueprint 11.2 — ชื่อสารจริง
-- เห็น: ผู้บริหาร, R&D, จัดซื้อ, คลัง, QC, ผู้จัดการโรงงาน · ไม่เห็น: วางแผน, ผลิต, แพ็ค, ผู้ช่วย
-- ผู้จัดการโรงงาน: 11.2 ไม่ได้ระบุ → เจ้าของโปรเจกต์ยืนยัน 2569-11-24 ให้เห็นชื่อจริงเหมือนคลัง/QC (ไม่เห็น % สูตร)
create function public.can_see_material_names()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'factory_manager')
$$;

-- ความลับสูตร Blueprint 11.2 — สูตร % เห็นเฉพาะผู้บริหารและ R&D
create function public.can_see_formula_percentages()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd')
$$;

-- ต้นทุน/ราคาซื้อวัตถุดิบ: Blueprint ไม่ได้ระบุตรง ๆ (11.3 บอกแค่กำไรขั้นต้นเป็นของผู้บริหาร, 10 บอกผู้ช่วยไม่เห็นราคา)
-- → ผู้บริหาร, R&D (ทำต้นทุน+markup ตาม 4.12), จัดซื้อ (ต้องรู้ราคาซื้อ) · เจ้าของโปรเจกต์ยืนยัน 2569-11-24
create function public.can_see_costs()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing')
$$;

-- ราคาขาย / เงื่อนไขการเงินลูกค้า / กำไรขั้นต้น: เฉพาะผู้บริหาร (Blueprint 3, 10, 11.3)
create function public.can_see_sales_and_finance()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive')
$$;

-- ---------------------------------------------------------------------
-- เติมผู้ทำ+เวลาอัตโนมัติ (CLAUDE.md ข้อ 5) — ใช้กับทุกตารางที่มีคอลัมน์ created_* / updated_*
-- กติกา: ผู้ใช้ส่งค่า created_by มาเองไม่ได้ (ระบบใช้ auth.uid() เสมอ)
--        ถ้าไม่มี auth.uid() (เช่น รัน migration/ผู้ดูแลใน SQL editor) จะใช้ค่าที่ส่งมา หรือ null
-- ---------------------------------------------------------------------
create function public.set_audit_columns()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
    new.created_by := coalesce(auth.uid(), new.created_by);
  else
    -- ห้ามแก้ว่าใครสร้าง/สร้างเมื่อไร
    new.created_at := old.created_at;
    new.created_by := old.created_by;
  end if;
  new.updated_at := now();
  new.updated_by := coalesce(auth.uid(), case when tg_op = 'INSERT' then new.created_by end);
  return new;
end;
$$;

create trigger positions_set_audit_columns
  before insert or update on public.positions
  for each row execute function public.set_audit_columns();

create trigger profiles_set_audit_columns
  before insert or update on public.profiles
  for each row execute function public.set_audit_columns();

-- ---------------------------------------------------------------------
-- audit_log: ประวัติการเปลี่ยนแปลงทุกแถว (ค่าก่อน/หลัง)
-- กติกา: เขียนได้เฉพาะ trigger (ผู้ใช้เขียน/แก้/ลบเองไม่ได้) · อ่านได้เฉพาะผู้บริหาร
--        เพราะค่าก่อน/หลังอาจมีชื่อสารจริงและ % สูตร
-- หมายเหตุ: ตารางนี้คือบันทึกเอง จึงใช้ changed_by/changed_at แทน created_*/updated_*
-- ---------------------------------------------------------------------
create table public.audit_log (
  id uuid primary key default gen_random_uuid(),
  table_name text not null,
  record_id uuid,
  action text not null check (action in ('insert', 'update', 'delete')),
  old_data jsonb,
  new_data jsonb,
  changed_by uuid,
  changed_at timestamptz not null default now()
);
comment on table public.audit_log is 'ประวัติแก้ไขทุกตารางหลัก (ค่าก่อน/หลัง) — อ่านได้เฉพาะผู้บริหาร';

create index audit_log_record_idx on public.audit_log (table_name, record_id, changed_at desc);

create function public.write_audit_log()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  record_row jsonb := to_jsonb(coalesce(new, old));
begin
  insert into public.audit_log (table_name, record_id, action, old_data, new_data, changed_by)
  values (
    tg_table_name,
    (record_row ->> 'id')::uuid,
    lower(tg_op),
    case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end,
    case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end,
    auth.uid()
  );
  return coalesce(new, old);
end;
$$;

create trigger profiles_write_audit_log
  after insert or update or delete on public.profiles
  for each row execute function public.write_audit_log();

-- ---------------------------------------------------------------------
-- สมัคร login ใหม่ใน Supabase Auth → สร้าง profile อัตโนมัติ (ยังไม่มีตำแหน่ง)
-- ชื่อเริ่มต้น: raw_user_meta_data.full_name ถ้ามี ไม่งั้นใช้อีเมล
-- ---------------------------------------------------------------------
create function public.create_profile_for_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, full_name)
  values (new.id, coalesce(nullif(new.raw_user_meta_data ->> 'full_name', ''), new.email, 'ผู้ใช้ใหม่'))
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.create_profile_for_new_user();

-- ---------------------------------------------------------------------
-- RLS ของตารางในไฟล์นี้
-- ---------------------------------------------------------------------
alter table public.positions enable row level security;
alter table public.profiles enable row level security;
alter table public.audit_log enable row level security;

-- ตำแหน่ง: ทุกคนที่ login อ่านได้ (ใช้แสดงชื่อตำแหน่ง) · ไม่มีใครแก้ผ่านแอป
create policy positions_select on public.positions
  for select to authenticated using (true);

-- พนักงาน: พนักงานที่ใช้งานได้เห็นรายชื่อทุกคน (แสดง "ใครทำ") · คนที่ยังไม่มีตำแหน่งเห็นแค่ตัวเอง
create policy profiles_select on public.profiles
  for select to authenticated using (public.is_active_staff() or id = auth.uid());

-- แก้ข้อมูลพนักงาน/ตำแหน่ง/ปิดใช้งาน: เฉพาะผู้บริหาร
create policy profiles_update_by_executive on public.profiles
  for update to authenticated
  using (public.has_position('executive'))
  with check (public.has_position('executive'));

create policy audit_log_select_by_executive on public.audit_log
  for select to authenticated using (public.has_position('executive'));

-- ผู้ไม่ได้ login (anon) ไม่มีสิทธิ์ใด ๆ
revoke all on public.positions, public.profiles, public.audit_log from anon;

-- #####################################################################
-- ส่วนที่ 2/4: 202611110910_master_data.sql
-- #####################################################################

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

-- #####################################################################
-- ส่วนที่ 3/4: 202611110920_bom_and_costs.sql
-- #####################################################################

-- =====================================================================
-- Migration 3/4: BOM (สูตรการผลิตต่อ SKU) + เวอร์ชัน + ต้นทุนหลายประเภท
-- ทำอะไร:
--   boms                         หัว BOM: SKU, เวอร์ชัน, ขนาด Batch, จำนวนที่ได้ต่อ Batch
--   bom_items                    รายการในสูตร: สาร (Code) + ปริมาณ — ทุกตำแหน่งเห็น (ใช้ทำใบชั่ง/ใบเบิก)
--   bom_item_formula_percentages % ในสูตร — ลับ เห็นเฉพาะผู้บริหาร/R&D (Blueprint 11.2)
--   ฟังก์ชัน sku_base_units_per_level, activate_bom
-- กติกาสำคัญ:
--   - 1 SKU มีหลายเวอร์ชันได้ แต่ใช้งาน (active) ได้ทีละ 1 เวอร์ชัน
--   - BOM ที่ไม่ใช่ "ร่าง" ห้ามแก้รายการ/ปริมาณ (ใบสั่งผลิตที่อ้างถึงต้องย้อนดูได้ตรงเดิม)
--     ถ้าจะเปลี่ยนสูตร ให้สร้างเวอร์ชันใหม่
--   - ต้นทุนรวมเฉพาะของที่จับต้องได้ ไม่รวมค่าแรง/โสหุ้ย (Blueprint 11.3, DECISIONS 2569-10-27)
--   - views ต้นทุนอยู่ใน migration 4/4 (ต้องใช้ RLS ก่อน)
-- Rollback: supabase/rollbacks/202611110920_bom_and_costs.rollback.sql
-- =====================================================================

create table public.boms (
  id uuid primary key default gen_random_uuid(),
  sku_id uuid not null references public.skus (id),
  version integer not null check (version >= 1),
  status text not null default 'draft' check (status in ('draft', 'active', 'archived')),
  -- ขนาด Batch ตามสูตร เช่น 30 kg (หน่วยที่ชั่งผสม)
  batch_size numeric(14, 4) not null check (batch_size > 0),
  batch_unit text not null default 'kg' check (batch_unit in ('kg', 'g', 'l', 'ml')),
  -- จำนวนหน่วยเล็กสุด (ชั้น 1 เช่น ซอง) ที่ได้ต่อ 1 Batch ตามทฤษฎี ใช้คิดต้นทุน/ซอง และ Yield
  -- ตัวอย่าง: Batch 30 kg ซองละ 3.33 g → ได้ 9,000 ซอง
  output_base_units_per_batch integer not null check (output_base_units_per_batch > 0),
  notes text,
  activated_at timestamptz,
  activated_by uuid,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (sku_id, version)
);
comment on table public.boms is 'หัว BOM ต่อ SKU + เวอร์ชัน · ใช้งานได้ทีละ 1 เวอร์ชันต่อ SKU · ไม่ใช่ร่างแล้วห้ามแก้สูตร';

-- 1 SKU มี BOM ที่ active ได้แค่ 1 ใบ
create unique index boms_one_active_per_sku_idx on public.boms (sku_id) where status = 'active';

create table public.bom_items (
  id uuid primary key default gen_random_uuid(),
  bom_id uuid not null references public.boms (id),
  material_id uuid not null references public.materials (id),
  -- วิธีคิดปริมาณ:
  --   per_batch           quantity = ใช้ต่อ 1 Batch (หน่วย stock_unit ของสาร) เช่น 25 kg
  --   per_packaging_level quantity = ใช้ต่อ 1 หน่วยของชั้นบรรจุ packaging_level เช่น ซองฟอยล์ 1 ใบ ต่อชั้น 1 (ซอง)
  usage_basis text not null check (usage_basis in ('per_batch', 'per_packaging_level')),
  packaging_level smallint check (packaging_level between 1 and 3),
  quantity numeric(14, 6) not null check (quantity > 0),
  sort_order smallint not null default 100,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  check (
    (usage_basis = 'per_batch' and packaging_level is null)
    or (usage_basis = 'per_packaging_level' and packaging_level is not null)
  )
);
comment on table public.bom_items is 'รายการใน BOM (Code + ปริมาณ) — ทุกตำแหน่งเห็น · % สูตรอยู่ตารางลับแยก';

create index bom_items_bom_id_idx on public.bom_items (bom_id);
create index bom_items_material_id_idx on public.bom_items (material_id);

-- % ในสูตร (ลับ) — 1 แถวต่อ 1 รายการ BOM
-- ตัวอย่าง: Batch 30 kg ใช้สาร 25 kg → 83.3333%
create table public.bom_item_formula_percentages (
  id uuid primary key default gen_random_uuid(),
  bom_item_id uuid not null unique references public.bom_items (id),
  percentage numeric(9, 6) not null check (percentage > 0 and percentage <= 100),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.bom_item_formula_percentages is '% สูตร — ลับ Blueprint 11.2 (เห็นเฉพาะผู้บริหาร R&D)';

-- ---------------------------------------------------------------------
-- กันแก้สูตรที่ไม่ใช่ร่าง
-- ---------------------------------------------------------------------
-- หัว BOM: ถ้าไม่ใช่ร่างแล้ว แก้ได้แค่สถานะ (active → archived) และหมายเหตุ
create function public.protect_non_draft_bom()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.status <> 'draft' and (
    new.sku_id is distinct from old.sku_id
    or new.version is distinct from old.version
    or new.batch_size is distinct from old.batch_size
    or new.batch_unit is distinct from old.batch_unit
    or new.output_base_units_per_batch is distinct from old.output_base_units_per_batch
  ) then
    raise exception 'BOM เวอร์ชัน % ไม่ใช่ร่างแล้ว แก้สูตรไม่ได้ ให้สร้างเวอร์ชันใหม่', old.version
      using errcode = 'check_violation';
  end if;
  -- ถอยสถานะกลับไม่ได้: archived → อื่น ห้าม, active → draft ห้าม
  if (old.status = 'archived' and new.status <> 'archived')
     or (old.status = 'active' and new.status = 'draft') then
    raise exception 'เปลี่ยนสถานะ BOM จาก % เป็น % ไม่ได้', old.status, new.status
      using errcode = 'check_violation';
  end if;
  if new.status = 'active' and old.status = 'draft' then
    new.activated_at := now();
    new.activated_by := auth.uid();
  end if;
  return new;
end;
$$;

create trigger boms_protect_non_draft
  before update on public.boms
  for each row execute function public.protect_non_draft_bom();

-- รายการ BOM และ % สูตร: เพิ่ม/แก้/ลบ ได้เฉพาะเมื่อ BOM ยังเป็นร่าง
create function public.require_draft_bom_for_item()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_bom_id uuid;
  target_status text;
begin
  if tg_table_name = 'bom_items' then
    target_bom_id := coalesce(new.bom_id, old.bom_id);
  else
    select item.bom_id into target_bom_id
    from public.bom_items as item
    where item.id = coalesce(new.bom_item_id, old.bom_item_id);
  end if;

  select bom.status into target_status from public.boms as bom where bom.id = target_bom_id;
  if target_status is distinct from 'draft' then
    raise exception 'BOM นี้ไม่ใช่ร่างแล้ว แก้รายการในสูตรไม่ได้ ให้สร้างเวอร์ชันใหม่'
      using errcode = 'check_violation';
  end if;
  -- ย้ายรายการไป BOM อื่นไม่ได้ (if ซ้อนกัน เพราะตาราง % สูตรไม่มีคอลัมน์ bom_id)
  if tg_op = 'UPDATE' and tg_table_name = 'bom_items' then
    if new.bom_id is distinct from old.bom_id then
      raise exception 'ย้ายรายการไป BOM อื่นไม่ได้' using errcode = 'check_violation';
    end if;
  end if;
  return coalesce(new, old);
end;
$$;

create trigger bom_items_require_draft
  before insert or update or delete on public.bom_items
  for each row execute function public.require_draft_bom_for_item();

create trigger bom_item_formula_percentages_require_draft
  before insert or update or delete on public.bom_item_formula_percentages
  for each row execute function public.require_draft_bom_for_item();

-- ---------------------------------------------------------------------
-- จำนวนหน่วยเล็กสุดใน 1 หน่วยของชั้นบรรจุ (ตรงกับ baseUnitsPerLevel ใน src/shared/utils/packaging-units.js)
-- ตัวอย่าง: ซอง 1 · กล่อง 30 · ลัง 30 → ชั้น 3 = 900
-- คืน null ถ้าตั้งชั้นไม่ครบ/ไม่ต่อเนื่อง (ต้นทุนจะขึ้นว่า "ไม่ครบ" แทนการเดา)
-- ---------------------------------------------------------------------
create function public.sku_base_units_per_level(target_sku_id uuid, target_level smallint)
returns numeric
language plpgsql
stable
set search_path = ''
as $$
declare
  result numeric := 1;
  expected_level smallint := 1;
  packaging_level record;
begin
  for packaging_level in
    select level, units_per_level_below
    from public.sku_packaging_levels
    where sku_id = target_sku_id and level <= target_level
    order by level
  loop
    if packaging_level.level <> expected_level then
      return null;
    end if;
    result := result * packaging_level.units_per_level_below;
    expected_level := expected_level + 1;
  end loop;
  if expected_level - 1 <> target_level then
    return null;
  end if;
  return result;
end;
$$;

-- ---------------------------------------------------------------------
-- เปิดใช้ BOM เวอร์ชันใหม่: เก็บเวอร์ชันเดิมของ SKU เดียวกัน (archived) แล้วเปิดใบนี้ ในคำสั่งเดียว
-- ใช้สิทธิ์ของผู้เรียก (security invoker) → RLS ตัดสินว่าใครทำได้ (ผู้บริหาร/R&D)
-- ---------------------------------------------------------------------
create function public.activate_bom(target_bom_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  target_sku_id uuid;
  item_count integer;
begin
  select bom.sku_id into target_sku_id
  from public.boms as bom
  where bom.id = target_bom_id and bom.status = 'draft'
  for update;
  if target_sku_id is null then
    raise exception 'ไม่พบ BOM ร่างที่จะเปิดใช้ หรือไม่มีสิทธิ์' using errcode = 'no_data_found';
  end if;

  select count(*) into item_count from public.bom_items where bom_id = target_bom_id;
  if item_count = 0 then
    raise exception 'BOM ยังไม่มีรายการ เปิดใช้ไม่ได้' using errcode = 'check_violation';
  end if;

  update public.boms set status = 'archived'
  where sku_id = target_sku_id and status = 'active';

  update public.boms set status = 'active' where id = target_bom_id;
end;
$$;

-- ---------------------------------------------------------------------
-- trigger ผู้ทำ+เวลา และ audit_log · เปิด RLS ทันที
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array['boms', 'bom_items', 'bom_item_formula_percentages'] loop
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

-- #####################################################################
-- ส่วนที่ 4/4: 202611110930_formula_secrecy_rls.sql
-- #####################################################################

-- =====================================================================
-- Migration 4/4: RLS (สิทธิ์ตามตำแหน่ง) + ความลับสูตร Blueprint 11.2 + views ที่หน้าเว็บใช้
-- ทำอะไร:
--   1) policy ของทุกตารางข้อมูลหลักและ BOM (ใครอ่าน / ใครเพิ่ม / ใครแก้)
--   2) views สำหรับหน้าเว็บ: v_materials, v_bom_items, v_material_latest_prices,
--      v_bom_costs, v_bom_cost_by_category, v_bom_gross_profit
--   3) ฟังก์ชัน create_material (เพิ่มสาร + ชื่อจริง ในคำสั่งเดียว)
--
-- ความลับสูตร (Blueprint 11.2) บังคับที่ฐานข้อมูล:
-- | ตำแหน่ง              | ชื่อสารจริง | Code | สูตร % | ต้นทุน/ราคาซื้อ* | ราคาขาย/การเงิน |
-- | ผู้บริหาร            |     ✓      |  ✓   |   ✓    |       ✓         |       ✓        |
-- | R&D                 |     ✓      |  ✓   |   ✓    |       ✓         |       ✗        |
-- | จัดซื้อ               |     ✓      |  ✓   |   ✗    |       ✓         |       ✗        |
-- | คลัง / QC / ผจก.โรงงาน* |  ✓      |  ✓   |   ✗    |       ✗         |       ✗        |
-- | วางแผน               |     ✗      |  ✓   |   ✗    |       ✗         |       ✗        |
-- | ผลิต / แพ็ค / ผู้ช่วย |     ✗      |  ✓   |   ✗    |       ✗         |       ✗        |
-- * ไม่อยู่ในตาราง 11.2 → เจ้าของโปรเจกต์ยืนยันแล้ว 2569-11-24 (ดู docs/DECISIONS.md)
-- หมายเหตุ: ใบชั่ง/ใบเบิกแสดงปริมาณต่อ Batch ให้ทุกตำแหน่ง แม้คำนวณย้อนเป็น % ได้ — ยอมรับตาม 11.2 (ยืนยัน 2569-11-24)
--
-- วิธีบังคับ: ข้อมูลลับอยู่คนละตาราง (material_secrets, bom_item_formula_percentages, material_prices ...)
--   ตำแหน่งที่ไม่มีสิทธิ์ query แล้ว "ไม่ได้แถวกลับมาเลย" · views ใช้ security_invoker
--   จึงเคารพ RLS ของผู้เรียก → คอลัมน์ลับใน view กลายเป็น null
-- กติกาทั่วไป: ไม่มี policy ลบ (delete) ยกเว้นรายการใน BOM ร่าง · ผู้ไม่ได้ login (anon) ไม่มีสิทธิ์ใดเลย
-- Rollback: supabase/rollbacks/202611110930_formula_secrecy_rls.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) Policies
-- ตัวช่วย: สร้าง policy select / insert / update ให้ตารางทีเดียว
--   reader_condition  = ใครอ่านได้ · writer_positions = ตำแหน่งที่เพิ่ม/แก้ได้ (null = ไม่มีใครแก้ผ่านแอป)
-- ---------------------------------------------------------------------
create function pg_temp.create_standard_policies(
  target_table text,
  reader_condition text,
  writer_positions text[],
  allow_update boolean default true
)
returns void
language plpgsql
as $$
declare
  writer_condition text;
begin
  execute format(
    'create policy %I on public.%I for select to authenticated using (%s)',
    target_table || '_select', target_table, reader_condition);

  if writer_positions is null then
    return;
  end if;
  writer_condition := format('public.has_position(variadic %L::text[])', writer_positions);

  execute format(
    'create policy %I on public.%I for insert to authenticated with check (%s)',
    target_table || '_insert', target_table, writer_condition);
  if allow_update then
    execute format(
      'create policy %I on public.%I for update to authenticated using (%s) with check (%s)',
      target_table || '_update', target_table, writer_condition, writer_condition);
  end if;
end;
$$;

-- ---- ข้อมูลที่ไม่ลับ: พนักงานที่ใช้งานได้ทุกตำแหน่งอ่านได้ ----
select pg_temp.create_standard_policies('material_categories', 'public.is_active_staff()',
  array['executive']);
-- สาร (Code, ประเภท, หน่วย): ทุกตำแหน่งเห็น · เพิ่ม/แก้: ผู้บริหาร R&D จัดซื้อ
select pg_temp.create_standard_policies('materials', 'public.is_active_staff()',
  array['executive', 'rd', 'purchasing']);
select pg_temp.create_standard_policies('customers', 'public.is_active_staff()',
  array['executive', 'planner']);
select pg_temp.create_standard_policies('skus', 'public.is_active_staff()',
  array['executive', 'planner']);
select pg_temp.create_standard_policies('sku_packaging_levels', 'public.is_active_staff()',
  array['executive', 'planner']);
select pg_temp.create_standard_policies('production_rooms', 'public.is_active_staff()',
  array['executive', 'factory_manager', 'planner']);
select pg_temp.create_standard_policies('storage_locations', 'public.is_active_staff()',
  array['executive', 'factory_manager', 'warehouse']);
-- BOM หัว + รายการ (Code + ปริมาณ): ทุกตำแหน่งเห็น เพราะใช้ทำใบชั่ง/ใบเบิก/แผนจอง · แก้: ผู้บริหาร R&D
select pg_temp.create_standard_policies('boms', 'public.is_active_staff()',
  array['executive', 'rd']);
select pg_temp.create_standard_policies('bom_items', 'public.is_active_staff()',
  array['executive', 'rd']);

-- Supplier: ฝ่ายที่ทำงานกับของเข้า (ผลิต/แพ็ค/ผู้ช่วยไม่ต้องใช้ — ชื่อ Supplier บางรายบอกใบ้ชนิดสารได้)
select pg_temp.create_standard_policies('suppliers',
  'public.has_position(''executive'', ''rd'', ''purchasing'', ''warehouse'', ''qc'', ''planner'', ''factory_manager'')',
  array['executive', 'purchasing']);

-- ---- ลับระดับ "ชื่อสารจริง" (11.2) ----
select pg_temp.create_standard_policies('material_secrets', 'public.can_see_material_names()',
  array['executive', 'rd', 'purchasing']);
select pg_temp.create_standard_policies('material_groups', 'public.can_see_material_names()',
  array['executive', 'rd', 'purchasing']);
select pg_temp.create_standard_policies('material_suppliers', 'public.can_see_material_names()',
  array['executive', 'purchasing']);

-- ---- ลับระดับ "สูตร %" (11.2) ----
select pg_temp.create_standard_policies('bom_item_formula_percentages',
  'public.can_see_formula_percentages()', array['executive', 'rd']);

-- ---- ลับระดับ "ต้นทุน" — ราคาเป็นประวัติ เพิ่มได้อย่างเดียว ไม่มีแก้ทับ ----
select pg_temp.create_standard_policies('material_prices', 'public.can_see_costs()',
  array['executive', 'purchasing'], allow_update => false);

-- ---- ลับระดับ "ราคาขาย/การเงิน" เฉพาะผู้บริหาร ----
select pg_temp.create_standard_policies('sku_prices', 'public.can_see_sales_and_finance()',
  array['executive'], allow_update => false);
select pg_temp.create_standard_policies('customer_finance_terms', 'public.can_see_sales_and_finance()',
  array['executive']);

-- ลบรายการได้เฉพาะใน BOM ร่าง (trigger require_draft_bom_for_item ตรวจสถานะร่างอีกชั้น)
create policy bom_items_delete on public.bom_items
  for delete to authenticated using (public.has_position('executive', 'rd'));
create policy bom_item_formula_percentages_delete on public.bom_item_formula_percentages
  for delete to authenticated using (public.has_position('executive', 'rd'));

-- ---------------------------------------------------------------------
-- 2) Views สำหรับหน้าเว็บ (security_invoker = เคารพ RLS ของผู้ที่เรียก)
-- ---------------------------------------------------------------------

-- รายการสาร: ทุกตำแหน่งได้ Code · material_name / กลุ่ม เป็น null สำหรับตำแหน่งที่ไม่มีสิทธิ์
create view public.v_materials
with (security_invoker = true)
as
select
  material.id,
  material.code,
  material.category_code,
  category.name_th as category_name,
  material.stock_unit,
  material.material_group_id,
  material_group.name as material_group_name,
  secret.name as material_name,
  secret.notes as secret_notes,
  material.is_active,
  material.created_at,
  material.created_by,
  material.updated_at,
  material.updated_by
from public.materials as material
join public.material_categories as category on category.code = material.category_code
left join public.material_groups as material_group on material_group.id = material.material_group_id
left join public.material_secrets as secret on secret.material_id = material.id;
comment on view public.v_materials is 'สาร + ชื่อจริง (null ถ้าไม่มีสิทธิ์ตาม 11.2)';

-- รายการใน BOM: Code + ปริมาณ ทุกตำแหน่ง · ชื่อสาร/% สูตร null ถ้าไม่มีสิทธิ์
create view public.v_bom_items
with (security_invoker = true)
as
select
  item.id,
  item.bom_id,
  item.material_id,
  material.code as material_code,
  material.category_code,
  material.stock_unit,
  secret.name as material_name,
  item.usage_basis,
  item.packaging_level,
  item.quantity,
  formula.percentage as formula_percentage,
  item.sort_order,
  item.notes,
  item.created_at,
  item.created_by,
  item.updated_at,
  item.updated_by
from public.bom_items as item
join public.materials as material on material.id = item.material_id
left join public.material_secrets as secret on secret.material_id = item.material_id
left join public.bom_item_formula_percentages as formula on formula.bom_item_id = item.id;
comment on view public.v_bom_items is 'รายการ BOM — ชื่อสารและ % สูตรเป็น null ถ้าไม่มีสิทธิ์ตาม 11.2';

-- ราคาล่าสุดต่อสารต่อประเภทราคา (วันที่มีผลล่าสุด ถ้าวันเดียวกันใช้แถวที่บันทึกทีหลัง)
-- ราคาที่วันที่มีผลยังไม่ถึงจะยังไม่ถูกใช้
create view public.v_material_latest_prices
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
comment on view public.v_material_latest_prices is 'ราคาล่าสุด (standard / last_purchase) ต่อสาร — เฉพาะผู้เห็นต้นทุน';

-- ต้นทุนต่อรายการ BOM (ใช้ภายใน view ด้านล่าง)
-- ปริมาณต่อ Batch: per_batch = quantity
--                 per_packaging_level = quantity × (ซองต่อ Batch ÷ ซองต่อหน่วยของชั้นนั้น)
-- ตัวอย่าง: กล่อง 1 ใบ/กล่อง · Batch 9,000 ซอง · กล่อง = 30 ซอง → 300 ใบ
create view public.v_bom_item_costs
with (security_invoker = true)
as
select
  item.id as bom_item_id,
  item.bom_id,
  item.material_id,
  material.category_code,
  case
    when item.usage_basis = 'per_batch' then item.quantity
    else item.quantity * bom.output_base_units_per_batch
      / nullif(public.sku_base_units_per_level(bom.sku_id, item.packaging_level), 0)
  end as quantity_per_batch,
  standard_price.unit_price as standard_unit_price,
  last_purchase_price.unit_price as last_purchase_unit_price
from public.bom_items as item
join public.boms as bom on bom.id = item.bom_id
join public.materials as material on material.id = item.material_id
left join public.v_material_latest_prices as standard_price
  on standard_price.material_id = item.material_id and standard_price.price_type = 'standard'
left join public.v_material_latest_prices as last_purchase_price
  on last_purchase_price.material_id = item.material_id
  and last_purchase_price.price_type = 'last_purchase'
where public.can_see_costs();

-- ต้นทุน BOM ต่อ Batch / ต่อหน่วยเล็กสุด (ซอง) / ต่อหน่วยชั้นบนสุด (ลัง) — 2 ฐานราคา
-- missing_* = จำนวนรายการที่ไม่มีราคา (ถ้า > 0 ต้นทุนยังไม่ครบ ห้ามใช้ตั้งราคา)
-- ตัวอย่าง (tests/db): 10,610 บาท/Batch · 9,000 ซอง → 1.1789 บาท/ซอง · 900 ซอง/ลัง → 1,061 บาท/ลัง
create view public.v_bom_costs
with (security_invoker = true)
as
with totals as (
  select
    bom.id as bom_id,
    bom.sku_id,
    bom.version,
    bom.status,
    bom.output_base_units_per_batch,
    count(cost.bom_item_id) as item_count,
    sum(cost.quantity_per_batch * cost.standard_unit_price) as standard_cost_per_batch,
    count(cost.bom_item_id) filter (
      where cost.standard_unit_price is null or cost.quantity_per_batch is null
    ) as missing_standard_price_count,
    sum(cost.quantity_per_batch * cost.last_purchase_unit_price) as last_purchase_cost_per_batch,
    count(cost.bom_item_id) filter (
      where cost.last_purchase_unit_price is null or cost.quantity_per_batch is null
    ) as missing_last_purchase_price_count,
    public.sku_base_units_per_level(
      bom.sku_id,
      (select max(level) from public.sku_packaging_levels where sku_id = bom.sku_id)
    ) as base_units_per_top_level
  from public.boms as bom
  left join public.v_bom_item_costs as cost on cost.bom_id = bom.id
  where public.can_see_costs()
  group by bom.id
)
select
  totals.*,
  standard_cost_per_batch / output_base_units_per_batch as standard_cost_per_base_unit,
  standard_cost_per_batch / output_base_units_per_batch * base_units_per_top_level
    as standard_cost_per_top_level_unit,
  last_purchase_cost_per_batch / output_base_units_per_batch as last_purchase_cost_per_base_unit,
  last_purchase_cost_per_batch / output_base_units_per_batch * base_units_per_top_level
    as last_purchase_cost_per_top_level_unit
from totals;
comment on view public.v_bom_costs is 'ต้นทุน BOM (ไม่รวมค่าแรง/โสหุ้ย) — เฉพาะผู้บริหาร R&D จัดซื้อ';

-- ต้นทุนแยกประเภท (วัตถุดิบ บรรจุภัณฑ์ กันชื้น ฉลาก อื่นๆ) ต่อ Batch
create view public.v_bom_cost_by_category
with (security_invoker = true)
as
select
  cost.bom_id,
  cost.category_code,
  sum(cost.quantity_per_batch * cost.standard_unit_price) as standard_cost_per_batch,
  sum(cost.quantity_per_batch * cost.last_purchase_unit_price) as last_purchase_cost_per_batch,
  count(*) as item_count
from public.v_bom_item_costs as cost
group by cost.bom_id, cost.category_code;
comment on view public.v_bom_cost_by_category is 'ต้นทุน BOM แยกประเภทรายการ';

-- กำไรขั้นต้นต่อหน่วยเล็กสุด (เฉพาะผู้บริหาร Blueprint 11.3)
-- ราคาขายต่อซอง = ราคาล่าสุด ÷ จำนวนซองในหน่วยที่ตั้งราคา
-- ตัวอย่าง: ขายลังละ 2,250 · 1 ลัง = 900 ซอง → 2.50 บาท/ซอง · ต้นทุน 1.1789 → กำไร 1.3211 (52.84%)
create view public.v_bom_gross_profit
with (security_invoker = true)
as
with latest_sku_price as (
  select distinct on (price.sku_id)
    price.sku_id,
    price.packaging_level,
    price.unit_price,
    price.effective_from
  from public.sku_prices as price
  where price.effective_from <= current_date
  order by price.sku_id, price.effective_from desc, price.created_at desc
),
priced as (
  select
    cost.bom_id,
    cost.sku_id,
    cost.version,
    cost.status,
    sku_price.unit_price / nullif(public.sku_base_units_per_level(cost.sku_id, sku_price.packaging_level), 0)
      as sale_price_per_base_unit,
    cost.standard_cost_per_base_unit,
    cost.missing_standard_price_count
  from public.v_bom_costs as cost
  join latest_sku_price as sku_price on sku_price.sku_id = cost.sku_id
  where public.can_see_sales_and_finance()
)
select
  priced.*,
  sale_price_per_base_unit - standard_cost_per_base_unit as gross_profit_per_base_unit,
  (sale_price_per_base_unit - standard_cost_per_base_unit)
    / nullif(sale_price_per_base_unit, 0) * 100 as gross_margin_percent
from priced;
comment on view public.v_bom_gross_profit is 'กำไรขั้นต้นต่อซองเทียบต้นทุนมาตรฐาน — เฉพาะผู้บริหาร';

-- สิทธิ์ใช้ views: login แล้วเท่านั้น (RLS ข้างในตัดสินว่าเห็นแถว/คอลัมน์ไหน)
revoke all on
  public.v_materials, public.v_bom_items, public.v_material_latest_prices, public.v_bom_item_costs,
  public.v_bom_costs, public.v_bom_cost_by_category, public.v_bom_gross_profit
from anon, public;
grant select on
  public.v_materials, public.v_bom_items, public.v_material_latest_prices, public.v_bom_item_costs,
  public.v_bom_costs, public.v_bom_cost_by_category, public.v_bom_gross_profit
to authenticated;

-- ---------------------------------------------------------------------
-- 3) เพิ่มสารใหม่พร้อมชื่อจริงในคำสั่งเดียว (ถ้าขั้นใดล้ม จะไม่มีอะไรถูกบันทึก)
-- ใช้สิทธิ์ผู้เรียก → RLS ตรวจว่าเป็นผู้บริหาร/R&D/จัดซื้อ · คืนแถวสารที่มี Code ใหม่ เช่น M-0001
-- เรียกจากเว็บ: supabase.rpc('create_material', { material_name, category, unit })
-- ---------------------------------------------------------------------
create function public.create_material(
  material_name text,
  category text,
  unit text,
  group_id uuid default null,
  secret_notes text default null
)
returns public.materials
language plpgsql
set search_path = ''
as $$
declare
  new_material public.materials;
begin
  if material_name is null or btrim(material_name) = '' then
    raise exception 'กรุณาใส่ชื่อสาร' using errcode = 'check_violation';
  end if;

  -- ไม่ส่ง code: trigger assign_material_code ออกเลขให้
  insert into public.materials (category_code, stock_unit, material_group_id)
  values (category, unit, group_id)
  returning * into new_material;

  insert into public.material_secrets (material_id, name, notes)
  values (new_material.id, btrim(material_name), secret_notes);

  return new_material;
end;
$$;

revoke all on function public.create_material(text, text, text, uuid, text) from anon, public;
grant execute on function public.create_material(text, text, text, uuid, text) to authenticated;
revoke all on function public.activate_bom(uuid) from anon, public;
grant execute on function public.activate_bom(uuid) to authenticated;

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
  ('202611110900', 'users_and_positions'),
  ('202611110910', 'master_data'),
  ('202611110920', 'bom_and_costs'),
  ('202611110930', 'formula_secrecy_rls')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202611110900', '202611110910', '202611110920', '202611110930')) <> 4 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
