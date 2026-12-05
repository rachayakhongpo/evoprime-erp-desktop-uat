-- ถอย migration 16: เลขเอกสารกลับเป็นปี พ.ศ. + ยกเลิกคำขอส่งออก FG (ส่งออกด้วยมือตรงได้อีกครั้ง)
-- คำเตือน: คำขอส่งออก FG จะหาย (movement ที่อนุมัติไปแล้วยังอยู่) · ตัวนับเลขเอกสารปี ค.ศ. ถูกลบ
--          เอกสารที่ออกเลข ค.ศ. ไปแล้วคงเลขเดิม (เลขแก้ไม่ได้)
begin;
drop view if exists public.v_fg_dispatch_requests;
drop function if exists public.decide_fg_dispatch(uuid, boolean, text, text);
drop function if exists public.request_fg_dispatch(uuid, numeric, text, text, text[], text);
drop table if exists public.fg_dispatch_requests;
grant execute on function public.dispatch_fg(uuid, numeric, text, text, text[], text) to authenticated;

delete from public.attachments
where entity_type in ('fg_dispatch_request', 'non_po_receipt', 'requisition_pick');
alter table public.attachments drop constraint attachments_entity_type_check;
alter table public.attachments add constraint attachments_entity_type_check check (entity_type in (
  'goods_receipt', 'lot', 'qc_inspection', 'stock_movement', 'stock_adjustment', 'fg_stock_count'
));

delete from public.document_number_counters where document_year < 2500;
alter table public.document_number_counters drop constraint document_number_counters_document_year_check;
alter table public.document_number_counters rename column document_year to buddhist_year;
alter table public.document_number_counters add constraint document_number_counters_buddhist_year_check
  check (buddhist_year between 2500 and 2700);
create or replace function public.next_document_number(target_document_type text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  thai_buddhist_year integer := extract(year from (now() at time zone 'Asia/Bangkok'))::integer + 543;
  document_prefix text;
  running_number integer;
begin
  select prefix into document_prefix from public.document_types where code = target_document_type;
  if document_prefix is null then
    raise exception 'ไม่รู้จักชนิดเอกสาร %', target_document_type;
  end if;

  insert into public.document_number_counters (document_type_code, buddhist_year, last_number)
  values (target_document_type, thai_buddhist_year, 1)
  on conflict (document_type_code, buddhist_year)
  do update set last_number = public.document_number_counters.last_number + 1, updated_at = now()
  returning last_number into running_number;

  return document_prefix || '-' || thai_buddhist_year || '-' || case
    when running_number < 10000 then lpad(running_number::text, 4, '0')
    else running_number::text
  end;
end;
$$;
revoke all on function public.next_document_number(text) from public, anon, authenticated;
delete from supabase_migrations.schema_migrations where version = '202611301000';
commit;
