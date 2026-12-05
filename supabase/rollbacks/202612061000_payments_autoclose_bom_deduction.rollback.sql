-- ถอย migration 25: รับเงินหลายงวด · ปิดอัตโนมัติ · ตัดเศษรอแพ็ค · ตัดสต็อค BOM+FIFO
-- คำเตือน: งวดรับเงินหาย (ใบที่รับครบยังเป็น "รับเงินแล้ว" · ใบรับบางส่วนกลับเป็น "วางบิลแล้ว")
--          ใบตัดสต็อค BOM + movement ที่ตัดไปถูกลบ → ยอดคลังหลักกลับเป็นก่อนตัด
--          movement ตัดเศษรอแพ็คถูกลบ (เศษกลับห้องรอแพ็ค) · ไทม์ไลน์ PO ลูกค้าหาย · สถานะ PO/ใบสั่งผลิตที่ปิดอัตโนมัติไม่ย้อนกลับ
begin;
drop view if exists public.v_bom_stock_deduction_picks;
drop view if exists public.v_bom_stock_deduction_lines;
drop view if exists public.v_bom_stock_deductions;
drop view if exists public.v_customer_po_events;
drop view if exists public.v_billing_payments;
drop view if exists public.v_billing_notes;
create view public.v_billing_notes
with (security_invoker = true)
as
select
  note.*,
  customer.name as customer_name,
  customer.address as customer_address,
  customer.tax_id as customer_tax_id,
  note.due_date - (now() at time zone 'Asia/Bangkok')::date as days_until_due,
  case
    when note.status = 'paid' then 'paid'
    when note.status = 'cancelled' then 'cancelled'
    when note.due_date < (now() at time zone 'Asia/Bangkok')::date then 'overdue'
    when note.due_date <= (now() at time zone 'Asia/Bangkok')::date + 7 then 'due_soon'
    else 'billed'
  end as payment_state,
  (select string_agg(distinct delivery.document_number, ', ')
   from public.billing_note_items as item join public.delivery_notes as delivery on delivery.id = item.delivery_note_id
   where item.billing_note_id = note.id) as delivery_note_numbers,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(nullif(receiver.nickname, ''), receiver.full_name) as paid_recorded_by_name
from public.billing_notes as note
join public.customers as customer on customer.id = note.customer_id
left join public.profiles as creator on creator.id = note.created_by
left join public.profiles as receiver on receiver.id = note.paid_recorded_by
where public.can_see_billing();
comment on view public.v_billing_notes is 'ใบวางบิล + สถานะเงิน (เกินกำหนด/ครบใน 7 วัน) — เฉพาะผู้บริหาร/การเงิน';
revoke all on public.v_billing_notes from anon, public;
grant select on public.v_billing_notes to authenticated;

drop function if exists public.cancel_bom_stock_deduction(uuid, text);
drop function if exists public.decide_bom_stock_deduction(uuid, boolean, text, text);
drop function if exists public.request_bom_stock_deduction(uuid, numeric, text, text, text, uuid, text);
drop function if exists public.write_off_wip_fg(uuid, text, text[], integer, text);
create or replace function public.stock_movements_try_complete_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  order_id uuid;
  source_type text;
begin
  select production_order_id, location_type into order_id, source_type
  from public.storage_locations where id = new.from_location_id;
  if source_type = 'wip' and order_id is not null then
    perform public.try_complete_production_order(order_id);
  elsif source_type = 'awaiting_packing' then
    select production_order_id into order_id from public.lots where id = new.lot_id and lot_kind = 'wip_fg';
    perform public.try_complete_packing(order_id);
  end if;
  return null;
