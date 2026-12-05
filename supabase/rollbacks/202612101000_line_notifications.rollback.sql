-- ถอย migration 29: LINE แจ้งเตือนจริง (เฟส 4 PR #22)
-- คำเตือน: Group ID ที่ตั้งไว้ การเปิด/ปิดเหตุการณ์ และประวัติการส่ง LINE ทั้งหมดหาย
--          (secrets ของ Edge Function และตารางเวลา cron ใน Supabase Dashboard ต้องลบเองถ้าไม่ใช้แล้ว)
begin;
drop view if exists public.v_notification_rules;
drop view if exists public.v_notifications;
drop function if exists public.retry_notification(uuid);
drop function if exists public.enqueue_daily_summary(date);
drop function if exists public.preview_line_daily_summary();
drop function if exists public.line_daily_summary(date);
drop function if exists public.line_daily_sections(date);
drop function if exists public.enqueue_notification(text, text, text, text);
drop function if exists public.mask_secret_text(text);
drop table if exists public.notification_deliveries;
drop table if exists public.notifications;
drop table if exists public.notification_rule_groups;
drop table if exists public.notification_rules;
drop table if exists public.line_group_candidates;
drop table if exists public.line_groups;
delete from supabase_migrations.schema_migrations where version = '202612101000';
commit;
