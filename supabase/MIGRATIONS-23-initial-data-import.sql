-- =====================================================================
-- MIGRATIONS-23 — ชุดที่ 23: นำเข้าข้อมูลตั้งต้นจาก Excel (สาร · Supplier · ลูกค้า · SKU · BOM · ห้อง · ยอดยกมา)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ผู้บริหาร: ตั้งค่า → นำเข้าข้อมูลตั้งต้น (Excel) → ดาวน์โหลดแม่แบบ → กรอก → อัปโหลด → ตรวจ → นำเข้า
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612171000_initial_data_import.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000')) <> 35 then
    raise exception 'ต้องรัน MIGRATIONS-22-drive-monthly-archive.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612171000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612171000_initial_data_import.sql
-- #####################################################################

-- =====================================================================
-- Migration 36 (ชุด 23): นำเข้าข้อมูลตั้งต้นจาก Excel — แม่แบบ v2 (docs/import/ERP2-import-template-v2.xlsx · กติกา docs/import/README.md)
-- ทำอะไร:
--   import_initial_data(payload, dry_run, file_name, device, source_file_path) — ผู้บริหารเท่านั้น
--     ลำดับบังคับ (README): ห้อง (ผลิต + คลัง) → วัตถุดิบ → Supplier → ลูกค้า → SKU → BOM → ยอดสต็อกยกมา → FG ยกมา
--       (Supplier หลักของวัตถุดิบผูกหลังชีต Supplier · ชีตที่ว่างข้ามได้ · ผู้ใช้งาน = หน้าเว็บส่งอีเมลเชิญทีละคน)
--     ทั้งไฟล์ในธุรกรรมเดียว · แต่ละแถวมี savepoint → บอก "ชีต แถว N: สาเหตุ" แล้วตรวจแถวถัดไป
--     dry_run (ตรวจ) หรือมีแถวผิดแม้ 1 แถว → ถอยทั้งหมด · ผ่านหมด + นำเข้าจริง → บันทึก + เก็บไฟล์ต้นฉบับ (Storage initial-imports/restricted)
--   นำเข้าซ้ำไม่สร้างซ้ำ: ห้อง = รหัส · วัตถุดิบ/Supplier/ลูกค้า = ชื่อ · SKU = รหัส SKU
--     BOM = ต่อ SKU ที่ใช้สูตรนั้น (มีร่าง = แทนที่ · เหมือนเวอร์ชันล่าสุด = ข้าม · ต่าง = ร่างเวอร์ชันใหม่ — R&D กดเปิดใช้เอง)
--     ยอดยกมา/FG ยกมา = คีย์ของแถว (นำเข้าแล้ว = ข้าม) · ช่องว่าง = คงค่าเดิม
--   ยอดสต็อกยกมา → ใบรับเข้าไม่มี PO "ยกยอดตั้งต้น" (from_initial_import) → Lot ใหม่เข้ากักกัน QC (movement เหตุผล "ยกยอดตั้งต้น")
--     → **ผู้บริหารอนุมัติ** (decide_non_po_receipt) → QC ตรวจปล่อย ตามเดิม
--   FG ยกมา → Lot FG ใหม่ในคลัง FG สถานะตามคอลัมน์: พร้อมส่ง = ปล่อยแล้ว · รอ QC = กักไว้ให้ QC ตรวจ
--   ช่อง FlowAccount: ชื่อจดทะเบียน (legal_name — ใช้ในไฟล์ผู้ติดต่อ FlowAccount) เลขภาษี ประเภทกิจการ สาขา ที่อยู่ใบกำกับ ไปรษณีย์
-- ถอยกลับ: supabase/rollbacks/202612171000_initial_data_import.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- คอลัมน์ใหม่ตามแม่แบบ v2 (ไม่บังคับ — ข้อมูลเดิมไม่กระทบ)
-- ---------------------------------------------------------------------
alter table public.materials add column internal_code text;
alter table public.materials add column shelf_life_months integer check (shelf_life_months is null or shelf_life_months > 0);
alter table public.materials add column storage_hint text;
alter table public.materials add column unit_label text;
comment on column public.materials.internal_code is 'Code ภายในเดิม (หมายเหตุ — Code จริงคือ M-xxxx ที่ระบบออก)';
comment on column public.materials.unit_label is 'ชื่อหน่วยนับเดิม เช่น ซอง ม้วน แผ่น (stock_unit = pcs)';
alter table public.suppliers add column legal_name text;
alter table public.suppliers add column lead_time_days integer check (lead_time_days is null or lead_time_days >= 0);
alter table public.customers add column legal_name text;
comment on column public.suppliers.legal_name is 'ชื่อจดทะเบียนตามใบกำกับ (ว่าง = ใช้ชื่อ) — ใช้ในไฟล์ผู้ติดต่อ FlowAccount';
comment on column public.customers.legal_name is 'ชื่อจดทะเบียนตามใบกำกับ (ว่าง = ใช้ชื่อ) — ใช้ในไฟล์ผู้ติดต่อ FlowAccount';
alter table public.skus add column bom_recipe_name text;
comment on column public.skus.bom_recipe_name is 'ชื่อสูตร BOM ตามไฟล์ข้อมูลตั้งต้น (ใช้จับคู่ชีต "สูตร BOM")';
alter table public.non_po_receipts add column from_initial_import boolean not null default false;
comment on column public.non_po_receipts.from_initial_import is 'ยอดยกมาจากไฟล์ตั้งต้น — ผู้บริหารเท่านั้นอนุมัติ';

