-- ถอย migration 1/4: ลบผู้ใช้/ตำแหน่ง/audit_log และฟังก์ชันสิทธิ์
-- คำเตือน: profiles และ audit_log จะหาย (login ใน auth.users ยังอยู่) — ต้องถอย 202611110910 ก่อน
begin;

drop trigger if exists on_auth_user_created on auth.users;
drop function if exists public.create_profile_for_new_user();
drop table if exists public.profiles;
drop table if exists public.positions;
drop table if exists public.audit_log;
drop function if exists public.write_audit_log();
drop function if exists public.set_audit_columns();
drop function if exists public.can_see_sales_and_finance();
drop function if exists public.can_see_costs();
drop function if exists public.can_see_formula_percentages();
drop function if exists public.can_see_material_names();
drop function if exists public.is_active_staff();
drop function if exists public.has_position(text[]);
drop function if exists public.current_position_code();

delete from supabase_migrations.schema_migrations where version = '202611110900';
commit;
