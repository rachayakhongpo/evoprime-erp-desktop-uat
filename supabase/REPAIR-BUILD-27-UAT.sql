begin;

alter table public.quotations
  add column if not exists deposit_percent numeric(5,2),
  add column if not exists pre_delivery_percent numeric(5,2),
  add column if not exists credit_days integer,
  add column if not exists approval_actor_name text;
alter table public.quotations add constraint quotations_structured_payment_check
  check (coalesce(deposit_percent,0) between 0 and 100
    and coalesce(pre_delivery_percent,0) between 0 and 100
    and coalesce(deposit_percent,0) + coalesce(pre_delivery_percent,0) <= 100
    and coalesce(credit_days,0) between 0 and 3650);

create function public.capture_quotation_approver()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  new.approval_actor_name := (
    select coalesce(nullif(btrim(p.full_name),''),nullif(btrim(p.nickname),''))
    from public.profiles p where p.id = new.price_decided_by
  );
  return new;
end;
$$;
create trigger quotation_capture_approver before update of price_decided_by on public.quotations
for each row execute function public.capture_quotation_approver();
update public.quotations q set approval_actor_name = coalesce(nullif(btrim(p.full_name),''),p.nickname)
from public.profiles p where p.id=q.price_decided_by and q.approval_actor_name is null;

create function public.save_quotation_payment_details(
  target_id uuid, customer_ref uuid, valid_through date, line_items jsonb,
  planned_delivery date, vat numeric, payment_note text, document_note text,
  deposit numeric, before_delivery numeric, credit integer
)
returns public.quotations language plpgsql security definer set search_path = ''
as $$
declare q public.quotations;
begin
  if target_id is not null and not public.can_read_quotation_record(target_id) then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์แก้ใบเสนอราคา' using errcode='insufficient_privilege';
  end if;
  perform set_config('erp.sales_document_kind','qt',true);
  q := public.save_quotation(target_id,customer_ref,valid_through,line_items,planned_delivery,vat,payment_note,document_note);
  if public.can_see_billing() or public.has_position('sales') then
    update public.quotations set deposit_percent=deposit,pre_delivery_percent=before_delivery,credit_days=credit
      where id=q.id returning * into q;
  end if;
  return q;
end;
$$;
revoke all on function public.save_quotation_payment_details(uuid,uuid,date,jsonb,date,numeric,text,text,numeric,numeric,integer) from public,anon;
grant execute on function public.save_quotation_payment_details(uuid,uuid,date,jsonb,date,numeric,text,text,numeric,numeric,integer) to authenticated;

create function public.copy_quotation_terms_to_po()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.customer_po_id is not null and new.customer_po_id is distinct from old.customer_po_id then
    update public.customer_po_payment_terms as terms
    set deposit_percent=coalesce(new.deposit_percent,0),
        pre_delivery_percent=coalesce(new.pre_delivery_percent,0),
        credit_days=coalesce(new.credit_days,0)
    where terms.customer_po_id=new.customer_po_id
      and (new.deposit_percent is not null or new.pre_delivery_percent is not null or new.credit_days is not null);
  end if;
  return new;
end;
$$;
create trigger quotation_terms_to_po after update of customer_po_id on public.quotations
for each row execute function public.copy_quotation_terms_to_po();

drop policy if exists company_profile_select on public.company_profile;
create policy company_profile_select on public.company_profile for select to authenticated
using (public.is_active_staff());
create policy common_company_document_logo on storage.objects for select to authenticated
using (bucket_id='erp-attachments' and public.is_active_staff()
  and exists(select 1 from public.company_profile c where c.singleton and c.logo_path=storage.objects.name));

