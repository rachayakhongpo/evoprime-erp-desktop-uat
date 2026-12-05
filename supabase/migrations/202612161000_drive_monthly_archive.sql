-- =====================================================================
-- Migration 35 (ชุด 22): เก็บถาวรรายเดือนเข้า Google Drive ทั้งหมด (คำตอบ PR #27: "เก็บทั้งหมด" · "ไม่แชร์")
--   โฟลเดอร์ "ERP Evoprime – เก็บถาวร" (Gmail บริษัท · ไม่แชร์ใคร) — Edge Function drive-sync (action monthly) ทำทุกวัน:
--     backup/        สำรองข้อมูลทั้งระบบ (Excel 1 ชีตต่อตาราง) เดือนละ 1 ไฟล์
--     reports/       รายงานรายเดือน (ผลิต · ของเสีย · ส่งตรงเวลา · สต็อกเคลื่อนไหว · ใช้สารจริง · QC · ตัวเลข Dashboard)
--     bom-formulas/  สูตร/BOM ทุกเวอร์ชัน (ชื่อสารจริง + % สูตร — ความลับ 11.2 → เก็บเฉพาะโฟลเดอร์ที่ไม่แชร์)
--     attachments/   สำเนารูป/ไฟล์แนบจาก Storage (ทีละชุด ไม่ให้ฟังก์ชันหมดเวลา)
--     audit-log/     (ชุด 21)
--   ตารางติดตาม: drive_archive_files (ไฟล์รายเดือน) · drive_archive_attachments (ไฟล์แนบ) — ผู้บริหารอ่าน · ระบบเขียน
--   ฟังก์ชันระบบ (service role เท่านั้น): drive_backup_tables · drive_backup_rows · drive_attachment_candidates
-- ถอยกลับ: supabase/rollbacks/202612161000_drive_monthly_archive.rollback.sql
-- =====================================================================

create table public.drive_archive_files (
  id uuid primary key default gen_random_uuid(),
  period_month date not null check (extract(day from period_month) = 1),
  kind text not null check (kind in ('backup', 'reports', 'bom_formulas')),
  file_name text,
  row_count integer check (row_count >= 0),
  drive_file_id text,
  drive_file_url text,
  uploaded_at timestamptz,
  error text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (period_month, kind)
);
comment on table public.drive_archive_files is 'ไฟล์เก็บถาวรรายเดือนใน Google Drive (สำรองข้อมูล · รายงาน · สูตร/BOM) — ระบบเขียน ผู้บริหารอ่าน';

create table public.drive_archive_attachments (
  id uuid primary key default gen_random_uuid(),
  bucket_id text not null,
  object_name text not null,
  object_created_at timestamptz,
  drive_file_id text,
  drive_file_url text,
  uploaded_at timestamptz,
  attempts integer not null default 0,
  error text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid,
  unique (bucket_id, object_name)
);
comment on table public.drive_archive_attachments is 'สำเนาไฟล์แนบ (Storage) ใน Google Drive › เก็บถาวร › attachments — ระบบเขียน ผู้บริหารอ่าน';

create trigger drive_archive_files_set_audit_columns before insert or update on public.drive_archive_files
  for each row execute function public.set_audit_columns();
create trigger drive_archive_attachments_set_audit_columns before insert or update on public.drive_archive_attachments
  for each row execute function public.set_audit_columns();
create trigger drive_archive_files_write_audit_log after insert or update or delete on public.drive_archive_files
  for each row execute function public.write_audit_log();
create trigger drive_archive_attachments_write_audit_log after insert or update or delete on public.drive_archive_attachments
  for each row execute function public.write_audit_log();

alter table public.drive_archive_files enable row level security;
alter table public.drive_archive_attachments enable row level security;
create policy drive_archive_files_select on public.drive_archive_files
  for select to authenticated using (public.has_position('executive'));
create policy drive_archive_attachments_select on public.drive_archive_attachments
  for select to authenticated using (public.has_position('executive'));
revoke insert, update, delete on public.drive_archive_files, public.drive_archive_attachments from anon, authenticated;

-- สรุปสำหรับหน้าเว็บ: ไฟล์แนบขึ้น Drive แล้ว/ล้ม ต่อเดือน
create view public.v_drive_archive_attachment_summary
with (security_invoker = true)
as
select date_trunc('month', coalesce(object_created_at, created_at))::date as month,
       count(*) filter (where drive_file_id is not null) as uploaded_count,
       count(*) filter (where drive_file_id is null) as failed_count,
       max(uploaded_at) as last_uploaded_at
from public.drive_archive_attachments
group by 1;

-- ---------------------------------------------------------------------
-- ฟังก์ชันระบบ (service role — Edge Function เท่านั้น)
-- ---------------------------------------------------------------------
-- ตารางที่สำรอง = ทุกตารางใน public ยกเว้น audit_log (เก็บถาวรแยกใน audit-log/) และตารางสถานะสำเนาเอง
create function public.drive_backup_tables()
returns setof text
language sql
stable
security definer
set search_path = ''
as $$
  select table_row.table_name::text
  from information_schema.tables as table_row
  where table_row.table_schema = 'public' and table_row.table_type = 'BASE TABLE'
    and table_row.table_name not in ('audit_log', 'drive_archive_attachments')
  order by table_row.table_name
$$;

-- อ่านแถวของตารางทีละหน้า (เรียงตามคอลัมน์แรก = id) เป็น jsonb array
--   ตัวอย่าง: drive_backup_rows('customers', 0, 1000) → [{"id": …, "name": …}, …]
create function public.drive_backup_rows(target_table text, row_offset integer, row_limit integer)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  result jsonb;
begin
  if not exists (select 1 from public.drive_backup_tables() as name where name = target_table) then
    raise exception 'ไม่ใช่ตารางที่สำรองได้: %', target_table using errcode = 'invalid_parameter_value';
  end if;
  execute format(
    'select coalesce(jsonb_agg(to_jsonb(page_row)), ''[]''::jsonb) from (select * from public.%I order by 1 offset %s limit %s) as page_row',
    target_table, greatest(row_offset, 0), least(greatest(row_limit, 1), 5000))
  into result;
  return result;
end;
$$;

-- ไฟล์แนบที่ยังไม่ขึ้น Drive (ไม่รวม bucket ที่มีปลายทางเองแล้ว: audit-archives, accounting-exports)
--   ล้มเกิน 5 ครั้ง = ข้าม (ดูสาเหตุในหน้า audit)
create function public.drive_attachment_candidates(max_rows integer)
returns table (bucket_id text, object_name text, object_created_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  has_created_at boolean;
begin
  if to_regclass('storage.objects') is null then
    return;
  end if;
  select exists (select 1 from information_schema.columns
                 where table_schema = 'storage' and table_name = 'objects' and column_name = 'created_at')
    into has_created_at;
  return query execute format(
    'select object_row.bucket_id::text, object_row.name::text, %s
     from storage.objects as object_row
     where object_row.bucket_id not in (''audit-archives'', ''accounting-exports'')
       and object_row.name not like ''%%.emptyFolderPlaceholder''
       and not exists (select 1 from public.drive_archive_attachments as copy
                       where copy.bucket_id = object_row.bucket_id and copy.object_name = object_row.name
                         and (copy.drive_file_id is not null or copy.attempts >= 5))
     order by 3 nulls last, 2
     limit %s',
    case when has_created_at then 'object_row.created_at' else 'null::timestamptz' end,
    least(greatest(max_rows, 1), 200));
end;
$$;

revoke all on function public.drive_backup_tables() from public, anon, authenticated;
revoke all on function public.drive_backup_rows(text, integer, integer) from public, anon, authenticated;
revoke all on function public.drive_attachment_candidates(integer) from public, anon, authenticated;
grant execute on function public.drive_backup_tables(), public.drive_backup_rows(text, integer, integer),
  public.drive_attachment_candidates(integer) to service_role;
grant select on public.drive_archive_files, public.drive_archive_attachments to service_role;
grant insert, update on public.drive_archive_files, public.drive_archive_attachments to service_role;

-- ไฟล์รายงานรายเดือน: drive-sync (service role) เรียกรายงาน/ตัวเลข Dashboard เดิม (อ่านอย่างเดียว)
grant execute on function public.report_production_batches(date, date), public.report_waste(date, date),
  public.report_deliveries(date, date), public.report_material_usage(date, date), public.report_qc_failures(date, date),
  public.dashboard_overview(date, date), public.dashboard_planning(date, date), public.dashboard_purchasing(date, date),
  public.dashboard_warehouse(date, date), public.dashboard_qc(date, date), public.dashboard_production(date, date),
  public.dashboard_packing(date, date), public.dashboard_finance(date, date), public.dashboard_rd(date, date)
  to service_role;
grant select on public.v_stock_movement_report, public.v_bom_items to service_role;
