-- =====================================================================
-- MIGRATIONS-28 — ชุดที่ 28: ตำแหน่งผู้พัฒนาระบบ (ดูได้ทุกหน้า สลับ "ดูในฐานะ…" ได้ทุกตำแหน่ง · แก้ไขไม่ได้ทุกกรณี · ชื่อสารจริง/% สูตร/ต้นทุน ยังปิด)
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql → MIGRATIONS-13-flowaccount-master-data.sql → MIGRATIONS-14-expenses-payables.sql → MIGRATIONS-15-finance-reports-month-close.sql → MIGRATIONS-16-line-notifications.sql → MIGRATIONS-17-search-tags-trace.sql → MIGRATIONS-18-reports-audit-drive.sql → MIGRATIONS-19-report-audit-drive-answers.sql → MIGRATIONS-20-role-switch-dashboards.sql → MIGRATIONS-21-executive-switch-drive-archive.sql → MIGRATIONS-22-drive-monthly-archive.sql → MIGRATIONS-23-initial-data-import.sql → MIGRATIONS-24-quotations-mg-units.sql → MIGRATIONS-25-rd-projects.sql → MIGRATIONS-26-invoices-receipts.sql → MIGRATIONS-27-accounting-levels.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ผู้บริหาร: ตั้งค่า → ผู้ใช้ ตั้งตำแหน่ง "ผู้พัฒนาระบบ" ให้บัญชีผู้ดูแลระบบ · deploy Edge Functions invite-employee, drive-sync, audit-archive, line-notify ใหม่
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612221000_developer_readonly.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000', '202612071000', '202612081000', '202612091000', '202612101000', '202612111000', '202612121000', '202612131000', '202612141000', '202612151000', '202612161000', '202612171000', '202612181000', '202612191000', '202612201000', '202612211000')) <> 40 then
    raise exception 'ต้องรัน MIGRATIONS-27-accounting-levels.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612221000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612221000_developer_readonly.sql
-- #####################################################################