create function public.save_sales_order_presentation(
  target_po uuid, expected_version integer, customer_address text, delivery_date date, document_note text
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare f public.sales_document_followups; p public.customer_purchase_orders;
begin
  select * into p from public.customer_purchase_orders where id=target_po for update;
  select * into f from public.sales_document_followups where customer_po_id=target_po for update;
  if not public.is_active_staff() or f.so_snapshot is null or f.signed_so_path is not null
    or p.status <> 'open'
    or not (p.created_by is not distinct from auth.uid() or f.quotation_created_by is not distinct from auth.uid()
      or public.has_position('executive','chief_accountant','planner')) then
    raise exception 'แก้ไข SO ไม่ได้ หรือ SO มีไฟล์เซ็นแล้ว' using errcode='insufficient_privilege';
  end if;
  if expected_version is distinct from coalesce((f.so_snapshot->>'version')::integer,0) then
    raise exception 'มีการแก้ไข SO จากหน้าต่างอื่น กรุณาเปิดเอกสารใหม่' using errcode='check_violation';
  end if;
  update public.sales_document_followups s
  set so_snapshot=s.so_snapshot || jsonb_build_object(
    'version',expected_version+1,'address',nullif(left(btrim(customer_address),2000),''),
    'document_delivery',delivery_date,'note',nullif(left(btrim(document_note),3000),''))
  where s.customer_po_id=target_po returning s.so_snapshot into f.so_snapshot;
  return f.so_snapshot;
end;
$$;
revoke all on function public.save_sales_order_presentation(uuid,integer,text,date,text) from public,anon;
grant execute on function public.save_sales_order_presentation(uuid,integer,text,date,text) to authenticated;

create or replace view public.v_quotations
with (security_invoker = true)
as
select
  quotation.id, quotation.document_number, quotation.customer_id, quotation.quoted_on, quotation.valid_until,
  quotation.requested_delivery_date, quotation.vat_percent, quotation.payment_terms, quotation.notes, quotation.status,
  quotation.price_approval_status, quotation.price_decided_at, quotation.price_decided_by, quotation.price_decision_device,
  quotation.price_decision_note, quotation.sent_at, quotation.sent_by, quotation.confirmed_at, quotation.confirmed_by,
  quotation.confirm_device, quotation.customer_reference, quotation.customer_po_id, quotation.cancel_reason,
  quotation.created_at, quotation.created_by, quotation.updated_at, quotation.updated_by,
  public.quotation_effective_status(quotation.status, quotation.valid_until) as effective_status,
  customer.name as customer_name,
  customer.contact_code as customer_code,
  coalesce(customer.legal_name, customer.name) as customer_legal_name,
  coalesce(customer.billing_address, customer.address) as customer_address,
  customer.tax_id as customer_tax_id,
  customer.branch_name as customer_branch_name,
  customer.contact_name as customer_contact_name,
  customer.phone as customer_phone,
  customer_po.document_number as customer_po_number,
  summary.item_count,
  case when (public.can_see_billing() or public.has_position('sales')) then totals.subtotal end as subtotal,
  case when (public.can_see_billing() or public.has_position('sales')) then round(totals.subtotal * quotation.vat_percent / 100, 2) end as vat_amount,
  case when (public.can_see_billing() or public.has_position('sales')) then totals.subtotal + round(totals.subtotal * quotation.vat_percent / 100, 2) end
    as total_amount,
  case when (public.can_see_billing() or public.has_position('sales')) then totals.below_agreed_count end as below_agreed_count,
  coalesce(nullif(creator.nickname, ''), creator.full_name) as created_by_name,
  coalesce(quotation.approval_actor_name, decider.full_name, decider.nickname) as price_decided_by_name,
  summary.missing_price_count,
  case when public.can_see_billing() or public.has_position('sales') then quotation.deposit_percent end as deposit_percent,
  case when public.can_see_billing() or public.has_position('sales') then quotation.pre_delivery_percent end as pre_delivery_percent,
  case when public.can_see_billing() or public.has_position('sales') then quotation.credit_days end as credit_days
from public.quotations as quotation
join public.customers as customer on customer.id = quotation.customer_id
left join public.customer_purchase_orders as customer_po on customer_po.id = quotation.customer_po_id
left join public.profiles as creator on creator.id = quotation.created_by
left join public.profiles as decider on decider.id = quotation.price_decided_by
cross join lateral (
  select coalesce(round(sum(item.base_units * item.unit_price), 2), 0) as subtotal,
         count(*) filter (where item.agreed_unit_price is null or item.unit_price < item.agreed_unit_price) as below_agreed_count
  from public.quotation_items as item where item.quotation_id = quotation.id
) as totals
cross join lateral public.quotation_item_summary(quotation.id) as summary;

create or replace function public.copy_quotation(target_quotation_id uuid)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  source public.quotations;
begin
  if not public.can_read_quotation_record(target_quotation_id) then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์คัดลอกใบเสนอราคาใบนี้' using errcode='insufficient_privilege';
  end if;
  perform public.require_quotation_draft_position();
  select * into source from public.quotations where id = target_quotation_id;
  if source.id is null then
    raise exception 'ไม่พบใบเสนอราคา' using errcode = 'no_data_found';
  end if;
  return public.save_quotation_payment_details(
    null, source.customer_id, (now() at time zone 'Asia/Bangkok')::date + 30,
    (select jsonb_agg(jsonb_build_object('sku_id', item.sku_id, 'quantity', item.quantity, 'packaging_level', item.packaging_level,
                                         'unit_price', item.unit_price, 'notes', item.notes) order by item.sort_order)
     from public.quotation_items as item where item.quotation_id = source.id),
    case when source.requested_delivery_date >= (now() at time zone 'Asia/Bangkok')::date then source.requested_delivery_date end,
    source.vat_percent, source.payment_terms,
    concat_ws(' · ', 'คัดลอกจาก ' || source.document_number, source.notes),
    source.deposit_percent,source.pre_delivery_percent,source.credit_days);
end;
$$;

commit;