end;
$$;
drop function if exists public.reopen_production_order(uuid, text);
drop function if exists public.reopen_customer_po(uuid, text);
drop trigger if exists customer_purchase_orders_guard_reopen on public.customer_purchase_orders;
drop function if exists public.guard_customer_po_reopen();
drop trigger if exists billing_notes_try_close_po on public.billing_notes;
drop function if exists public.billing_notes_try_close_po();
drop trigger if exists delivery_notes_try_close_po on public.delivery_notes;
drop function if exists public.delivery_notes_try_close_po();
drop function if exists public.delivery_note_customer_pos(uuid);
drop function if exists public.try_close_customer_po(uuid);
drop function if exists public.try_close_production_order(uuid);
create or replace function public.cancel_billing_note(target_note_id uuid, reason text)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
begin
  perform public.require_billing_position();
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'billed' then
    raise exception 'ยกเลิกได้เฉพาะใบที่ยังไม่รับเงิน' using errcode = 'check_violation';
  end if;
  if nullif(btrim(reason), '') is null then
    raise exception 'ใส่เหตุผลการยกเลิก' using errcode = 'check_violation';
  end if;
  update public.billing_notes
  set status = 'cancelled', cancel_reason = btrim(reason), cancelled_at = now(), cancelled_by = auth.uid()
  where id = target_note_id returning * into saved_note;
  return saved_note;
end;
$$;
drop function if exists public.void_billing_payment(uuid, text);
drop function if exists public.record_billing_payment(uuid, date, numeric, text, text, numeric, text);
create function public.record_billing_payment(
  target_note_id uuid,
  paid_on date,
  paid_amount numeric,
  payment_method text,
  note text default null
)
returns public.billing_notes
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_note public.billing_notes;
begin
  perform public.require_billing_position();
  select * into saved_note from public.billing_notes where id = target_note_id for update;
  if saved_note.id is null or saved_note.status <> 'billed' then
    raise exception 'ใบวางบิลนี้ไม่ได้รอรับเงิน' using errcode = 'check_violation';
  end if;
  if paid_on is null or paid_amount is null or paid_amount <= 0 then
    raise exception 'กรอกวันที่และยอดรับเงิน' using errcode = 'check_violation';
  end if;
  if coalesce(payment_method, '') not in ('transfer', 'cash', 'cheque', 'other') then
    raise exception 'เลือกวิธีรับเงิน' using errcode = 'check_violation';
  end if;
  if paid_amount <> saved_note.total_amount and nullif(btrim(note), '') is null then
    raise exception 'ยอดรับไม่เท่ายอดบิล — ใส่หมายเหตุ (เช่น หัก ณ ที่จ่าย)' using errcode = 'check_violation';
  end if;
  update public.billing_notes
  set status = 'paid', paid_on = record_billing_payment.paid_on, paid_amount = record_billing_payment.paid_amount,
      payment_method = record_billing_payment.payment_method, payment_note = nullif(btrim(note), ''),
      paid_recorded_at = now(), paid_recorded_by = auth.uid()
  where id = target_note_id returning * into saved_note;
  return saved_note;
end;
$$;
revoke all on function public.record_billing_payment(uuid, date, numeric, text, text) from public, anon;
grant execute on function public.record_billing_payment(uuid, date, numeric, text, text) to authenticated;
drop function if exists public.refresh_billing_note_status(uuid);

-- ข้อมูล
delete from public.attachments where entity_type = 'stock_movement'
  and entity_id in (select id from public.stock_movements where reason = 'ตัดเศษรอแพ็คเป็นของเสีย');
create temporary table rollback_movements on commit drop as
  select stock_movement_id as id from public.bom_stock_deduction_picks
  union select id from public.stock_movements where reason = 'ตัดเศษรอแพ็คเป็นของเสีย';
drop table if exists public.bom_stock_deduction_picks;
drop table if exists public.bom_stock_deduction_lines;
drop table if exists public.bom_stock_deductions;
alter table public.stock_movements disable trigger stock_movements_protect;
delete from public.stock_movements where id in (select id from rollback_movements);
alter table public.stock_movements enable trigger stock_movements_protect;
delete from public.document_number_counters where document_type_code = 'stock_deduction';
delete from public.document_types where code = 'stock_deduction';
drop table if exists public.customer_po_events;
drop table if exists public.billing_payments;
update public.billing_notes set status = 'billed' where status = 'partially_paid';
alter table public.billing_notes drop constraint billing_notes_status_check;
alter table public.billing_notes add constraint billing_notes_status_check check (status in ('billed', 'paid', 'cancelled'));
delete from supabase_migrations.schema_migrations where version = '202612061000';
commit;
