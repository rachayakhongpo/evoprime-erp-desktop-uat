-- ถอย migration 31: รายงาน · audit log · Google Drive (เฟส 4 PR #24)
-- คำเตือน: คอลัมน์อุปกรณ์/IP ใน audit_log และสถานะอัปโหลด Google Drive หาย · ประวัติ audit แถวเดิมยังอยู่
--          (ไฟล์ใน Google Drive ไม่ถูกลบ)
begin;
drop view if exists public.v_accounting_periods;
alter table public.accounting_period_files drop column if exists drive_file_url;
alter table public.accounting_period_files drop column if exists drive_file_id;
alter table public.accounting_periods drop column if exists drive_error;
alter table public.accounting_periods drop column if exists drive_synced_at;
alter table public.accounting_periods drop column if exists drive_folder_url;
alter table public.accounting_periods drop column if exists drive_folder_id;
create view public.v_accounting_periods
with (security_invoker = true)
as
select
  period.*,
  coalesce(nullif(closer.nickname, ''), closer.full_name) as closed_by_name,
  coalesce(nullif(opener.nickname, ''), opener.full_name) as reopened_by_name
from public.accounting_periods as period
left join public.profiles as closer on closer.id = period.closed_by
left join public.profiles as opener on opener.id = period.reopened_by;
revoke all on public.v_accounting_periods from anon, public;
grant select on public.v_accounting_periods to authenticated;
drop function if exists public.report_qc_failures(date, date);
drop function if exists public.report_material_usage(date, date);
drop view if exists public.v_stock_movement_report;
drop function if exists public.report_deliveries(date, date);
drop function if exists public.report_waste(date, date);
drop function if exists public.report_production_batches(date, date);
drop view if exists public.v_audit_tables;
drop view if exists public.v_audit_log;
do $$
declare
  added record;
begin
  for added in select table_name from public.audit_trigger_additions loop
    execute format('drop trigger if exists %I on public.%I', added.table_name || '_write_audit_log', added.table_name);
  end loop;
end;
$$;
drop table if exists public.audit_trigger_additions;
drop trigger if exists audit_log_protect_truncate on public.audit_log;
drop trigger if exists audit_log_protect_rows on public.audit_log;
drop function if exists public.protect_audit_log();
-- ฟังก์ชันเขียนประวัติแบบเดิม (ชุด 1)
create or replace function public.write_audit_log()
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
drop function if exists public.request_header(text);
drop index if exists public.audit_log_changed_by_idx;
drop index if exists public.audit_log_changed_at_idx;
alter table public.audit_log drop column if exists record_key;
alter table public.audit_log drop column if exists ip_address;
alter table public.audit_log drop column if exists device;
delete from supabase_migrations.schema_migrations where version = '202612121000';
commit;