-- =====================================================================
-- Migration 41 (ชุด 28): ตำแหน่ง "ผู้พัฒนาระบบ" (developer) — ดูได้ทุกหน้า แก้ไขไม่ได้ทุกกรณี (PR #36)
--   ก) ตำแหน่งใหม่ 'developer' (ผู้บริหารตั้งให้พนักงานจากหน้า ตั้งค่า › ผู้ใช้ เหมือนตำแหน่งอื่น)
--   ข) สลับมุมมอง "ดูในฐานะ…" ได้ 2 ตำแหน่ง: ผู้บริหาร + ผู้พัฒนาระบบ (ชุด 21 เดิมผู้บริหารเท่านั้น)
--        - ผู้พัฒนาระบบเปิดสิทธิ์สลับอัตโนมัติ และสลับเป็นตำแหน่งใดก็ได้ รวมถึงผู้บริหาร
--   ค) อ่านอย่างเดียว บังคับที่ฐานข้อมูล — ตรวจจาก "ตำแหน่งจริง" (profiles.position_code) ไม่ใช่มุมมองที่สลับ
--        - public.is_read_only_user() = ตัวตรวจกลางตัวเดียว
--        - ทุกตาราง public.*: policy แบบ restrictive ปฏิเสธ insert/update/delete
--        - ทุกตาราง public.*: trigger ระดับคำสั่ง (before statement) ปฏิเสธการเขียน
--            → ครอบคลุม RPC แบบ security definer ทุกตัว (อนุมัติ รับเข้า ปิด batch ปิดเดือน ส่ง LINE ฯลฯ)
--              เพราะ RPC พวกนั้นข้าม RLS แต่ trigger ยังทำงาน และ auth.uid() ยังเป็นผู้เรียกจริง
--            → ข้อความ: "ตำแหน่งผู้พัฒนาระบบเป็นแบบอ่านอย่างเดียว — แก้ไขข้อมูลไม่ได้"
--        - ยกเว้นอย่างเดียว: set_view_as_position() (สลับมุมมอง) และ log_read_only_denial() (จดว่าถูกปฏิเสธ)
--          · เปลี่ยนรหัสผ่านตัวเองอยู่ที่ auth.users ของ Supabase (ไม่ใช่ public) จึงไม่โดนกัน
--        - Storage: อัปโหลด/แก้/ลบไฟล์ไม่ได้ · อ่านได้เฉพาะรูปแนบงาน (bucket erp-attachments)
--        - ตารางใหม่ในอนาคต: เรียก public.add_read_only_guard('ชื่อตาราง') ใน migration
--          (เทสต์ 99zzz ตรวจว่าทุกตารางมีตัวกันครบ — ลืมเมื่อไรเทสต์ล้ม)
--   ง) ความลับสูตรยังถูกปิดบังแม้สลับเป็นผู้บริหาร/R&D/จัดซื้อ (CLAUDE.md ข้อ 3):
--        can_see_material_names / can_see_formula_percentages / can_see_costs / can_see_rd
--        = ตำแหน่งที่สลับมีสิทธิ์ AND ตำแหน่งจริงไม่ใช่ผู้พัฒนาระบบ
--        ตัวอย่าง: ผู้พัฒนาระบบดูในฐานะผู้บริหาร → เห็นใบสั่งผลิต/ลูกค้า/การเงิน แต่สาร M-0001 ไม่มีชื่อจริง ไม่มี % ไม่มีต้นทุน
--        + รายงาน 2 ตัวที่ดึงต้นทุน/ชื่อจริงตรง ๆ (finance_sku_margins, opening_balance_report) ปฏิเสธผู้พัฒนาระบบ
--        + audit log: ซ่อนแถวของตารางลับ (ค่าเก่า/ใหม่มีชื่อจริง/สูตร/ราคาซื้อ) · ไฟล์เก็บถาวร audit ไม่เห็น
--   จ) audit: การสลับมุมมองบันทึกใน audit_log อยู่แล้ว (แถว profiles · changed_by = คนจริง · acting_as_position = X)
--        + ตารางใหม่ read_only_denials จดทุกครั้งที่ระบบปฏิเสธการเขียนของผู้พัฒนาระบบ (ผ่าน audit_log ด้วย)
-- ถอยกลับ: supabase/rollbacks/202612221000_developer_readonly.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- ก) ตำแหน่ง
-- ---------------------------------------------------------------------
insert into public.positions (code, name_th, sort_order) values ('developer', 'ผู้พัฒนาระบบ', 13)
on conflict (code) do nothing;

-- ---------------------------------------------------------------------
-- ค) ตัวตรวจกลาง: ผู้ใช้คนนี้อ่านอย่างเดียวไหม (ดูตำแหน่งจริง ไม่ใช่มุมมองที่สลับ)
--    ตัวอย่าง: สมชาย ตำแหน่งจริง developer สลับดูในฐานะผู้บริหาร → true (ยังอ่านอย่างเดียว)
--              นภา ผู้บริหาร สลับดูในฐานะคลัง → false
-- ---------------------------------------------------------------------
create function public.is_read_only_user()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.real_position_code() = 'developer', false)
$$;
comment on function public.is_read_only_user() is
  'ตำแหน่งจริงเป็นผู้พัฒนาระบบ (อ่านอย่างเดียว) — ใช้ใน policy/trigger ทุกตาราง (ชุด 28)';
revoke all on function public.is_read_only_user() from public;
grant execute on function public.is_read_only_user() to anon, authenticated, service_role;

-- ข้อความเดียวกันทุกจุด (หน้าเว็บแสดงข้อความนี้ตรง ๆ)
create function public.read_only_message()
returns text
language sql
immutable
set search_path = ''
as $$
  select 'ตำแหน่งผู้พัฒนาระบบเป็นแบบอ่านอย่างเดียว — แก้ไขข้อมูลไม่ได้'::text
