-- =====================================================================
-- ถอยกลับ Migration 41 (ชุด 28): ตำแหน่งผู้พัฒนาระบบ (อ่านอย่างเดียว)
-- ผลกระทบ:
--   - พนักงานตำแหน่ง "ผู้พัฒนาระบบ" → ไม่มีตำแหน่ง (เข้าระบบได้แต่ไม่เห็นข้อมูล) + ปิดสิทธิ์สลับ — บัญชีผู้ใช้ไม่หาย
--     (ปลอดภัยกว่าให้ตำแหน่งอื่น เพราะตัวกันอ่านอย่างเดียวหายไปด้วย)
--   - สลับมุมมองกลับเป็นผู้บริหารเท่านั้น (ชุด 21)
--   - ประวัติ "ถูกปฏิเสธการเขียน" (read_only_denials) ถูกลบ — สำเนายังอยู่ใน audit_log
-- =====================================================================

-- พนักงานผู้พัฒนาระบบ → ไม่มีตำแหน่ง (ต้องทำก่อน constraint/ตัวกันจะหาย)
update public.profiles
set position_code = null, can_switch_role = false, view_as_position = null
where position_code = 'developer';
select set_config('erp.view_as_change', 'on', true);
update public.profiles set view_as_position = null where view_as_position = 'developer';
select set_config('erp.view_as_change', 'off', true);

-- audit log / ไฟล์เก็บถาวร
drop policy if exists audit_log_hide_secrets_from_developer on public.audit_log;
drop policy if exists audit_log_archives_read_only on public.audit_log_archives;
drop function if exists public.secret_audit_tables();

-- รายงาน 2 ตัว: ลบบรรทัดตรวจที่เติมไว้
do $$
declare
  target regprocedure;
  definition text;
begin
  foreach target in array array['public.finance_sku_margins(date, date)'::regprocedure,
                                'public.opening_balance_report(date)'::regprocedure]
  loop
    definition := pg_get_functiondef(target);
    if position('assert_not_read_only_secret_report' in definition) > 0 then
      definition := replace(definition,
        E'  perform public.assert_not_read_only_secret_report(); -- ชุด 28\n', '');
      execute definition;
    end if;
  end loop;
end;
$$;
drop function if exists public.assert_not_read_only_secret_report();

-- ความลับสูตร: กลับตัวตรวจเดิม (ชุด 1 / ชุด 25)
create or replace function public.can_see_material_names()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'factory_manager')
$$;

create or replace function public.can_see_formula_percentages()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd')
$$;

create or replace function public.can_see_costs()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing')
$$;

create or replace function public.can_see_rd()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd')
$$;

-- สลับมุมมอง: กลับแบบชุด 21 (ผู้บริหารเท่านั้น)
create or replace function public.guard_view_as_position()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.position_code is distinct from 'executive' then
    new.can_switch_role := false;
  end if;
  if not new.can_switch_role then
    new.view_as_position := null;
  elsif new.view_as_position is distinct from old.view_as_position
        and coalesce(current_setting('erp.view_as_change', true), '') <> 'on' then
    raise exception 'เปลี่ยนมุมมองตำแหน่งผ่านเมนู "ดูในฐานะ…" เท่านั้น' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;

alter table public.profiles drop constraint profiles_switch_role_executive_only;
alter table public.profiles
  add constraint profiles_switch_role_executive_only
  check (not can_switch_role or position_code = 'executive');
comment on column public.profiles.can_switch_role is 'สลับมุมมองตำแหน่งได้ — เฉพาะบัญชีผู้บริหาร (คำตอบ PR #26 ข้อ 1)';

create or replace function public.set_view_as_position(target_position text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile_row public.profiles%rowtype;
  wanted text := nullif(btrim(coalesce(target_position, '')), '');
begin
  select * into profile_row from public.profiles where id = auth.uid() and is_active;
  if profile_row.id is null or profile_row.position_code is distinct from 'executive' then
    raise exception 'สลับมุมมองตำแหน่งได้เฉพาะบัญชีผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  if not profile_row.can_switch_role then
    raise exception 'บัญชีนี้ยังไม่ได้เปิดสิทธิ์สลับมุมมอง (ตั้งค่า → ผู้ใช้และตำแหน่ง)' using errcode = 'insufficient_privilege';
  end if;
  if wanted = profile_row.position_code then
    wanted := null;
  end if;
  if wanted is not null and not exists (select 1 from public.positions where code = wanted) then
    raise exception 'ไม่พบตำแหน่ง %', wanted using errcode = 'invalid_parameter_value';
  end if;
  perform set_config('erp.view_as_change', 'on', true);
  update public.profiles set view_as_position = wanted where id = profile_row.id;
  perform set_config('erp.view_as_change', 'off', true);
  return coalesce(wanted, profile_row.position_code);
end;
$$;

-- Storage
do $$
begin
  if to_regclass('storage.objects') is not null then
    execute 'drop policy if exists storage_read_only_insert on storage.objects';
    execute 'drop policy if exists storage_read_only_update on storage.objects';
    execute 'drop policy if exists storage_read_only_delete on storage.objects';
    execute 'drop policy if exists storage_read_only_select on storage.objects';
  end if;
end;
$$;

-- ตัวกันทุกตาราง (policy + trigger ที่ชื่อลงท้าย _read_only_*)
do $$
declare
  policy_record record;
  trigger_record record;
begin
  for policy_record in
    select tablename, policyname from pg_policies
    where schemaname = 'public' and policyname ~ '_read_only_(insert|update|delete)$'
  loop
    execute format('drop policy %I on public.%I', policy_record.policyname, policy_record.tablename);
  end loop;
  for trigger_record in
    select class_row.relname, trigger_row.tgname
    from pg_trigger as trigger_row
    join pg_class as class_row on class_row.oid = trigger_row.tgrelid
    join pg_namespace as namespace_row on namespace_row.oid = class_row.relnamespace
    join pg_proc as proc_row on proc_row.oid = trigger_row.tgfoid
    where namespace_row.nspname = 'public' and proc_row.proname = 'guard_read_only_write'
  loop
    execute format('drop trigger %I on public.%I', trigger_record.tgname, trigger_record.relname);
  end loop;
end;
$$;

drop function if exists public.log_read_only_denial(text, text);
drop table if exists public.read_only_denials;
drop function if exists public.add_read_only_guard(text);
drop function if exists public.guard_read_only_write();
drop function if exists public.read_only_message();
drop function if exists public.is_read_only_user();

-- ตำแหน่ง
delete from public.positions where code = 'developer';
