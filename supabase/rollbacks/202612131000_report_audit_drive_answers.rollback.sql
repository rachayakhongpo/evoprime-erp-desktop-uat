-- ถอย migration 32: คำตอบ PR #24 (Google Drive Gmail · ส่งตรงเวลาตามวันออกรถ · เกณฑ์ใช้สาร · อายุเก็บ audit)
-- คำเตือน: รายการไฟล์เก็บถาวร audit และอายุเก็บหาย (ไฟล์ใน Storage audit-archives ยังอยู่ · แถว audit ที่ลบไปแล้วไม่กลับมา
--          ต้องเปิดจากไฟล์เก็บถาวร) · โฟลเดอร์ Drive ที่จำไว้หาย (ไฟล์ใน Drive ยังอยู่)
begin;
drop function if exists public.purge_audit_month(date);
drop function if exists public.audit_archive_candidates(timestamptz);
do $$
begin
  if to_regclass('storage.buckets') is not null then
    drop policy if exists audit_archives_select on storage.objects;
  end if;
end;
$$;
drop table if exists public.audit_log_archives;
drop table if exists public.system_settings;
-- ฟังก์ชันป้องกันแบบเดิม (ชุด 18: ห้ามลบทุกกรณี)
create or replace function public.protect_audit_log()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'ประวัติการแก้ไข (audit log) เก็บถาวร แก้/ลบไม่ได้' using errcode = 'insufficient_privilege';
end;
$$;
drop function if exists public.report_deliveries(date, date);
-- รายงานส่งตรงเวลาแบบเดิม (ชุด 18: วันส่งถึง)
create function public.report_deliveries(period_start date, period_end date)
returns table (
  delivery_note_id uuid, document_number text, customer_id uuid, customer_name text, customer_po_number text,
  promised_date date, delivered_date date, late_days integer
)
language sql
stable
set search_path = ''
as $$
  select note.id, note.document_number, customer.id, customer.name, customer_po.document_number,
         coalesce(customer_po.requested_delivery_date, note.planned_ship_date),
         (note.delivered_at at time zone 'Asia/Bangkok')::date,
         greatest((note.delivered_at at time zone 'Asia/Bangkok')::date
                  - coalesce(customer_po.requested_delivery_date, note.planned_ship_date), 0)
  from public.delivery_notes as note
  join public.customers as customer on customer.id = note.customer_id
  left join public.customer_purchase_orders as customer_po on customer_po.id = note.customer_po_id
  where note.status = 'delivered' and note.delivered_at is not null
    and (note.delivered_at at time zone 'Asia/Bangkok')::date between period_start and period_end
  order by note.delivered_at
$$;
revoke all on function public.report_deliveries(date, date) from public, anon;
grant execute on function public.report_deliveries(date, date) to authenticated;
alter table public.inventory_settings drop column if exists usage_variance_alert_percent;
alter table public.accounting_settings drop column if exists drive_root_folder_url;
alter table public.accounting_settings drop column if exists drive_root_folder_id;
delete from supabase_migrations.schema_migrations where version = '202612131000';
commit;