$$;
grant execute on function public.read_only_message() to anon, authenticated, service_role;

-- trigger ระดับคำสั่ง: ปฏิเสธการเขียนทุกทาง (ตรง/ผ่าน RPC) ของผู้พัฒนาระบบ
--   ช่องยกเว้น (ตั้งได้เฉพาะในฟังก์ชันของระบบ — หน้าเว็บตั้งค่า GUC เองไม่ได้):
--     erp.view_as_change = 'on' → profiles + audit_log (สลับมุมมอง ผ่าน set_view_as_position)
--     erp.read_only_log  = 'on' → read_only_denials + audit_log (จดการถูกปฏิเสธ ผ่าน log_read_only_denial)
create function public.guard_read_only_write()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not public.is_read_only_user() then
    return null;
  end if;
  if coalesce(current_setting('erp.view_as_change', true), '') = 'on'
     and tg_table_name in ('profiles', 'audit_log') then
    return null;
  end if;
  if coalesce(current_setting('erp.read_only_log', true), '') = 'on'
     and tg_table_name in ('read_only_denials', 'audit_log') then
    return null;
  end if;
  -- จดลง log ของเซิร์ฟเวอร์ (แถวใน read_only_denials จะหายไปกับ transaction ที่ล้ม — หน้าเว็บจดแยกอีกครั้ง)
  raise log 'read-only denied: user=% table=% op=%', auth.uid(), tg_table_name, tg_op;
  raise exception '%', public.read_only_message()
    using errcode = 'insufficient_privilege', hint = 'read_only_user';
end;
$$;
comment on function public.guard_read_only_write() is 'กันผู้พัฒนาระบบเขียนข้อมูล (ทุกตาราง ทุกทาง) — ชุด 28';
revoke all on function public.guard_read_only_write() from public, anon, authenticated;

-- ใส่ตัวกันให้ 1 ตาราง: policy restrictive 3 คำสั่ง + trigger ระดับคำสั่ง (เรียกซ้ำได้ ไม่สร้างซ้ำ)
--   ตาราง/migration ใหม่ในอนาคต: select public.add_read_only_guard('ชื่อตาราง');
create function public.add_read_only_guard(target_table text)
returns void
language plpgsql
set search_path = ''
as $$
begin
  -- ชื่อ policy/trigger ต้องไม่เกิน 63 ตัวอักษร (PostgreSQL ตัดทิ้งเงียบ ๆ → ตรวจซ้ำไม่เจอ)
  if length(target_table || '_read_only_insert') > 63 then
    raise exception 'ชื่อตาราง % ยาวเกินไปสำหรับตัวกันอ่านอย่างเดียว (ไม่เกิน 46 ตัวอักษร)', target_table;
  end if;
  if not exists (select 1 from pg_policies
                 where schemaname = 'public' and tablename = target_table
                   and policyname = target_table || '_read_only_insert') then
    execute format('create policy %I on public.%I as restrictive for insert to authenticated '
                   'with check (not public.is_read_only_user())',
                   target_table || '_read_only_insert', target_table);
    execute format('create policy %I on public.%I as restrictive for update to authenticated '
                   'using (not public.is_read_only_user()) with check (not public.is_read_only_user())',
                   target_table || '_read_only_update', target_table);
    execute format('create policy %I on public.%I as restrictive for delete to authenticated '
                   'using (not public.is_read_only_user())',
                   target_table || '_read_only_delete', target_table);
  end if;
  if not exists (select 1 from pg_trigger as trigger_row
                 where trigger_row.tgrelid = format('public.%I', target_table)::regclass
                   and trigger_row.tgname = target_table || '_read_only_guard') then
    execute format('create trigger %I before insert or update or delete or truncate on public.%I '
                   'for each statement execute function public.guard_read_only_write()',
                   target_table || '_read_only_guard', target_table);
  end if;
