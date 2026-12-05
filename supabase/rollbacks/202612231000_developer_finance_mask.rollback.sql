-- =====================================================================
-- ถอยกลับ Migration 42 (ชุด 29): ผู้พัฒนาระบบไม่เห็นราคาขาย/ยอดเงิน/การเงิน
-- ผลกระทบ: ผู้พัฒนาระบบที่สลับดูในฐานะผู้บริหาร/บัญชี กลับมาเห็นยอดเงิน/ใบแจ้งหนี้/ค่าใช้จ่าย (แบบชุด 28)
--          ความลับสูตร (ชื่อสารจริง % สูตร ต้นทุน R&D) ยังปิดตามชุด 28
-- =====================================================================

drop policy if exists notifications_hide_finance_from_developer on public.notifications;
drop policy if exists notification_deliveries_hide_finance_from_developer on public.notification_deliveries;
drop function if exists public.is_finance_notification(text);

-- quotation_sku_prices: ลบบรรทัดตรวจที่เติมไว้
do $$
declare
  definition text := pg_get_functiondef('public.quotation_sku_prices()'::regprocedure);
begin
  if position('assert_not_read_only_finance' in definition) > 0 then
    execute replace(definition, E'  perform public.assert_not_read_only_finance(); -- ชุด 29\n', '');
  end if;
end;
$$;
drop function if exists public.assert_not_read_only_finance();

-- audit log: กลับเป็นตารางลับสูตรเท่านั้น (ชุด 28)
create or replace function public.secret_audit_tables()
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

-- ตัวตรวจการเงิน: กลับแบบชุด 27 / ชุด 14
create or replace function public.can_see_billing()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive', 'finance', 'chief_accountant')
$$;

create or replace function public.can_see_sales_and_finance()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.has_position('executive')
$$;

create or replace function public.can_see_expense(target_source text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.can_see_billing() or (target_source = 'manual' and public.has_position('factory_manager'))
$$;
