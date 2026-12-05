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