end;
$$;
comment on function public.add_read_only_guard(text) is
  'ใส่ตัวกันอ่านอย่างเดียว (policy + trigger) ให้ตารางใน public — ตารางใหม่ทุกตารางต้องเรียก (ชุด 28)';
revoke all on function public.add_read_only_guard(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- จ) จดการถูกปฏิเสธ (ตรวจย้อนหลังได้) — หน้าเว็บเรียกหลังกดปุ่มบันทึก/อนุมัติ ฯลฯ
--    ตัวอย่างแถว: ผู้ใช้ สมชาย · ดูในฐานะ ผู้บริหาร · action "rpc:approve_purchase_order" · target "#/purchasing/po/…"
-- ---------------------------------------------------------------------
create table public.read_only_denials (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id),
  viewing_as_position text,               -- ตำแหน่งที่สลับดูอยู่ตอนกด (null = ตัวเอง)
  action text not null check (btrim(action) <> '' and length(action) <= 200),   -- เช่น insert:customers · rpc:close_batch
  target text check (length(target) <= 500),  -- หน้าที่กด เช่น #/customers/new
  device text,
  created_at timestamptz not null default now()
);
comment on table public.read_only_denials is 'ทุกครั้งที่ระบบปฏิเสธการเขียนของผู้พัฒนาระบบ (อ่านอย่างเดียว) — ชุด 28';
create index read_only_denials_created_idx on public.read_only_denials (created_at desc);
alter table public.read_only_denials enable row level security;
create policy read_only_denials_select on public.read_only_denials
  for select to authenticated using (public.has_position('executive') or user_id = auth.uid());
revoke all on public.read_only_denials from anon;
-- ประวัติถาวร: เขียนผ่านฟังก์ชันเท่านั้น
revoke insert, update, delete, truncate on public.read_only_denials from authenticated;
create trigger read_only_denials_write_audit_log after insert on public.read_only_denials
  for each row execute function public.write_audit_log();

create function public.log_read_only_denial(denied_action text, denied_target text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile_row public.profiles%rowtype;
begin
  select * into profile_row from public.profiles where id = auth.uid();
  -- จดเฉพาะผู้พัฒนาระบบ (คนอื่นเรียกเฉย ๆ ไม่มีผล)
  if profile_row.id is null or not public.is_read_only_user() then
    return;
  end if;
  -- กันจดถี่เกิน: action เดิมซ้ำภายใน 10 วินาที = ไม่จดซ้ำ
  if exists (select 1 from public.read_only_denials
             where user_id = profile_row.id and action = left(btrim(denied_action), 200)
               and created_at > now() - interval '10 seconds') then
    return;
  end if;
  perform set_config('erp.read_only_log', 'on', true);
  insert into public.read_only_denials (user_id, viewing_as_position, action, target, device)
  values (profile_row.id, profile_row.view_as_position,
          coalesce(nullif(left(btrim(coalesce(denied_action, '')), 200), ''), 'ไม่ระบุ'),
          left(denied_target, 500),
          left(coalesce(current_setting('request.headers', true), '{}')::jsonb ->> 'user-agent', 300));
  perform set_config('erp.read_only_log', 'off', true);
end;
$$;
comment on function public.log_read_only_denial(text, text) is 'จดการเขียนที่ถูกปฏิเสธของผู้พัฒนาระบบ (ชุด 28)';
revoke all on function public.log_read_only_denial(text, text) from public, anon;
grant execute on function public.log_read_only_denial(text, text) to authenticated;

-- ใส่ตัวกันให้ทุกตารางใน public (รวม read_only_denials ที่เพิ่งสร้าง)
do $$
declare
  table_record record;
begin
  for table_record in
    select class_row.relname
    from pg_class as class_row
    join pg_namespace as namespace_row on namespace_row.oid = class_row.relnamespace
    where namespace_row.nspname = 'public' and class_row.relkind in ('r', 'p')
    order by class_row.relname
  loop
    perform public.add_read_only_guard(table_record.relname);
  end loop;
end;
$$;

-- Storage: ผู้พัฒนาระบบอัปโหลด/แก้/ลบไฟล์ไม่ได้ · อ่านได้เฉพาะรูปแนบงาน
--   (ไฟล์ส่งออกบัญชี / ไฟล์นำเข้าเริ่มต้น / ไฟล์เก็บถาวร audit มีชื่อสารจริงหรือต้นทุน → ไม่เห็น)
do $$
begin
  if to_regclass('storage.objects') is not null then
    execute $policy$
      create policy storage_read_only_insert on storage.objects as restrictive for insert to authenticated
        with check (not public.is_read_only_user())
    $policy$;
    execute $policy$
      create policy storage_read_only_update on storage.objects as restrictive for update to authenticated
        using (not public.is_read_only_user()) with check (not public.is_read_only_user())
    $policy$;
    execute $policy$
      create policy storage_read_only_delete on storage.objects as restrictive for delete to authenticated
        using (not public.is_read_only_user())
    $policy$;
    execute $policy$
      create policy storage_read_only_select on storage.objects as restrictive for select to authenticated
        using (not public.is_read_only_user() or bucket_id = 'erp-attachments')
    $policy$;
  end if;
end;
$$;

-- ---------------------------------------------------------------------
-- ข) สลับมุมมอง: ผู้บริหาร + ผู้พัฒนาระบบ
-- ---------------------------------------------------------------------
alter table public.profiles drop constraint profiles_switch_role_executive_only;
alter table public.profiles
  add constraint profiles_switch_role_executive_only
  check (not can_switch_role or position_code in ('executive', 'developer'));
