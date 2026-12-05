-- ถอย migration 30: ค้นหากลาง · แท็ก · ย้อนรอย Lot (เฟส 4 PR #23) + ข้อความ LINE 100 ตัวอักษร + ผู้จัดการอ่านประวัติ LINE
-- คำเตือน: แท็กที่ผู้ใช้ตั้งไว้ทั้งหมดหาย · ข้อความ LINE กลับไปตัดที่ 300 ตัวอักษร
begin;
drop function if exists public.trace_lot(uuid);
drop function if exists public.global_search(text);
drop function if exists public.describe_entity(text, uuid);
drop view if exists public.v_tag_counts;
drop table if exists public.document_tags;
drop function if exists public.can_see_entity(text, uuid);
drop function if exists public.entity_table(text);
drop policy if exists line_groups_select_manager on public.line_groups;
drop policy if exists notification_rules_select_manager on public.notification_rules;
drop policy if exists notification_deliveries_select_manager on public.notification_deliveries;
drop policy if exists notifications_select_manager on public.notifications;
-- ฟังก์ชันเดิมจากชุด 16 (ตัด 300 ตัวอักษร)
create or replace function public.enqueue_notification(event_type text, document_number text default null, link text default null,
                                            message text default null)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  rule public.notification_rules;
  clean_message text := left(public.mask_secret_text(nullif(btrim(message), '')), 300);
  clean_document text := left(nullif(btrim(document_number), ''), 60);
  clean_link text := nullif(btrim(link), '');
  saved_id uuid;
begin
  if not public.is_active_staff() then
    raise exception 'เฉพาะพนักงานที่ใช้งานได้' using errcode = 'insufficient_privilege';
  end if;
  select * into rule from public.notification_rules where notification_rules.event_type = enqueue_notification.event_type;
  if rule.event_type is null or rule.kind <> 'instant' then
    raise exception 'ไม่รู้จักเหตุการณ์แจ้งเตือน %', enqueue_notification.event_type using errcode = 'check_violation';
  end if;
  if clean_link is not null and clean_link !~ '^#/' then
    raise exception 'ลิงก์ต้องเป็นลิงก์ในระบบ (#/...)' using errcode = 'check_violation';
  end if;
  if not rule.is_enabled then
    return null;
  end if;
  insert into public.notifications (event_type, document_number, link, message, dedupe_key, created_by)
  values (rule.event_type, clean_document, clean_link, clean_message,
          rule.event_type || ':' || coalesce(clean_document, '') || ':' || md5(coalesce(clean_message, '') || coalesce(clean_link, ''))
            || ':' || to_char(now() at time zone 'Asia/Bangkok', 'YYYY-MM-DD'),
          auth.uid())
  on conflict (dedupe_key) do nothing
  returning id into saved_id;
  return saved_id;
end;
$$;
delete from supabase_migrations.schema_migrations where version = '202612111000';
commit;