-- ---------------------------------------------------------------------
-- ประวัติการนำเข้า + กันยอดยกมาซ้ำ
-- ---------------------------------------------------------------------
create table public.initial_data_imports (
  id uuid primary key default gen_random_uuid(),
  file_name text,
  source_file_path text,                            -- ไฟล์ต้นฉบับใน Storage bucket initial-imports (restricted/…)
  summary jsonb not null default '{}'::jsonb,       -- {"materials": {"create": 10, "update": 2}, ...}
  non_po_receipt_id uuid references public.non_po_receipts (id),
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.initial_data_imports is 'ประวัติการนำเข้าข้อมูลตั้งต้นจาก Excel (ผู้บริหาร)';

-- 1 แถวยกมาในไฟล์ = 1 คีย์ · ตัวอย่าง: 'M-0001|SI-24117-B|2027-08-30|548.5' · 'FG|VAN10|B-2611-01|2026-11-20|27000'
create table public.initial_stock_import_keys (
  import_key text primary key,
  lot_id uuid not null references public.lots (id),
  import_id uuid references public.initial_data_imports (id),
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.initial_stock_import_keys is 'ยอดยกมา/FG ยกมาที่นำเข้าแล้ว (กันนำเข้าซ้ำ)';

do $$
declare
  table_name text;
begin
  foreach table_name in array array['initial_data_imports', 'initial_stock_import_keys'] loop
    execute format('create trigger %I before insert or update on public.%I for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
    execute format('revoke insert, update, delete on public.%I from authenticated', table_name);
  end loop;
end;
$$;
create policy initial_data_imports_select on public.initial_data_imports
  for select to authenticated using (public.has_position('executive'));
create policy initial_stock_import_keys_select on public.initial_stock_import_keys
  for select to authenticated using (public.has_position('executive'));

-- ไฟล์ต้นฉบับ: bucket แยก ผู้บริหารเท่านั้น (มีชื่อสารจริง ราคา % สูตร) · path restricted/<ปี-เดือน>/<ไฟล์>.xlsx
do $$
begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('initial-imports', 'initial-imports', false, 20971520,
            array['application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])
    on conflict (id) do nothing;
    execute $policy$
      create policy initial_imports_insert on storage.objects for insert to authenticated
      with check (bucket_id = 'initial-imports' and public.has_position('executive')
                  and (storage.foldername(name))[1] = 'restricted')
    $policy$;
    execute $policy$
      create policy initial_imports_select on storage.objects for select to authenticated
      using (bucket_id = 'initial-imports' and public.has_position('executive'))
    $policy$;
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- ตัวช่วยแปลงค่าในเซลล์ (ข้อความผิด = ข้อความไทยบอกช่อง)
-- ---------------------------------------------------------------------
create function public.import_text(row_data jsonb, key text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(btrim(row_data ->> key), '')
$$;

-- ตัวอย่าง: '1,250.50' → 1250.50 · 'abc' → error "ช่อง ปริมาณ ต้องเป็นตัวเลข (ได้ abc)"
create function public.import_number(row_data jsonb, key text, label text)
returns numeric
language plpgsql
immutable
set search_path = ''
as $$
declare
  raw text := replace(public.import_text(row_data, key), ',', '');
begin
  if raw is null then
    return null;
  end if;
  if raw !~ '^-?[0-9]+(\.[0-9]+)?$' then
    raise exception 'ช่อง "%" ต้องเป็นตัวเลข (ได้ %)', label, raw using errcode = 'check_violation';
  end if;
  return raw::numeric;
end;
$$;

-- ตัวอย่าง: '2027-08-01' → date · '1/8/2027' → error (หน้าเว็บแปลงวันที่จาก Excel เป็น YYYY-MM-DD ให้แล้ว)
create function public.import_date(row_data jsonb, key text, label text)
returns date
language plpgsql
immutable
set search_path = ''
as $$
declare
  raw text := public.import_text(row_data, key);
begin
  if raw is null then
    return null;
  end if;
  if raw !~ '^\d{4}-\d{2}-\d{2}$' then
    raise exception 'ช่อง "%" ต้องเป็นวันที่ (ได้ %)', label, raw using errcode = 'check_violation';
  end if;
  return raw::date;
exception when datetime_field_overflow or invalid_datetime_format then
  raise exception 'ช่อง "%" วันที่ไม่ถูกต้อง (ได้ %)', label, raw using errcode = 'check_violation';
end;
$$;

-- ช่องบังคับ · ตัวอย่าง: ไม่กรอกชื่อ → "กรอกช่อง ชื่อ"
create function public.import_required(row_data jsonb, key text, label text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  value text := public.import_text(row_data, key);
begin
  if value is null then
    raise exception 'กรอกช่อง "%"', label using errcode = 'check_violation';
  end if;
  return value;
end;
$$;

-- ผลต่อแถว · ตัวอย่าง: {"sheet": "materials", "row": 5, "action": "create", "key": "M-0012"}
create function public.import_result(sheet text, row_data jsonb, action text, key text, message text default null)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'sheet', sheet, 'row', (row_data ->> '_row')::integer, 'action', action, 'key', key, 'message', message))
$$;

create function public.import_find_supplier(value text)
returns uuid
language sql
stable
set search_path = ''
as $$
  select id from public.suppliers
  where contact_code = upper(btrim(value)) or lower(btrim(name)) = lower(btrim(value))
  order by (contact_code = upper(btrim(value))) desc, created_at
  limit 1
$$;

create function public.import_find_customer(value text)
returns uuid
language sql
stable
set search_path = ''
as $$
  select id from public.customers
  where contact_code = upper(btrim(value)) or lower(btrim(name)) = lower(btrim(value))
  order by (contact_code = upper(btrim(value))) desc, created_at
  limit 1
$$;

create function public.import_find_material(value text)
returns uuid
language sql
stable
set search_path = ''
as $$
  select material.id
  from public.materials as material
  left join public.material_secrets as secret on secret.material_id = material.id
  where material.code = upper(btrim(value)) or lower(btrim(secret.name)) = lower(btrim(value))
  order by (material.code = upper(btrim(value))) desc, material.code
  limit 1
$$;


-- หน่วยนับในแม่แบบ → หน่วยสต็อก · ตัวอย่าง: 'L' → l · 'mL' → ml · 'ม้วน' → pcs (เก็บชื่อเดิมใน unit_label)
create function public.import_stock_unit(raw text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  value text := lower(btrim(coalesce(raw, '')));
begin
  if value = '' then
    return null;
  end if;
  return case
    when value in ('kg', 'กก.', 'กิโลกรัม') then 'kg'
    when value in ('g', 'กรัม') then 'g'
    when value in ('l', 'ลิตร') then 'l'
    when value in ('ml', 'มล.', 'มิลลิลิตร') then 'ml'
    when value in ('pcs', 'pc', 'ซอง', 'กล่อง', 'ลัง', 'ชิ้น', 'ม้วน', 'แผ่น', 'ใบ', 'ขวด', 'ถุง') then 'pcs'
    else 'invalid' end;
end;
$$;

-- ประเภทกิจการ · สาขา · ไปรษณีย์ · ใช่/ไม่ (ช่อง FlowAccount)
create function public.import_business_type(raw text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
begin
  return case btrim(coalesce(raw, ''))
    when '' then null
    when 'นิติบุคคล' then 'juristic' when 'juristic' then 'juristic'
    when 'บุคคลธรรมดา' then 'individual' when 'individual' then 'individual'
    else 'invalid' end;
end;
$$;

-- ตัวอย่าง: '0' (Excel ตัดเลข 0 ข้างหน้า) → '00000' · '1' → '00001' · 'สาขา 2' → error
create function public.import_branch_code(raw text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  value text := btrim(coalesce(raw, ''));
begin
  if value = '' then
    return null;
  end if;
  if value !~ '^[0-9]{1,5}$' then
    raise exception 'ช่อง "รหัสสาขา" ต้องเป็นตัวเลข 5 หลัก (สำนักงานใหญ่ = 00000)' using errcode = 'check_violation';
  end if;
  return lpad(value, 5, '0');
end;
$$;

-- ตรวจช่อง FlowAccount ร่วม (Supplier/ลูกค้า) → jsonb ค่าที่ใช้ได้
create function public.import_flowaccount_fields(row_data jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  tax_id text := regexp_replace(coalesce(public.import_text(row_data, 'tax_id'), ''), '[^0-9]', '', 'g');
  business_type text := public.import_business_type(public.import_text(row_data, 'business_type'));
  branch_code text := public.import_branch_code(public.import_text(row_data, 'branch_code'));
  postal_code text := lpad(coalesce(public.import_text(row_data, 'postal_code'), ''), 5, '0');
begin
  if tax_id <> '' and length(tax_id) <> 13 then
    raise exception 'ช่อง "เลขผู้เสียภาษี" ต้องมี 13 หลัก (ได้ % หลัก)', length(tax_id) using errcode = 'check_violation';
  end if;
  if business_type = 'invalid' then
    raise exception 'ช่อง "ประเภทกิจการ" ใส่ นิติบุคคล หรือ บุคคลธรรมดา' using errcode = 'check_violation';
  end if;
  if public.import_text(row_data, 'postal_code') is null then
    postal_code := null;
  elsif postal_code !~ '^[0-9]{5}$' then
    raise exception 'ช่อง "รหัสไปรษณีย์" ต้องเป็นตัวเลข 5 หลัก' using errcode = 'check_violation';
  end if;
  return jsonb_strip_nulls(jsonb_build_object(
    'legal_name', public.import_text(row_data, 'legal_name'),
    'tax_id', nullif(tax_id, ''),
    'business_type', business_type,
    'branch_code', branch_code,
    'branch_name', case when branch_code is null then null when branch_code = '00000' then 'สำนักงานใหญ่' else 'สาขา ' || branch_code end,
    'billing_address', public.import_text(row_data, 'billing_address'),
    'postal_code', postal_code));
end;
$$;

-- ---------------------------------------------------------------------
-- ชีต "ห้องผลิต": รหัสห้อง* ชื่อห้อง* ขนาด ▼ ใช้สำหรับ ▼ กำลังผลิตต่อวัน สถานะ ▼ (พร้อมใช้/ซ่อมบำรุง/ปิดใช้งาน) หมายเหตุ
-- ---------------------------------------------------------------------
create function public.import_rooms(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  room_code text;
  size_value text;
  status_value text;
  capacity numeric;
  note_text text;
  existing public.production_rooms;
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    room_code := null;
    existing := null;
    begin
      room_code := upper(public.import_required(row_data, 'code', 'รหัสห้อง'));
      size_value := case coalesce(public.import_text(row_data, 'room_size'), '')
        when 'ใหญ่' then 'large' when 'เล็ก' then 'small' when '' then null else 'invalid' end;
      if size_value = 'invalid' then
        raise exception 'ช่อง "ขนาด" เลือก ใหญ่ หรือ เล็ก' using errcode = 'check_violation';
      end if;
      status_value := coalesce(public.import_text(row_data, 'status'), 'พร้อมใช้');
      if status_value not in ('พร้อมใช้', 'ซ่อมบำรุง', 'ปิดใช้งาน') then
        raise exception 'ช่อง "สถานะ" เลือก พร้อมใช้ / ซ่อมบำรุง / ปิดใช้งาน' using errcode = 'check_violation';
      end if;
      capacity := public.import_number(row_data, 'daily_capacity', 'กำลังผลิตต่อวัน (Batch)');
      -- ใช้สำหรับ/กำลังผลิต/สถานะ เก็บในหมายเหตุ · ตัวอย่าง: "ใช้สำหรับ: ผสม · กำลังผลิต 2 Batch/วัน"
      note_text := nullif(concat_ws(' · ',
        'ใช้สำหรับ: ' || public.import_text(row_data, 'room_use'),
        'กำลังผลิต ' || trim_scale(capacity)::text || ' Batch/วัน',
        case when status_value = 'ซ่อมบำรุง' then 'ซ่อมบำรุง' end,
        public.import_text(row_data, 'notes')), '');
      select * into existing from public.production_rooms where upper(code) = room_code;
      if existing.id is null then
        if size_value is null then
          raise exception 'กรอกช่อง "ขนาด" (ใหญ่/เล็ก)' using errcode = 'check_violation';
        end if;
        insert into public.production_rooms (code, name, room_size, notes, is_active)
        values (room_code, public.import_required(row_data, 'name', 'ชื่อห้อง'), size_value, note_text,
                status_value = 'พร้อมใช้');
        results := results || public.import_result('rooms', row_data, 'create', room_code);
      else
        update public.production_rooms
        set name = coalesce(public.import_text(row_data, 'name'), name),
            room_size = coalesce(size_value, room_size),
            notes = coalesce(note_text, notes),
            is_active = status_value = 'พร้อมใช้'
        where id = existing.id;
        results := results || public.import_result('rooms', row_data, 'update', room_code);
      end if;
    exception when others then
      results := results || public.import_result('rooms', row_data, 'error', room_code, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ชีต "ห้องคลัง": รหัสห้อง* ชื่อห้อง* ชนิด* (คลังหลัก/กักกัน QC/WIP/คลัง FG/ของเสีย/รอแพ็ค) หมายเหตุ
--   ห้องที่มีอยู่: เปลี่ยนชนิดไม่ได้ (อาจมีของอยู่) — แก้ได้เฉพาะชื่อ/หมายเหตุ
-- ---------------------------------------------------------------------
create function public.import_warehouse_rooms(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  room_code text;
  type_value text;
  existing public.storage_locations;
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    room_code := null;
    existing := null;
    begin
      room_code := upper(public.import_required(row_data, 'code', 'รหัสห้อง'));
      type_value := case public.import_required(row_data, 'location_type', 'ชนิด')
        when 'คลังหลัก' then 'main' when 'กักกัน QC' then 'quarantine' when 'WIP' then 'wip'
        when 'คลัง FG' then 'fg' when 'ของเสีย' then 'scrap' when 'รอแพ็ค' then 'awaiting_packing'
        else 'invalid' end;
      if type_value = 'invalid' then
        raise exception 'ช่อง "ชนิด" ใส่ คลังหลัก / กักกัน QC / WIP / คลัง FG / ของเสีย / รอแพ็ค' using errcode = 'check_violation';
      end if;
      select * into existing from public.storage_locations where upper(code) = room_code;
      if existing.id is null then
        insert into public.storage_locations (code, name, location_type, notes)
        values (room_code, public.import_required(row_data, 'name', 'ชื่อห้อง'), type_value, public.import_text(row_data, 'notes'));
        results := results || public.import_result('warehouse_rooms', row_data, 'create', room_code);
      else
        if existing.location_type <> type_value then
          raise exception 'ห้อง % มีอยู่แล้วเป็นชนิดอื่น — เปลี่ยนชนิดห้องที่มีอยู่ไม่ได้', room_code using errcode = 'check_violation';
        end if;
        update public.storage_locations
        set name = coalesce(public.import_text(row_data, 'name'), name),
            notes = coalesce(public.import_text(row_data, 'notes'), notes),
            is_active = true
        where id = existing.id;
        results := results || public.import_result('warehouse_rooms', row_data, 'update', room_code);
      end if;
    exception when others then
      results := results || public.import_result('warehouse_rooms', row_data, 'error', room_code, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ชีต "วัตถุดิบและบรรจุภัณฑ์": ชื่อจริง* ประเภท ▼* หน่วยนับ ▼* กลุ่มสาร Supplier หลัก จุดสั่งซื้อ ต้นทุนมาตรฐาน
--   Code ภายใน อายุการเก็บ (เดือน) เก็บที่ หมายเหตุ · จับคู่ด้วยชื่อจริง · Code M-xxxx ระบบออก
--   Supplier หลัก ผูกทีหลัง (import_material_supplier_links) เพราะชีต Supplier มาหลังวัตถุดิบ
-- ---------------------------------------------------------------------
create function public.import_materials(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  material_name text;
  category_value text;
  unit_value text;
  unit_raw text;
  group_name text;
  group_ref uuid;
  reorder_value numeric;
  price_value numeric;
  shelf_value numeric;
  found public.materials;
  saved public.materials;
  latest_price numeric;
  row_action text;
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    material_name := null;
    found := null;
    latest_price := null;
    begin
      material_name := public.import_required(row_data, 'name', 'ชื่อสาร/บรรจุภัณฑ์');
      category_value := case coalesce(public.import_text(row_data, 'category'), '')
        when '' then null
        when 'วัตถุดิบ' then 'raw_material' when 'บรรจุภัณฑ์' then 'packaging' when 'กันชื้น' then 'desiccant'
        when 'ฉลาก/สติ๊กเกอร์' then 'label' when 'ฉลาก' then 'label' when 'อื่นๆ' then 'other' when 'อื่น ๆ' then 'other'
        else 'invalid' end;
      if category_value = 'invalid' then
        raise exception 'ช่อง "ประเภท" เลือก วัตถุดิบ / บรรจุภัณฑ์ / กันชื้น / ฉลาก/สติ๊กเกอร์ / อื่นๆ' using errcode = 'check_violation';
      end if;
      unit_raw := public.import_text(row_data, 'stock_unit');
      unit_value := public.import_stock_unit(unit_raw);
      if unit_value = 'invalid' then
        raise exception 'ช่อง "หน่วยนับ" เลือกจากรายการ (kg g L mL ซอง กล่อง ลัง ชิ้น ม้วน แผ่น) ได้ %', unit_raw using errcode = 'check_violation';
      end if;
      reorder_value := public.import_number(row_data, 'reorder_point', 'จุดสั่งซื้อ');
      price_value := public.import_number(row_data, 'standard_price', 'ต้นทุนมาตรฐาน');
      shelf_value := public.import_number(row_data, 'shelf_life_months', 'อายุการเก็บ (เดือน)');
      if coalesce(price_value, 0) < 0 or coalesce(reorder_value, 0) < 0 or coalesce(shelf_value, 1) <= 0 then
        raise exception 'ต้นทุน/จุดสั่งซื้อต้องไม่ติดลบ · อายุการเก็บต้องมากกว่า 0' using errcode = 'check_violation';
      end if;
      group_name := public.import_text(row_data, 'group');
      group_ref := null;
      if group_name is not null then
        select id into group_ref from public.material_groups where lower(name) = lower(group_name);
        if group_ref is null then
          insert into public.material_groups (name) values (group_name) returning id into group_ref;
        end if;
      end if;
      select material.* into found
      from public.materials as material
      join public.material_secrets as secret on secret.material_id = material.id
      where lower(btrim(secret.name)) = lower(material_name)
      order by material.code
      limit 1;

      if found.id is null then
        if category_value is null then
          raise exception 'กรอกช่อง "ประเภท"' using errcode = 'check_violation';
        end if;
        if unit_value is null then
          raise exception 'กรอกช่อง "หน่วยนับ"' using errcode = 'check_violation';
        end if;
        insert into public.materials (category_code, stock_unit, material_group_id, reorder_point,
                                      internal_code, shelf_life_months, storage_hint, unit_label)
        values (category_value, unit_value, group_ref, reorder_value, public.import_text(row_data, 'internal_code'),
                shelf_value::integer, public.import_text(row_data, 'storage_hint'),
                case when unit_value = 'pcs' then unit_raw end)
        returning * into saved;
        insert into public.material_secrets (material_id, name, notes)
        values (saved.id, material_name, public.import_text(row_data, 'notes'));
        row_action := 'create';
      else
        if unit_value is not null and unit_value <> found.stock_unit then
          raise exception 'หน่วยไม่ตรงกับที่มีอยู่ (% → %) — เปลี่ยนหน่วยของสารที่มีอยู่ไม่ได้', found.stock_unit, unit_raw
            using errcode = 'check_violation';
        end if;
        update public.materials
        set category_code = coalesce(category_value, category_code),
            material_group_id = coalesce(group_ref, material_group_id),
            reorder_point = coalesce(reorder_value, reorder_point),
            internal_code = coalesce(public.import_text(row_data, 'internal_code'), internal_code),
            shelf_life_months = coalesce(shelf_value::integer, shelf_life_months),
            storage_hint = coalesce(public.import_text(row_data, 'storage_hint'), storage_hint),
            unit_label = coalesce(case when unit_value = 'pcs' then unit_raw end, unit_label),
            is_active = true
        where id = found.id
        returning * into saved;
        update public.material_secrets set notes = coalesce(public.import_text(row_data, 'notes'), notes)
        where material_id = found.id;
        row_action := 'update';
      end if;
      -- ต้นทุนมาตรฐาน: เพิ่มเฉพาะเมื่อต่างจากล่าสุด (นำเข้าซ้ำไม่เพิ่มประวัติซ้ำ)
      if price_value is not null then
        select price.unit_price into latest_price from public.material_prices as price
        where price.material_id = saved.id and price.price_type = 'standard'
        order by price.effective_from desc, price.created_at desc limit 1;
        if latest_price is distinct from price_value then
          insert into public.material_prices (material_id, price_type, unit_price, notes)
          values (saved.id, 'standard', price_value, 'นำเข้าจาก Excel');
        end if;
      end if;
      results := results || public.import_result('materials', row_data, row_action, saved.code || ' ' || material_name);
    exception when others then
      results := results || public.import_result('materials', row_data, 'error', material_name, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- Supplier หลักของวัตถุดิบ (หลังชีต Supplier) · แถวผิดรายงานที่ชีตวัตถุดิบ
create function public.import_material_supplier_links(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  material_ref uuid;
  supplier_ref uuid;
  supplier_value text;
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    supplier_value := public.import_text(row_data, 'supplier');
    continue when supplier_value is null;
    begin
      select secret.material_id into material_ref from public.material_secrets as secret
      where lower(btrim(secret.name)) = lower(public.import_text(row_data, 'name')) limit 1;
      continue when material_ref is null;   -- แถวสารผิดอยู่แล้ว (รายงานไปแล้ว)
      supplier_ref := public.import_find_supplier(supplier_value);
      if supplier_ref is null then
        raise exception 'ไม่พบ Supplier หลัก "%" (ชื่อต้องตรงกับชีต Supplier)', supplier_value using errcode = 'check_violation';
      end if;
      if not exists (select 1 from public.material_suppliers as link
                     where link.material_id = material_ref and link.supplier_id = supplier_ref) then
        update public.material_suppliers set is_preferred = false where material_id = material_ref and is_preferred;
        insert into public.material_suppliers (material_id, supplier_id, is_preferred) values (material_ref, supplier_ref, true);
      end if;
    exception when others then
      results := results || public.import_result('materials', row_data, 'error', public.import_text(row_data, 'name'), sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ชีต "Supplier": ชื่อ* ผู้ติดต่อ เบอร์โทร อีเมล ที่อยู่ เงื่อนไขชำระ (วัน) เวลาส่งของปกติ (วัน) + ช่อง FlowAccount
--   ประเภท (Supplier วัตถุดิบ/ผู้รับเงินทั่วไป) หมายเหตุ · จับคู่ด้วยชื่อ · รหัส SP-xxxx ระบบออก
-- ---------------------------------------------------------------------
create function public.import_suppliers(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  party_name text;
  kind_value text;
  credit_value numeric;
  lead_days numeric;
  fields jsonb;
  found public.suppliers;
  saved public.suppliers;
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    party_name := null;
    found := null;
    begin
      party_name := public.import_required(row_data, 'name', 'ชื่อ Supplier');
      kind_value := case coalesce(public.import_text(row_data, 'supplier_kind'), '')
        when '' then null when 'Supplier วัตถุดิบ' then 'material' when 'ผู้รับเงินทั่วไป' then 'general_payee'
        else 'invalid' end;
      if kind_value = 'invalid' then
        raise exception 'ช่อง "ประเภท" ใส่ Supplier วัตถุดิบ หรือ ผู้รับเงินทั่วไป' using errcode = 'check_violation';
      end if;
      credit_value := public.import_number(row_data, 'payment_terms_days', 'เงื่อนไขชำระ (วัน)');
      lead_days := public.import_number(row_data, 'lead_time_days', 'เวลาส่งของปกติ (วัน)');
      if coalesce(credit_value, 0) < 0 or coalesce(lead_days, 0) < 0 then
        raise exception 'จำนวนวันต้องไม่ติดลบ' using errcode = 'check_violation';
      end if;
      fields := public.import_flowaccount_fields(row_data);
      select * into found from public.suppliers where lower(btrim(name)) = lower(party_name) order by created_at limit 1;
      if found.id is null then
        insert into public.suppliers (name, supplier_kind, contact_name, phone, email, address, payment_terms_days, lead_time_days,
                                      legal_name, tax_id, business_type, branch_code, branch_name, billing_address, postal_code, notes)
        values (party_name, coalesce(kind_value, 'material'), public.import_text(row_data, 'contact_name'),
                public.import_text(row_data, 'phone'), public.import_text(row_data, 'email'), public.import_text(row_data, 'address'),
                credit_value::integer, lead_days::integer, fields ->> 'legal_name', fields ->> 'tax_id',
                coalesce(fields ->> 'business_type', 'juristic'), coalesce(fields ->> 'branch_code', '00000'),
                coalesce(fields ->> 'branch_name', 'สำนักงานใหญ่'),
                coalesce(fields ->> 'billing_address', public.import_text(row_data, 'address')), fields ->> 'postal_code',
                public.import_text(row_data, 'notes'))
        returning * into saved;
        results := results || public.import_result('suppliers', row_data, 'create', saved.contact_code || ' ' || party_name);
      else
        update public.suppliers
        set supplier_kind = coalesce(kind_value, supplier_kind),
            contact_name = coalesce(public.import_text(row_data, 'contact_name'), suppliers.contact_name),
            phone = coalesce(public.import_text(row_data, 'phone'), phone),
            email = coalesce(public.import_text(row_data, 'email'), email),
            address = coalesce(public.import_text(row_data, 'address'), address),
            payment_terms_days = coalesce(credit_value::integer, payment_terms_days),
            lead_time_days = coalesce(lead_days::integer, lead_time_days),
            legal_name = coalesce(fields ->> 'legal_name', legal_name),
            tax_id = coalesce(fields ->> 'tax_id', tax_id),
            business_type = coalesce(fields ->> 'business_type', business_type),
            branch_code = coalesce(fields ->> 'branch_code', branch_code),
            branch_name = coalesce(fields ->> 'branch_name', branch_name),
            billing_address = coalesce(fields ->> 'billing_address', billing_address, public.import_text(row_data, 'address')),
            postal_code = coalesce(fields ->> 'postal_code', postal_code),
            notes = coalesce(public.import_text(row_data, 'notes'), notes),
            is_active = true
        where id = found.id
        returning * into saved;
        results := results || public.import_result('suppliers', row_data, 'update', saved.contact_code || ' ' || party_name);
      end if;
    exception when others then
      results := results || public.import_result('suppliers', row_data, 'error', party_name, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ชีต "ลูกค้า": ชื่อลูกค้า/แบรนด์* ผู้ติดต่อ เบอร์โทร อีเมล ที่อยู่ส่งสินค้า เครดิตมาตรฐาน (วัน) มัดจำมาตรฐาน (%)
--   + ช่อง FlowAccount · เป็น Supplier ด้วย (ใช่ = จับคู่กับ Supplier ชื่อเดียวกัน — ไม่มี = สร้างให้ → FlowAccount 1 ราย)
-- ---------------------------------------------------------------------
create function public.import_customers(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  party_name text;
  credit_value numeric;
  deposit_value numeric;
  fields jsonb;
  is_supplier_value text;
  found public.customers;
  saved public.customers;
  supplier_ref uuid;
  row_action text;
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    party_name := null;
    found := null;
    begin
      party_name := public.import_required(row_data, 'name', 'ชื่อลูกค้า/แบรนด์');
      credit_value := public.import_number(row_data, 'credit_days', 'เครดิตมาตรฐาน (วัน)');
      deposit_value := public.import_number(row_data, 'deposit_percent', 'มัดจำมาตรฐาน (%)');
      if coalesce(credit_value, 0) < 0 or coalesce(deposit_value, 0) not between 0 and 100 then
        raise exception 'เครดิตต้องไม่ติดลบ · มัดจำ 0-100%%' using errcode = 'check_violation';
      end if;
      is_supplier_value := coalesce(public.import_text(row_data, 'is_supplier'), 'ไม่');
      if is_supplier_value not in ('ใช่', 'ไม่') then
        raise exception 'ช่อง "เป็น Supplier ด้วย" ใส่ ใช่ หรือ ไม่' using errcode = 'check_violation';
      end if;
      fields := public.import_flowaccount_fields(row_data);
      select * into found from public.customers where lower(btrim(name)) = lower(party_name) order by created_at limit 1;
      if found.id is null then
        insert into public.customers (name, contact_name, phone, email, address, legal_name, tax_id, business_type,
                                      branch_code, branch_name, billing_address, postal_code, notes)
        values (party_name, public.import_text(row_data, 'contact_name'), public.import_text(row_data, 'phone'),
                public.import_text(row_data, 'email'), public.import_text(row_data, 'address'),
                fields ->> 'legal_name', fields ->> 'tax_id', coalesce(fields ->> 'business_type', 'juristic'),
                coalesce(fields ->> 'branch_code', '00000'), coalesce(fields ->> 'branch_name', 'สำนักงานใหญ่'),
                coalesce(fields ->> 'billing_address', public.import_text(row_data, 'address')), fields ->> 'postal_code',
                public.import_text(row_data, 'notes'))
        returning * into saved;
        row_action := 'create';
      else
        update public.customers
        set contact_name = coalesce(public.import_text(row_data, 'contact_name'), customers.contact_name),
            phone = coalesce(public.import_text(row_data, 'phone'), phone),
            email = coalesce(public.import_text(row_data, 'email'), email),
            address = coalesce(public.import_text(row_data, 'address'), address),
            legal_name = coalesce(fields ->> 'legal_name', legal_name),
            tax_id = coalesce(fields ->> 'tax_id', tax_id),
            business_type = coalesce(fields ->> 'business_type', business_type),
            branch_code = coalesce(fields ->> 'branch_code', branch_code),
            branch_name = coalesce(fields ->> 'branch_name', branch_name),
            billing_address = coalesce(fields ->> 'billing_address', billing_address, public.import_text(row_data, 'address')),
            postal_code = coalesce(fields ->> 'postal_code', postal_code),
            notes = coalesce(public.import_text(row_data, 'notes'), notes),
            is_active = true
        where id = found.id
        returning * into saved;
        row_action := 'update';
      end if;
      -- เครดิต/มัดจำ (ตารางเฉพาะผู้บริหาร)
      if credit_value is not null or deposit_value is not null then
        insert into public.customer_finance_terms (customer_id, credit_days, deposit_percent)
        values (saved.id, coalesce(credit_value::integer, 0), coalesce(deposit_value, 0))
        on conflict (customer_id) do update
        set credit_days = coalesce(credit_value::integer, public.customer_finance_terms.credit_days),
            deposit_percent = coalesce(deposit_value, public.customer_finance_terms.deposit_percent);
      end if;
      -- เป็น Supplier ด้วย → FlowAccount 1 ราย (ผู้จำหน่ายและลูกค้า)
      if is_supplier_value = 'ใช่' then
        select id into supplier_ref from public.suppliers where same_as_customer_id = saved.id;
        if supplier_ref is null then
          select id into supplier_ref from public.suppliers
          where lower(btrim(name)) = lower(party_name) and same_as_customer_id is null order by created_at limit 1;
          if supplier_ref is null then
            insert into public.suppliers (name, contact_name, phone, email, address, legal_name, tax_id, business_type,
                                          branch_code, branch_name, billing_address, postal_code, notes)
            values (saved.name, saved.contact_name, saved.phone, saved.email, saved.address, saved.legal_name, saved.tax_id,
                    saved.business_type, saved.branch_code, saved.branch_name, saved.billing_address, saved.postal_code,
                    'สร้างจากชีตลูกค้า (เป็น Supplier ด้วย)')
            returning id into supplier_ref;
          end if;
          update public.suppliers set same_as_customer_id = saved.id where id = supplier_ref;
        end if;
      end if;
      results := results || public.import_result('customers', row_data, row_action, saved.contact_code || ' ' || party_name);
    exception when others then
      results := results || public.import_result('customers', row_data, 'error', party_name, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ชีต "สินค้า (SKU)": ชื่อสินค้า* รหัส SKU* ลูกค้า ขนาดซอง (กรัม) ซอง/กล่อง กล่อง/ลัง ราคาตกลง (บาท/ซอง)
--   สูตร BOM ที่ใช้ หมายเหตุ · หน่วยบรรจุ ซอง → กล่อง → ลัง (มีแล้วต่างจากเดิม = แจ้ง ไม่ทับ) · ราคาตกลง = ราคาขายชั้นซอง
-- ---------------------------------------------------------------------
create function public.import_skus(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  sku_code text;
  customer_value text;
  customer_ref uuid;
  per_box numeric;
  per_case numeric;
  price_value numeric;
  latest_price numeric;
  wanted jsonb;
  existing jsonb;
  found public.skus;
  saved public.skus;
  row_action text;
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    sku_code := null;
    found := null;
    latest_price := null;
    begin
      sku_code := upper(public.import_required(row_data, 'code', 'รหัส SKU'));
      customer_value := public.import_text(row_data, 'customer');
      customer_ref := null;
      if customer_value is not null then
        customer_ref := public.import_find_customer(customer_value);
        if customer_ref is null then
          raise exception 'ไม่พบลูกค้า "%" (ชื่อต้องตรงกับชีตลูกค้า)', customer_value using errcode = 'check_violation';
        end if;
      end if;
      per_box := public.import_number(row_data, 'sachets_per_box', 'ซอง/กล่อง');
      per_case := public.import_number(row_data, 'boxes_per_case', 'กล่อง/ลัง');
      price_value := public.import_number(row_data, 'price_per_sachet', 'ราคาตกลง (บาท/ซอง)');
      if coalesce(price_value, 0) < 0 then
        raise exception 'ราคาต้องไม่ติดลบ' using errcode = 'check_violation';
      end if;
      wanted := jsonb_build_array(jsonb_build_object('level', 1, 'unit_name', 'ซอง', 'units', 1));
      if per_box is not null then
        if per_box < 1 or per_box <> trunc(per_box) then
          raise exception 'ช่อง "ซอง/กล่อง" ต้องเป็นจำนวนเต็ม ≥ 1' using errcode = 'check_violation';
        end if;
        wanted := wanted || jsonb_build_object('level', 2, 'unit_name', 'กล่อง', 'units', per_box::integer);
        if per_case is not null then
          if per_case < 1 or per_case <> trunc(per_case) then
            raise exception 'ช่อง "กล่อง/ลัง" ต้องเป็นจำนวนเต็ม ≥ 1' using errcode = 'check_violation';
          end if;
          wanted := wanted || jsonb_build_object('level', 3, 'unit_name', 'ลัง', 'units', per_case::integer);
        end if;
      elsif per_case is not null then
        raise exception 'มี "กล่อง/ลัง" ต้องกรอก "ซอง/กล่อง" ด้วย' using errcode = 'check_violation';
      end if;

      select * into found from public.skus where upper(code) = sku_code;
      if found.id is null then
        insert into public.skus (code, name, customer_id, description, bom_recipe_name)
        values (sku_code, public.import_required(row_data, 'name', 'ชื่อสินค้า'), customer_ref,
                concat_ws(' · ', 'ซอง ' || public.import_text(row_data, 'sachet_grams') || ' g', public.import_text(row_data, 'notes')),
                public.import_text(row_data, 'bom_name'))
        returning * into saved;
        row_action := 'create';
      else
        update public.skus
        set name = coalesce(public.import_text(row_data, 'name'), name),
            customer_id = coalesce(customer_ref, skus.customer_id),
            bom_recipe_name = coalesce(public.import_text(row_data, 'bom_name'), bom_recipe_name),
            is_active = true
        where id = found.id
        returning * into saved;
        row_action := 'update';
      end if;

      select coalesce(jsonb_agg(jsonb_build_object('level', packaging.level, 'unit_name', packaging.unit_name,
                                                   'units', packaging.units_per_level_below) order by packaging.level), '[]'::jsonb)
        into existing from public.sku_packaging_levels as packaging where packaging.sku_id = saved.id;
      if jsonb_array_length(existing) = 0 then
        insert into public.sku_packaging_levels (sku_id, level, unit_name, units_per_level_below)
        select saved.id, (item ->> 'level')::smallint, item ->> 'unit_name', (item ->> 'units')::integer
        from jsonb_array_elements(wanted) as item;
      elsif existing <> wanted and (per_box is not null or per_case is not null) then
        raise exception 'หน่วยบรรจุต่างจากที่มีอยู่ (มี: %) — แก้ในหน้า SKU',
          (select string_agg(item ->> 'unit_name' || case when (item ->> 'level')::int > 1 then ' ' || (item ->> 'units') else '' end, ' → ')
           from jsonb_array_elements(existing) as item)
          using errcode = 'check_violation';
      end if;
      if price_value is not null then
        select price.unit_price into latest_price from public.sku_prices as price
        where price.sku_id = saved.id and price.packaging_level = 1
        order by price.effective_from desc, price.created_at desc limit 1;
        if latest_price is distinct from price_value then
          insert into public.sku_prices (sku_id, packaging_level, unit_price, notes)
          values (saved.id, 1, price_value, 'ราคาตกลงจากไฟล์ตั้งต้น');
        end if;
      end if;
      results := results || public.import_result('skus', row_data, row_action, saved.code || ' ' || saved.name);
    exception when others then
      results := results || public.import_result('skus', row_data, 'error', sku_code, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ชีต "สูตร BOM": 1 แถว = 1 รายการ · ชื่อสูตร* ลูกค้า ขนาดซอง (กรัม) ผลิตต่อ 1 Batch (kg) Loss (%) ลำดับ
--   รายการ* (ชื่อตามชีตวัตถุดิบ) ประเภทรายการ ▼ สัดส่วน (%) — วัตถุดิบ · ปริมาณต่อ 1 ซอง (ชิ้น) — บรรจุภัณฑ์ หมายเหตุ
--   แปลง: วัตถุดิบ = ต่อ Batch ปริมาณ = Batch × % (หน่วยสาร kg/g) + เก็บ % สูตร · บรรจุภัณฑ์ = ต่อซอง (ชั้น 1)
--   ตัวอย่าง: Batch 200 kg · Whey 60% → 120 kg · ซองฟอยล์ 1 ชิ้น/ซอง · ผลผลิต = 200,000 g ÷ 10 g = 20,000 ซอง
--   % วัตถุดิบรวมต้อง = 100 · ใช้กับทุก SKU ที่ชีตสินค้าระบุ "สูตร BOM ที่ใช้" = ชื่อสูตรนี้ (สร้างเป็นร่าง)
-- ---------------------------------------------------------------------
create function public.import_boms(rows jsonb)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  recipe text;
  recipe_rows jsonb;
  first_row jsonb;
  row_data jsonb;
  item jsonb;
  results jsonb := '[]'::jsonb;
  row_errors jsonb;
  batch_kg numeric;
  sachet_grams numeric;
  loss_value numeric;
  percent_total numeric;
  wanted_items jsonb;
  material public.materials;
  type_value text;
  percent_value numeric;
  per_sachet numeric;
  quantity_value numeric;
  target_sku public.skus;
  sku_count integer;
  draft public.boms;
  latest public.boms;
  latest_items jsonb;
  wanted_compare jsonb;
  saved_item_id uuid;
  bom_action text;
  sku_labels text;
  customer_value text;
begin
  for recipe, recipe_rows in
    select btrim(value ->> 'recipe'), jsonb_agg(value order by coalesce((value ->> 'sort_order')::numeric, 0), (value ->> '_row')::int)
    from jsonb_array_elements(coalesce(rows, '[]'::jsonb))
    group by btrim(value ->> 'recipe')
  loop
    row_errors := '[]'::jsonb;
    first_row := recipe_rows -> 0;
    begin
      if recipe is null or recipe = '' then
        raise exception 'กรอกช่อง "ชื่อสูตร (BOM)"' using errcode = 'check_violation';
      end if;
      customer_value := public.import_text(first_row, 'customer');
      if customer_value is not null and public.import_find_customer(customer_value) is null then
        raise exception 'ไม่พบลูกค้า "%" (ชื่อต้องตรงกับชีตลูกค้า)', customer_value using errcode = 'check_violation';
      end if;
      batch_kg := public.import_number(first_row, 'batch_kg', 'ผลิตต่อ 1 Batch (kg)');
      sachet_grams := public.import_number(first_row, 'sachet_grams', 'ขนาดซอง (กรัม)');
      loss_value := coalesce(public.import_number(first_row, 'loss_percent', 'Loss (%)'), 0);
      if coalesce(batch_kg, 0) <= 0 then
        raise exception 'กรอก "ผลิตต่อ 1 Batch (kg)" มากกว่า 0 (แถวแรกของสูตร)' using errcode = 'check_violation';
      end if;
      if loss_value < 0 or loss_value > 50 then
        raise exception '"Loss (%%)" ต้องอยู่ระหว่าง 0-50' using errcode = 'check_violation';
      end if;
      select count(*), string_agg(code, ', ' order by code) into sku_count, sku_labels
      from public.skus where lower(btrim(bom_recipe_name)) = lower(recipe) and is_active;
      if sku_count = 0 then
        raise exception 'ไม่มี SKU ที่ใช้สูตร "%" (กรอกชื่อสูตรในชีตสินค้า คอลัมน์ "สูตร BOM ที่ใช้")', recipe using errcode = 'check_violation';
      end if;

      -- รายการ: ตรวจทุกแถว เก็บแถวผิดทั้งหมด
      wanted_items := '[]'::jsonb;
      percent_total := 0;
      for row_data in select value from jsonb_array_elements(recipe_rows) loop
        begin
          material := null;
          select * into material from public.materials
          where id = public.import_find_material(public.import_required(row_data, 'material', 'รายการ'));
          if material.id is null then
            raise exception 'ไม่พบ "%" (ชื่อต้องตรงกับชีตวัตถุดิบ)', public.import_text(row_data, 'material') using errcode = 'check_violation';
          end if;
          type_value := coalesce(public.import_text(row_data, 'item_type'),
            case when material.category_code = 'raw_material' then 'วัตถุดิบ' else 'บรรจุภัณฑ์' end);
          if type_value not in ('วัตถุดิบ', 'บรรจุภัณฑ์', 'กันชื้น', 'ฉลาก/สติ๊กเกอร์', 'อื่นๆ') then
            raise exception '"ประเภทรายการ" เลือกจากรายการ' using errcode = 'check_violation';
          end if;
          percent_value := public.import_number(row_data, 'percent', 'สัดส่วน (%)');
          per_sachet := public.import_number(row_data, 'per_sachet', 'ปริมาณต่อ 1 ซอง (ชิ้น)');
          if type_value = 'วัตถุดิบ' then
            if coalesce(percent_value, 0) <= 0 or percent_value > 100 then
              raise exception 'วัตถุดิบต้องกรอก "สัดส่วน (%%)" มากกว่า 0 ไม่เกิน 100' using errcode = 'check_violation';
            end if;
            if material.stock_unit not in ('kg', 'g') then
              raise exception '% หน่วย % — วัตถุดิบที่คิดเป็น %% ต้องมีหน่วย kg หรือ g', material.code, material.stock_unit
                using errcode = 'check_violation';
            end if;
            percent_total := percent_total + percent_value;
            -- Batch kg × % → หน่วยของสาร · ตัวอย่าง: 200 kg × 60% = 120 kg (สารหน่วย g = 120,000 g)
            quantity_value := round(batch_kg * percent_value / 100 * case when material.stock_unit = 'g' then 1000 else 1 end, 6);
            wanted_items := wanted_items || jsonb_build_object('material_id', material.id, 'usage_basis', 'per_batch',
              'packaging_level', null, 'quantity', quantity_value, 'percentage', percent_value,
              'notes', public.import_text(row_data, 'notes'));
          else
            if coalesce(per_sachet, 0) <= 0 then
              raise exception '% ต้องกรอก "ปริมาณต่อ 1 ซอง (ชิ้น)" มากกว่า 0', type_value using errcode = 'check_violation';
            end if;
            wanted_items := wanted_items || jsonb_build_object('material_id', material.id, 'usage_basis', 'per_packaging_level',
              'packaging_level', 1, 'quantity', per_sachet, 'percentage', null, 'notes', public.import_text(row_data, 'notes'));
          end if;
        exception when others then
          row_errors := row_errors || public.import_result('boms', row_data, 'error', recipe, sqlerrm);
        end;
      end loop;
      if jsonb_array_length(row_errors) = 0 and abs(percent_total - 100) > 0.01 then
        raise exception 'สัดส่วนวัตถุดิบรวม % %% — ต้องรวม = 100', trim_scale(percent_total) using errcode = 'check_violation';
      end if;
      if jsonb_array_length(row_errors) > 0 then
        results := results || row_errors;
        continue;
      end if;
      select coalesce(jsonb_agg(jsonb_build_object(
               'material_id', wanted ->> 'material_id', 'usage_basis', wanted ->> 'usage_basis',
               'packaging_level', (wanted ->> 'packaging_level')::int, 'quantity', (wanted ->> 'quantity')::numeric)
               order by wanted ->> 'material_id', wanted ->> 'usage_basis', (wanted ->> 'quantity')::numeric), '[]'::jsonb)
        into wanted_compare from jsonb_array_elements(wanted_items) as wanted;

      -- ทุก SKU ที่ใช้สูตรนี้
      bom_action := null;
      for target_sku in
        select * from public.skus where lower(btrim(bom_recipe_name)) = lower(recipe) and is_active order by code
      loop
        sachet_grams := coalesce(sachet_grams, nullif(substring(target_sku.description from 'ซอง ([0-9.]+) g'), '')::numeric);
        if coalesce(sachet_grams, 0) <= 0 then
          raise exception 'กรอก "ขนาดซอง (กรัม)" (ชีต BOM หรือชีตสินค้า) เพื่อคิดผลผลิตต่อ Batch' using errcode = 'check_violation';
        end if;
        draft := null;
        latest := null;
        select * into draft from public.boms where sku_id = target_sku.id and status = 'draft' order by version desc limit 1;
        if draft.id is null then
          select * into latest from public.boms where sku_id = target_sku.id order by version desc limit 1;
          if latest.id is not null then
            select coalesce(jsonb_agg(jsonb_build_object(
                     'material_id', existing_item.material_id::text, 'usage_basis', existing_item.usage_basis,
                     'packaging_level', existing_item.packaging_level::int, 'quantity', existing_item.quantity::numeric)
                     order by existing_item.material_id::text, existing_item.usage_basis, existing_item.quantity), '[]'::jsonb)
              into latest_items from public.bom_items as existing_item where existing_item.bom_id = latest.id;
            if latest.batch_size = batch_kg and latest.batch_unit = 'kg'
               and latest.output_base_units_per_batch = floor(batch_kg * 1000 / sachet_grams)
               and latest_items = wanted_compare then
              bom_action := coalesce(bom_action, 'skip');
              continue;
            end if;
          end if;
          insert into public.boms (sku_id, version, batch_size, batch_unit, output_base_units_per_batch,
                                   loss_allowance_percent, unit_weight_grams, notes)
          values (target_sku.id, coalesce(latest.version, 0) + 1, batch_kg, 'kg', floor(batch_kg * 1000 / sachet_grams)::integer,
                  loss_value, sachet_grams, 'สูตร "' || recipe || '" จากไฟล์ตั้งต้น (ร่าง — R&D เปิดใช้ที่หน้า BOM)')
          returning * into draft;
          bom_action := 'create';
        else
          delete from public.bom_item_formula_percentages
          where bom_item_id in (select id from public.bom_items where bom_id = draft.id);
          delete from public.bom_items where bom_id = draft.id;
          update public.boms
          set batch_size = batch_kg, batch_unit = 'kg', output_base_units_per_batch = floor(batch_kg * 1000 / sachet_grams)::integer,
              loss_allowance_percent = loss_value, unit_weight_grams = sachet_grams
          where id = draft.id;
          bom_action := case when bom_action = 'create' then 'create' else 'update' end;
        end if;
        for item in select value from jsonb_array_elements(wanted_items) with ordinality as entry(value, position) loop
          insert into public.bom_items (bom_id, material_id, usage_basis, packaging_level, quantity, sort_order, notes)
          values (draft.id, (item ->> 'material_id')::uuid, item ->> 'usage_basis', (item ->> 'packaging_level')::smallint,
                  (item ->> 'quantity')::numeric,
                  (select count(*) * 10 from public.bom_items where bom_id = draft.id) + 10, item ->> 'notes')
          returning id into saved_item_id;
          if item ->> 'percentage' is not null then
            insert into public.bom_item_formula_percentages (bom_item_id, percentage)
            values (saved_item_id, (item ->> 'percentage')::numeric);
          end if;
        end loop;
      end loop;
      for row_data in select value from jsonb_array_elements(recipe_rows) loop
        results := results || public.import_result('boms', row_data, bom_action,
          recipe || ' → ' || sku_labels || case when bom_action = 'skip' then '' else ' (ร่าง)' end,
          case when bom_action = 'skip' then 'สูตรเหมือนเวอร์ชันที่มีอยู่' end);
      end loop;
    exception when others then
      for row_data in select value from jsonb_array_elements(recipe_rows) loop
        results := results || public.import_result('boms', row_data, 'error', recipe, sqlerrm);
      end loop;
    end;
  end loop;
  return results;
end;
$$;

-- หาห้องคลังจากรหัสหรือชื่อ · ตัวอย่าง: 'คลังหลัก' → MAIN · 'WIP-A1' → WIP-A1
create function public.import_find_location(value text)
returns public.storage_locations
language sql
stable
set search_path = ''
as $$
  select * from public.storage_locations
  where upper(code) = upper(btrim(value)) or lower(btrim(name)) = lower(btrim(value))
  order by (upper(code) = upper(btrim(value))) desc
  limit 1
$$;

-- ---------------------------------------------------------------------
-- ชีต "ยอดสต็อกยกมา": รายการ* Lot ของ Supplier จำนวนคงเหลือ* หน่วย วันหมดอายุ ต้นทุนต่อหน่วย Supplier ห้องที่เก็บ*
--   วันที่นับ ผู้นับ หมายเหตุ → ใบรับเข้าไม่มี PO "ยกยอดตั้งต้น" 1 ใบ → Lot เข้ากักกัน QC → ผู้บริหารอนุมัติ → QC
--   (ห้องที่เก็บ = ที่วางหลัง QC ปล่อย — บันทึกในหมายเหตุ Lot)
-- ---------------------------------------------------------------------
create function public.import_opening_stock(rows jsonb, device text)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  material public.materials;
  material_value text;
  quantity_value numeric;
  unit_value text;
  expiry_value date;
  counted_value date;
  cost_value numeric;
  supplier_value text;
  room public.storage_locations;
  row_key text;
  receipt public.non_po_receipts;
  saved_lot public.lots;
  lot_prefix text;
  quarantine_id uuid := public.default_location('quarantine');
  position_number integer := 0;
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    material_value := null;
    material := null;
    room := null;
    begin
      material_value := public.import_required(row_data, 'material', 'รายการ');
      select * into material from public.materials where id = public.import_find_material(material_value);
      if material.id is null then
        raise exception 'ไม่พบ "%" (ชื่อต้องตรงกับชีตวัตถุดิบ)', material_value using errcode = 'check_violation';
      end if;
      quantity_value := public.import_number(row_data, 'quantity', 'จำนวนคงเหลือ');
      if coalesce(quantity_value, 0) <= 0 then
        raise exception 'กรอก "จำนวนคงเหลือ" มากกว่า 0' using errcode = 'check_violation';
      end if;
      unit_value := public.import_stock_unit(public.import_text(row_data, 'unit'));
      if unit_value is not null and unit_value <> material.stock_unit then
        raise exception 'หน่วยไม่ตรง: % ใช้หน่วย % (ได้ %)', material.code, coalesce(material.unit_label, material.stock_unit),
          public.import_text(row_data, 'unit') using errcode = 'check_violation';
      end if;
      expiry_value := public.import_date(row_data, 'expiry_date', 'วันหมดอายุ');
      counted_value := public.import_date(row_data, 'counted_on', 'วันที่นับ');
      cost_value := public.import_number(row_data, 'unit_cost', 'ต้นทุนต่อหน่วย');
      if coalesce(cost_value, 0) < 0 then
        raise exception 'ต้นทุนต้องไม่ติดลบ' using errcode = 'check_violation';
      end if;
      supplier_value := public.import_text(row_data, 'supplier');
      if supplier_value is not null and public.import_find_supplier(supplier_value) is null then
        raise exception 'ไม่พบ Supplier "%" (ชื่อต้องตรงกับชีต Supplier — ไม่ทราบให้เว้นว่าง)', supplier_value using errcode = 'check_violation';
      end if;
      select * into room from public.import_find_location(public.import_required(row_data, 'location', 'ห้องที่เก็บ'));
      if room.id is null then
        raise exception 'ไม่พบห้อง "%" (ต้องมีในชีตห้องคลัง)', public.import_text(row_data, 'location') using errcode = 'check_violation';
      end if;
      if room.location_type not in ('main', 'wip') then
        raise exception 'ห้อง % เป็นชนิดที่เก็บวัตถุดิบไม่ได้ (ใช้คลังหลัก/WIP)', room.code using errcode = 'check_violation';
      end if;
      if quarantine_id is null then
        raise exception 'ยังไม่มีห้องกักกัน QC' using errcode = 'check_violation';
      end if;
      row_key := concat_ws('|', material.code, coalesce(public.import_text(row_data, 'supplier_lot_number'), '-'),
                           coalesce(expiry_value::text, '-'), trim_scale(quantity_value)::text);
      if exists (select 1 from public.initial_stock_import_keys as stored where stored.import_key = row_key) then
        results := results || public.import_result('opening_stock', row_data, 'skip', material.code, 'นำเข้าแล้ว');
        continue;
      end if;
      if receipt.id is null then
        insert into public.non_po_receipts (reason_code, reason_note, notes, request_device, from_initial_import, created_by)
        values ('opening_balance', 'นำเข้าจาก Excel', 'ยกยอดตั้งต้นจากไฟล์ข้อมูลตั้งต้น — ผู้บริหารอนุมัติ', left(device, 300), true, auth.uid())
        returning * into receipt;
      end if;
      position_number := position_number + 1;
      lot_prefix := material.code || '-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM');
      insert into public.lots (lot_number, lot_kind, material_id, supplier_lot_number, expiry_date, notes, created_by)
      values (lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 3), 'material', material.id,
              public.import_text(row_data, 'supplier_lot_number'), expiry_value,
              concat_ws(' · ', 'ยกยอดตั้งต้น ' || receipt.document_number, 'เก็บที่ ' || room.code,
                        'Supplier ' || supplier_value, 'นับ ' || to_char(counted_value, 'DD/MM/YYYY'),
                        'ผู้นับ ' || public.import_text(row_data, 'counted_by'), public.import_text(row_data, 'notes')),
              auth.uid())
      returning * into saved_lot;
      insert into public.non_po_receipt_lines (receipt_id, lot_id, material_id, sort_order, created_by)
      values (receipt.id, saved_lot.id, material.id, position_number, auth.uid());
      perform public.record_stock_movement(saved_lot.id, 'receive_non_po', null, quarantine_id, quantity_value,
        'ยกยอดตั้งต้น', receipt.document_number, device);
      if cost_value is not null then
        insert into public.lot_unit_costs (lot_id, unit_cost, created_by) values (saved_lot.id, cost_value, auth.uid());
      end if;
      insert into public.initial_stock_import_keys (import_key, lot_id) values (row_key, saved_lot.id);
      results := results || public.import_result('opening_stock', row_data, 'create',
        saved_lot.lot_number || ' (' || receipt.document_number || ')');
    exception when others then
      results := results || public.import_result('opening_stock', row_data, 'error', material_value, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ชีต "FG ยกมา": สินค้า (รหัส SKU)* จำนวน (ลัง) จำนวน (กระสอบ/กล่อง) จำนวน (ซอง) Batch/Lot อ้างอิง วันผลิต
--   สถานะ* (พร้อมส่ง/รอ QC) ลูกค้าที่จองไว้ หมายเหตุ
--   → Lot FG ใหม่ในคลัง FG (movement fg_receive เหตุผล "ยกยอดตั้งต้น") · พร้อมส่ง = ปล่อยแล้ว · รอ QC = กักไว้ให้ QC ตรวจ
--   ตัวอย่าง: 2 ลัง + 3 กล่อง + 5 ซอง (กล่อง 30 ซอง · ลัง 30 กล่อง) = 1,800 + 90 + 5 = 1,895 ซอง
-- ---------------------------------------------------------------------
create function public.import_fg_opening(rows jsonb, device text)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  row_data jsonb;
  results jsonb := '[]'::jsonb;
  sku_value text;
  target_sku public.skus;
  cases numeric;
  boxes numeric;
  sachets numeric;
  per_case numeric;
  per_box numeric;
  total_units numeric;
  status_value text;
  produced_value date;
  customer_value text;
  row_key text;
  saved_lot public.lots;
  lot_prefix text;
  fg_location uuid := public.default_location('fg');
begin
  for row_data in select value from jsonb_array_elements(coalesce(rows, '[]'::jsonb)) loop
    sku_value := null;
    target_sku := null;
    begin
      sku_value := upper(public.import_required(row_data, 'sku', 'สินค้า (รหัส SKU)'));
      select * into target_sku from public.skus where upper(code) = sku_value;
      if target_sku.id is null then
        raise exception 'ไม่พบ SKU % (ต้องมีในชีตสินค้า)', sku_value using errcode = 'check_violation';
      end if;
      cases := coalesce(public.import_number(row_data, 'cases', 'จำนวน (ลัง)'), 0);
      boxes := coalesce(public.import_number(row_data, 'boxes', 'จำนวน (กระสอบ/กล่อง)'), 0);
      sachets := coalesce(public.import_number(row_data, 'sachets', 'จำนวน (ซอง)'), 0);
      if cases < 0 or boxes < 0 or sachets < 0 or cases <> trunc(cases) or boxes <> trunc(boxes) or sachets <> trunc(sachets) then
        raise exception 'จำนวนต้องเป็นจำนวนเต็มไม่ติดลบ' using errcode = 'check_violation';
      end if;
      per_box := public.sku_base_units_per_level(target_sku.id, 2::smallint);
      per_case := public.sku_base_units_per_level(target_sku.id, 3::smallint);
      if boxes > 0 and per_box is null then
        raise exception 'SKU % ไม่มีหน่วยชั้น 2 (กล่อง) — กรอก "ซอง/กล่อง" ในชีตสินค้า', sku_value using errcode = 'check_violation';
      end if;
      if cases > 0 and per_case is null then
        raise exception 'SKU % ไม่มีหน่วยชั้น 3 (ลัง) — กรอก "กล่อง/ลัง" ในชีตสินค้า', sku_value using errcode = 'check_violation';
      end if;
      total_units := cases * coalesce(per_case, 0) + boxes * coalesce(per_box, 0) + sachets;
      if total_units <= 0 then
        raise exception 'กรอกจำนวน (ลัง/กล่อง/ซอง) อย่างน้อย 1 ช่อง' using errcode = 'check_violation';
      end if;
      status_value := case public.import_required(row_data, 'status', 'สถานะ')
        when 'พร้อมส่ง' then 'released' when 'รอ QC' then 'hold' else 'invalid' end;
      if status_value = 'invalid' then
        raise exception 'ช่อง "สถานะ" ใส่ พร้อมส่ง หรือ รอ QC' using errcode = 'check_violation';
      end if;
      produced_value := public.import_date(row_data, 'produced_on', 'วันผลิต');
      customer_value := public.import_text(row_data, 'reserved_customer');
      if customer_value is not null and public.import_find_customer(customer_value) is null then
        raise exception 'ไม่พบลูกค้า "%" (ชื่อต้องตรงกับชีตลูกค้า)', customer_value using errcode = 'check_violation';
      end if;
      if fg_location is null then
        raise exception 'ยังไม่มีห้องคลัง FG' using errcode = 'check_violation';
      end if;
      row_key := concat_ws('|', 'FG', target_sku.code, coalesce(public.import_text(row_data, 'batch_reference'), '-'),
                           coalesce(produced_value::text, '-'), total_units::text);
      if exists (select 1 from public.initial_stock_import_keys as stored where stored.import_key = row_key) then
        results := results || public.import_result('fg_opening', row_data, 'skip', target_sku.code, 'นำเข้าแล้ว');
        continue;
      end if;
      lot_prefix := 'FG-' || to_char(now() at time zone 'Asia/Bangkok', 'YYMM') || '-000';
      insert into public.lots (lot_number, lot_kind, sku_id, batch_reference, status, status_changed_at, status_changed_by, notes, created_by)
      values (lot_prefix || '-' || public.next_lot_sequence(lot_prefix, 2), 'fg', target_sku.id,
              public.import_text(row_data, 'batch_reference'), status_value,
              case when status_value = 'released' then now() end, case when status_value = 'released' then auth.uid() end,
              concat_ws(' · ', 'FG ยกยอดตั้งต้น', 'ผลิต ' || to_char(produced_value, 'DD/MM/YYYY'),
                        'จองให้ ' || customer_value, public.import_text(row_data, 'notes')),
              auth.uid())
      returning * into saved_lot;
      perform public.record_stock_movement(saved_lot.id, 'fg_receive', null, fg_location, total_units,
        'ยกยอดตั้งต้น', 'FG ยกมาจากไฟล์ตั้งต้น', device);
      insert into public.initial_stock_import_keys (import_key, lot_id) values (row_key, saved_lot.id);
      results := results || public.import_result('fg_opening', row_data, 'create',
        saved_lot.lot_number || ' ' || target_sku.code || ' ' || total_units::text || ' ซอง'
        || case when status_value = 'hold' then ' (รอ QC)' else '' end);
    exception when others then
      results := results || public.import_result('fg_opening', row_data, 'error', sku_value, sqlerrm);
    end;
  end loop;
  return results;
end;
$$;

-- ---------------------------------------------------------------------
-- ตัวหลัก (ผู้บริหารเท่านั้น)
--   payload = {"rooms", "warehouse_rooms", "materials", "suppliers", "customers", "skus", "boms", "opening_stock", "fg_opening"}
--   แต่ละแถวมี "_row" = เลขแถวใน Excel · คืน {dry_run, committed, error_count, summary, results, non_po_receipt_number}
-- ---------------------------------------------------------------------
create function public.import_initial_data(
  payload jsonb,
  dry_run boolean default true,
  file_name text default null,
  device text default null,
  source_file_path text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  results jsonb := '[]'::jsonb;
  error_count integer := 0;
  summary jsonb;
  receipt_number text;
  receipt_ref uuid;
  saved_import public.initial_data_imports;
  committed boolean := false;
begin
  if not public.has_position('executive') then
    raise exception 'นำเข้าข้อมูลตั้งต้นได้เฉพาะผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if payload is null or jsonb_typeof(payload) <> 'object' then
    raise exception 'ไม่พบข้อมูลในไฟล์' using errcode = 'check_violation';
  end if;
  if not dry_run and nullif(btrim(source_file_path), '') is null then
    raise exception 'ต้องเก็บไฟล์ต้นฉบับก่อนนำเข้า' using errcode = 'check_violation';
  end if;
  begin
    -- ลำดับตาม docs/import/README.md
    results := results || public.import_rooms(payload -> 'rooms');
    results := results || public.import_warehouse_rooms(payload -> 'warehouse_rooms');
    results := results || public.import_materials(payload -> 'materials');
    results := results || public.import_suppliers(payload -> 'suppliers');
    results := results || public.import_material_supplier_links(payload -> 'materials');
    results := results || public.import_customers(payload -> 'customers');
    results := results || public.import_skus(payload -> 'skus');
    results := results || public.import_boms(payload -> 'boms');
    results := results || public.import_opening_stock(payload -> 'opening_stock', device);
    results := results || public.import_fg_opening(payload -> 'fg_opening', device);
    select count(*) into error_count from jsonb_array_elements(results) as item where item ->> 'action' = 'error';
    select receipt.id, receipt.document_number into receipt_ref, receipt_number
    from public.non_po_receipts as receipt
    where receipt.from_initial_import and receipt.created_by = auth.uid() and receipt.created_at = now()
    limit 1;
    -- สรุปต่อชีต · ตัวอย่าง: {"materials": {"create": 10, "update": 2}, "boms": {"error": 1}}
    select coalesce(jsonb_object_agg(sheet_name, counts), '{}'::jsonb) into summary
    from (
      select sheet_name, jsonb_object_agg(action_name, total) as counts
      from (
        select item ->> 'sheet' as sheet_name, item ->> 'action' as action_name, count(*) as total
        from jsonb_array_elements(results) as item
        group by 1, 2
      ) as per_action
      group by sheet_name
    ) as per_sheet;
    if dry_run or error_count > 0 then
      raise exception using errcode = 'P0099', message = 'import_rollback';
    end if;
    insert into public.initial_data_imports (file_name, source_file_path, summary, non_po_receipt_id, device, created_by)
    values (left(file_name, 200), source_file_path, summary, receipt_ref, left(device, 300), auth.uid())
    returning * into saved_import;
    update public.initial_stock_import_keys set import_id = saved_import.id where import_id is null;
    committed := true;
  exception when sqlstate 'P0099' then
    -- ตรวจอย่างเดียว / มีแถวผิด → ถอยทุกอย่างในบล็อกนี้ (ไม่บันทึก) แต่ยังส่งผลตรวจกลับ
    receipt_number := null;
  end;
  return jsonb_build_object(
    'dry_run', dry_run,
    'committed', committed,
    'error_count', error_count,
    'summary', coalesce(summary, '{}'::jsonb),
    'results', results,
    'non_po_receipt_number', case when committed then receipt_number end
  );
end;
$$;

revoke all on function public.import_text(jsonb, text), public.import_number(jsonb, text, text),
  public.import_date(jsonb, text, text), public.import_required(jsonb, text, text),
  public.import_result(text, jsonb, text, text, text), public.import_stock_unit(text), public.import_business_type(text),
  public.import_branch_code(text), public.import_flowaccount_fields(jsonb),
  public.import_find_supplier(text), public.import_find_customer(text), public.import_find_material(text),
  public.import_find_location(text), public.import_rooms(jsonb), public.import_warehouse_rooms(jsonb),
  public.import_materials(jsonb), public.import_material_supplier_links(jsonb), public.import_suppliers(jsonb),
  public.import_customers(jsonb), public.import_skus(jsonb), public.import_boms(jsonb),
  public.import_opening_stock(jsonb, text), public.import_fg_opening(jsonb, text),
  public.import_initial_data(jsonb, boolean, text, text, text)
  from public, anon, authenticated;
grant execute on function public.import_initial_data(jsonb, boolean, text, text, text) to authenticated;

-- ---------------------------------------------------------------------
-- อนุมัติรับเข้าไม่มี PO: ยอดยกมาจากไฟล์ตั้งต้น = ผู้บริหารเท่านั้น (ข้อความอื่นเหมือนชุด 8)
-- ---------------------------------------------------------------------
create or replace function public.decide_non_po_receipt(
  target_receipt_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.non_po_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_receipt public.non_po_receipts;
  clean_note text := nullif(btrim(note), '');
  quarantine_balance record;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติรับเข้าไม่มี PO ได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_receipt from public.non_po_receipts where id = target_receipt_id for update;
  if saved_receipt.id is null or saved_receipt.status <> 'pending_approval' then
    raise exception 'ใบนี้ไม่ได้รออนุมัติแล้ว' using errcode = 'check_violation';
  end if;
  -- ยอดยกมาจากไฟล์ตั้งต้น (ชุด 23): ผู้บริหารเท่านั้น · ผู้นำเข้าอนุมัติเองได้เฉพาะเมื่อไม่มีผู้บริหารคนอื่น
  if saved_receipt.from_initial_import then
    if not public.has_position('executive') then
      raise exception 'ยอดยกมาจากไฟล์ตั้งต้นต้องให้ผู้บริหารอนุมัติ' using errcode = 'insufficient_privilege';
    end if;
    if saved_receipt.created_by = auth.uid() and exists (
      select 1 from public.profiles
      where position_code = 'executive' and is_active and id <> auth.uid()
    ) then
      raise exception 'ให้ผู้บริหารคนอื่นอนุมัติยอดยกมาที่คุณนำเข้า' using errcode = 'insufficient_privilege';
    end if;
  elsif saved_receipt.created_by = auth.uid() then
    raise exception 'อนุมัติใบของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  if not approve then
    -- ไม่อนุมัติ: เอายอดออกจากกักกัน (ของไม่ถูกรับเข้าระบบ) · Lot เป็น "ไม่ผ่าน"
    for quarantine_balance in
      select balance.lot_id, balance.location_id, balance.quantity
      from public.non_po_receipt_lines as line
      join public.v_lot_location_balances as balance on balance.lot_id = line.lot_id
      join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'quarantine'
      where line.receipt_id = target_receipt_id and balance.quantity > 0
    loop
      perform public.record_stock_movement(quarantine_balance.lot_id, 'non_po_rejected', quarantine_balance.location_id,
        null, quarantine_balance.quantity, 'ไม่อนุมัติรับเข้าไม่มี PO', clean_note, device);
    end loop;
    update public.lots set status = 'rejected', status_changed_at = now(), status_changed_by = auth.uid()
    where id in (select lot_id from public.non_po_receipt_lines where receipt_id = target_receipt_id);
  end if;
  -- ซื้อเงินสดด่วน: อนุมัติแล้วต้นทุนต่อหน่วยเป็น "ราคาซื้อล่าสุด" ของสาร (คำตอบ PR #10 ข้อ 2 แบบ ข)
  if approve and saved_receipt.reason_code = 'cash_purchase' then
    insert into public.material_prices (material_id, supplier_id, price_type, unit_price, effective_from, notes)
    select line.material_id, saved_receipt.supplier_id, 'last_purchase', cost.unit_cost,
           (now() at time zone 'Asia/Bangkok')::date, 'จาก ' || saved_receipt.document_number || ' (ซื้อเงินสด)'
    from public.non_po_receipt_lines as line
    join public.lot_unit_costs as cost on cost.lot_id = line.lot_id
    where line.receipt_id = target_receipt_id;
  end if;
  update public.non_po_receipts
  set status = case when approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(device), ''), 300), decision_note = clean_note
  where id = target_receipt_id
  returning * into saved_receipt;
  return saved_receipt;
end;
$$;

-- ---------------------------------------------------------------------
-- ไฟล์ผู้ติดต่อ FlowAccount: ใช้ชื่อจดทะเบียน (ถ้ามี) แทนชื่อที่ใช้ในโรงงาน
-- ---------------------------------------------------------------------
create or replace function public.flowaccount_contact_rows()
returns table (
  contact_kind text,
  contact_id uuid,
  linked_supplier_id uuid,
  contact_code text,
  business_name text,
  contact_type text,
  business_type text,
  tax_id text,
  branch_name text,
  branch_code text,
  billing_address text,
  postal_code text,
  shipping_address text,
  office_phone text,
  fax text,
  website text,
  contact_person text,
  email text,
  mobile_phone text,
  credit_days integer,
  bank_name text,
  bank_account_name text,
  bank_account_number text,
  bank_branch_code text,
  bank_branch_name text,
  bank_account_type text,
  note text,
  is_active boolean,
  last_exported_at timestamptz,
  last_snapshot jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.can_see_billing() then
    raise exception 'เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
  return query
  with contacts as (
    select 'customer'::text as kind, customer.id, linked.id as linked_id, customer.contact_code, coalesce(customer.legal_name, customer.name) as name,
           case when linked.id is null then 'ลูกค้า' else 'ผู้จำหน่ายและลูกค้า' end as type_text,
           customer.business_type, customer.tax_id, customer.branch_name, customer.branch_code,
           coalesce(nullif(btrim(customer.billing_address), ''), customer.address) as billing,
           customer.postal_code, customer.address as shipping, customer.phone, customer.fax, customer.website,
           customer.contact_name, customer.email, customer.mobile_phone,
           coalesce(terms.credit_days, linked.payment_terms_days) as credit,
           coalesce(customer.bank_name, linked.bank_name) as bank,
           case when customer.bank_name is not null then customer.bank_account_name else linked.bank_account_name end as account_name,
           case when customer.bank_name is not null then customer.bank_account_number else linked.bank_account_number end as account_number,
           case when customer.bank_name is not null then customer.bank_branch_code else linked.bank_branch_code end as bank_branch_code,
           case when customer.bank_name is not null then customer.bank_branch_name else linked.bank_branch_name end as bank_branch_name,
           case when customer.bank_name is not null then customer.bank_account_type else linked.bank_account_type end as account_type,
           customer.notes, customer.is_active
    from public.customers as customer
    left join public.customer_finance_terms as terms on terms.customer_id = customer.id
    left join public.suppliers as linked on linked.same_as_customer_id = customer.id
    union all
    select 'supplier', supplier.id, null, supplier.contact_code, coalesce(supplier.legal_name, supplier.name), 'ผู้จำหน่าย',
           supplier.business_type, supplier.tax_id, supplier.branch_name, supplier.branch_code,
           coalesce(nullif(btrim(supplier.billing_address), ''), supplier.address), supplier.postal_code, supplier.address,
           supplier.phone, supplier.fax, supplier.website, supplier.contact_name, supplier.email, supplier.mobile_phone,
           supplier.payment_terms_days, supplier.bank_name, supplier.bank_account_name, supplier.bank_account_number,
           supplier.bank_branch_code, supplier.bank_branch_name, supplier.bank_account_type, supplier.notes, supplier.is_active
    from public.suppliers as supplier
    where supplier.same_as_customer_id is null
  )
  select contacts.kind, contacts.id, contacts.linked_id, contacts.contact_code, contacts.name, contacts.type_text,
         case when contacts.business_type = 'individual' then 'บุคคลธรรมดา' else 'นิติบุคคล' end,
         contacts.tax_id, contacts.branch_name, contacts.branch_code, contacts.billing, contacts.postal_code, contacts.shipping,
         contacts.phone, contacts.fax, contacts.website, contacts.contact_name, contacts.email, contacts.mobile_phone,
         contacts.credit, contacts.bank, contacts.account_name, contacts.account_number, contacts.bank_branch_code,
         contacts.bank_branch_name, contacts.account_type, contacts.notes, contacts.is_active,
         last_export.created_at, last_export.row_snapshot
  from contacts
  left join lateral (
    select item.created_at, item.row_snapshot from public.flowaccount_contact_exports as item
    where item.contact_kind = contacts.kind and item.contact_id = contacts.id
    order by item.created_at desc limit 1
  ) as last_export on true
  order by contacts.contact_code;
end;
$$;

-- ---------------------------------------------------------------------
-- แก้: ราคาล่าสุดใช้ "วันที่ไทย" (เดิม current_date = วันที่ UTC → 00:00-07:00 เวลาไทย ราคาที่บันทึกวันนั้นยังไม่ถูกใช้)
--   ตัวอย่าง: อนุมัติ PO 00:30 น. (ไทย) ราคาลงวันที่ 3 ธ.ค. แต่ฐานข้อมูลยังเป็น 2 ธ.ค. → เดิมไม่เห็นราคาใหม่
-- ---------------------------------------------------------------------
create or replace view public.v_material_latest_prices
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
where price.effective_from <= (now() at time zone 'Asia/Bangkok')::date
  and public.can_see_costs()
order by price.material_id, price.price_type, price.effective_from desc, price.created_at desc;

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
  ('202612171000', 'initial_data_import')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612171000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