comment on column public.profiles.can_switch_role is
  'สลับมุมมองตำแหน่งได้ — ผู้บริหาร (เปิด/ปิดได้) · ผู้พัฒนาระบบ (เปิดเสมอ อ่านอย่างเดียว) — ชุด 28';

-- ตรวจก่อนบันทึก profiles:
--   ผู้พัฒนาระบบ = เปิดสิทธิ์สลับเสมอ (ไม่มีมุมมองตัวเองที่ใช้งานได้จริง)
--   ตำแหน่งอื่นที่ไม่ใช่ผู้บริหาร = ปิดสิทธิ์สลับ · ปิดสิทธิ์ = ล้างมุมมอง
--   มุมมองเปลี่ยนผ่าน set_view_as_position() เท่านั้น
create or replace function public.guard_view_as_position()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.position_code = 'developer' then
    new.can_switch_role := true;
  elsif new.position_code is distinct from 'executive' then
    new.can_switch_role := false;
  end if;
  if not new.can_switch_role then
    new.view_as_position := null;
  elsif new.position_code is distinct from old.position_code then
    -- เปลี่ยนตำแหน่ง (เช่น ผู้บริหาร → ผู้พัฒนาระบบ) = เริ่มที่มุมมองตัวเองใหม่
    new.view_as_position := null;
  elsif new.view_as_position is distinct from old.view_as_position
        and coalesce(current_setting('erp.view_as_change', true), '') <> 'on' then
    raise exception 'เปลี่ยนมุมมองตำแหน่งผ่านเมนู "ดูในฐานะ…" เท่านั้น' using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$$;

-- สลับมุมมอง: ผู้บริหาร (ต้องเปิดสิทธิ์) หรือผู้พัฒนาระบบ (เปิดเสมอ) · คืนตำแหน่งที่มีผลตอนนี้
--   ตัวอย่าง: ผู้พัฒนาระบบ set_view_as_position('executive') → 'executive' (ยังอ่านอย่างเดียว + ความลับสูตรยังปิด)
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
  if profile_row.id is null or profile_row.position_code is null
     or profile_row.position_code not in ('executive', 'developer') then
    raise exception 'สลับมุมมองตำแหน่งได้เฉพาะบัญชีผู้บริหารหรือผู้พัฒนาระบบ' using errcode = 'insufficient_privilege';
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

