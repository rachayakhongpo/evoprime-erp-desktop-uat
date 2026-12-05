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