-- ---------------------------------------------------------------------
-- ง) ความลับสูตร: ตำแหน่งจริงผู้พัฒนาระบบ = ไม่เห็นเสมอ ไม่ว่าจะสลับเป็นตำแหน่งใด
-- ---------------------------------------------------------------------
create or replace function public.can_see_material_names()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'factory_manager')
     and not public.is_read_only_user()
$$;

create or replace function public.can_see_formula_percentages()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd') and not public.is_read_only_user()
$$;

create or replace function public.can_see_costs()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd', 'purchasing') and not public.is_read_only_user()
$$;

-- R&D (สูตรทดลอง ต้นทุนต่อ kg) = ความลับสูงสุด
create or replace function public.can_see_rd()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'rd') and not public.is_read_only_user()
$$;

-- รายงานที่ดึงต้นทุนจริง/ชื่อสารจริงตรง ๆ (ไม่ผ่านตัวตรวจ can_see_*) → ปฏิเสธผู้พัฒนาระบบ
create function public.assert_not_read_only_secret_report()
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if public.is_read_only_user() then
    raise exception 'รายงานนี้มีต้นทุนจริงหรือชื่อสารจริง — บัญชีผู้พัฒนาระบบดูไม่ได้'
      using errcode = 'insufficient_privilege', hint = 'read_only_user';
  end if;
end;
$$;
revoke all on function public.assert_not_read_only_secret_report() from public, anon;
grant execute on function public.assert_not_read_only_secret_report() to authenticated;

-- เติมบรรทัดตรวจไว้ต้นฟังก์ชันเดิม (ไม่คัดลอกทั้งฟังก์ชัน) · rollback ลบบรรทัดเดียวกันออก
--   finance_sku_margins = ต้นทุนจริง/กำไรต่อ SKU · opening_balance_report = มูลค่าสต็อกตามต้นทุน + ชื่อสารจริง
do $$
declare
  target regprocedure;
  definition text;
begin
  foreach target in array array['public.finance_sku_margins(date, date)'::regprocedure,
                                'public.opening_balance_report(date)'::regprocedure]
  loop
    definition := pg_get_functiondef(target);
    if position('assert_not_read_only_secret_report' in definition) = 0 then
      definition := regexp_replace(definition, E'\r?\nbegin\r?\n',
        E'\nbegin\n  perform public.assert_not_read_only_secret_report(); -- ชุด 28\n');
      execute definition;
    end if;
  end loop;
end;
$$;

-- audit log: ผู้พัฒนาระบบไม่เห็นแถวของตารางลับ (ค่าเก่า/ใหม่มีชื่อจริง สูตร ราคาซื้อ)
--   ตารางลับ = ตารางที่ policy อ่านใช้ can_see_material_names/formula_percentages/costs/rd
--   ตัวอย่าง: material_secrets, bom_item_formula_percentages, material_prices, rd_trials
create function public.secret_audit_tables()
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(distinct policy.tablename::text), '{}')
  from pg_catalog.pg_policies as policy
  where policy.schemaname = 'public' and policy.cmd in ('SELECT', 'ALL')
    and policy.qual ~ 'can_see_(material_names|formula_percentages|costs|rd)\('
$$;
comment on function public.secret_audit_tables() is 'ตารางที่มีข้อมูลลับสูตร (ซ่อนใน audit log จากผู้พัฒนาระบบ) — ชุด 28';
grant execute on function public.secret_audit_tables() to authenticated;

create policy audit_log_hide_secrets_from_developer on public.audit_log as restrictive
  for select to authenticated
  using (not public.is_read_only_user() or table_name not in (select unnest(public.secret_audit_tables())));
create policy audit_log_archives_read_only on public.audit_log_archives as restrictive
  for select to authenticated
  using (not public.is_read_only_user());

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
  ('202612221000', 'developer_readonly')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612221000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
