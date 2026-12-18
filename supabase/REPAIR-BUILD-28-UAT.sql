begin;

alter table public.quotations add column assigned_sales_id uuid references public.profiles(id);
alter table public.sales_document_followups add column assigned_sales_id uuid references public.profiles(id);

create or replace function public.can_read_quotation_record(target_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select public.is_active_staff() and exists (
    select 1 from public.quotations q where q.id=target_id and (
      q.created_by=auth.uid() or public.has_position('executive','chief_accountant')
      or (q.assigned_sales_id=auth.uid() and public.has_position('sales'))
    )
  );
$$;
alter policy quotation_record_scope on public.quotations
using (created_by=auth.uid() or public.has_position('executive','chief_accountant')
  or (assigned_sales_id=auth.uid() and public.has_position('sales')));

create function public.assign_quotation_sales(target_id uuid, salesperson uuid)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if public.real_position_code() is distinct from 'executive' then
    raise exception 'เฉพาะผู้บริหารจึงจะส่งต่องานให้ฝ่ายขายได้' using errcode='insufficient_privilege';
  end if;
  if not exists (select 1 from public.profiles p
    where p.id=salesperson and p.position_code='sales' and p.is_active and not p.must_change_password) then
    raise exception 'ไม่พบพนักงานฝ่ายขายที่พร้อมรับงาน' using errcode='check_violation';
  end if;
  update public.quotations set assigned_sales_id=salesperson
  where id=target_id and created_by=auth.uid()
    and status='sent';
  if not found then
    raise exception 'ส่งต่อได้เฉพาะใบที่คุณสร้างและส่งลูกค้าแล้ว' using errcode='check_violation';
  end if;
end;
$$;
revoke all on function public.assign_quotation_sales(uuid,uuid) from public,anon;
grant execute on function public.assign_quotation_sales(uuid,uuid) to authenticated;

create or replace function public.send_quotation(target_quotation_id uuid, device text default null)
returns public.quotations
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved public.quotations;
begin
  perform public.require_quotation_position();
  select * into saved from public.quotations where id = target_quotation_id for update;
  if saved.id is null or saved.status <> 'draft' then
    raise exception 'ส่งได้เฉพาะใบเสนอราคาที่ยังเป็นร่าง' using errcode = 'check_violation';
  end if;
  if saved.valid_until < (now() at time zone 'Asia/Bangkok')::date then
    raise exception 'เลยวันยืนราคาแล้ว — แก้วันยืนราคาก่อนส่ง' using errcode = 'check_violation';
  end if;
  if exists (select 1 from public.quotation_items where quotation_id = saved.id and unit_price is null) then
    raise exception 'ยังมีรายการที่ไม่มีราคา — กด "แก้ไข" ใส่ราคาให้ครบก่อนส่ง' using errcode = 'check_violation';
  end if;
  if saved.price_approval_status = 'not_required'
     and saved.created_by = auth.uid()
     and public.real_position_code() = 'executive' then
    update public.quotations
      set price_approval_status='approved', price_decided_by=auth.uid(),price_decided_at=now(),
          price_decision_device=left(nullif(btrim(device),''),300)
      where id=saved.id returning * into saved;
  end if;
  if saved.price_approval_status <> 'approved' then
    raise exception 'ใบเสนอราคาต้องผ่านผู้บริหารอนุมัติก่อนส่งลูกค้า' using errcode = 'check_violation';
  end if;
  update public.quotations set status = 'sent', sent_at = now(), sent_by = auth.uid()
  where id = saved.id returning * into saved;
  return saved;
end;
$$;

create or replace function public.may_attach_sales_document(target_id uuid, kind text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select public.is_active_staff() and case kind
    when 'quotation' then public.can_read_quotation_record(target_id)
      and public.has_position('executive','sales','chief_accountant')
      and exists (select 1 from public.quotations q
        where q.id=target_id and q.status='sent' and q.price_approval_status='approved')
    when 'po' then exists (select 1 from public.sales_document_followups f join public.customer_purchase_orders p on p.id=f.customer_po_id
      where p.id=target_id and p.status='open' and f.customer_po_path is null
        and (p.created_by=auth.uid() or f.quotation_created_by=auth.uid() or (f.assigned_sales_id=auth.uid() and public.has_position('sales')) or public.has_position('executive','chief_accountant','planner')))
    when 'so' then exists (select 1 from public.sales_document_followups f join public.customer_purchase_orders p on p.id=f.customer_po_id
      where p.id=target_id and f.customer_po_path is not null and f.signed_so_path is null
        and (p.created_by=auth.uid() or f.quotation_created_by=auth.uid() or (f.assigned_sales_id=auth.uid() and public.has_position('sales')) or public.has_position('executive','chief_accountant','planner')))
    else false end
$$;

create or replace function public.record_sales_document(
  target_id uuid, kind text, file_path text, po_reference text default null
)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare q public.quotations; p public.customer_purchase_orders;
begin
  -- Use the same locks as the customer reply and document transitions.
  if kind='quotation' then
    select * into q from public.quotations where id=target_id for update;
  else
    select * into p from public.customer_purchase_orders where id=target_id for update;
  end if;
  if not public.may_attach_sales_document(target_id,kind)
    or file_path is null
    or not starts_with(file_path,auth.uid()::text || '/' || kind || '/' || target_id::text || '/')
    or not exists (select 1 from storage.objects where bucket_id='sales-documents' and name=file_path) then
    raise exception 'แนบไฟล์ไม่ได้ในขั้นตอนนี้ หรือไม่พบไฟล์ที่อัปโหลด' using errcode='check_violation';
  end if;

  if kind='quotation' then
    if not exists (select 1 from public.sales_document_followups f
      where f.quotation_id=target_id and f.accepted_at is not null) then
      raise exception 'กรุณาบันทึกใบเสนอราคาที่ลูกค้าเซ็นผ่านขั้นตอนรับเอกสาร' using errcode='check_violation';
    end if;
    select * into q from public.confirm_quotation_with_po_internal(target_id,null,null);
    update public.sales_document_followups set signed_quote_path=file_path, customer_po_id=q.customer_po_id, quotation_created_by=q.created_by, assigned_sales_id=q.assigned_sales_id
      where quotation_id=target_id;
    return q.customer_po_id;
  elsif kind='po' then
    update public.customer_purchase_orders set customer_reference=nullif(left(btrim(po_reference),160),''),
      received_on=(now() at time zone 'Asia/Bangkok')::date where id=target_id;
    update public.sales_document_followups f set customer_po_path=file_path, so_issued_at=now(),
      so_snapshot=(
        select jsonb_build_object(
          'number','SO-' || regexp_replace(po.document_number,'^[^-]+-',''),
          'issued_on',po.received_on,'customer',c.name,'quotation',quote.document_number,
          'reference',po.customer_reference,'delivery',po.requested_delivery_date,
          'items',coalesce((
            select jsonb_agg(jsonb_build_object('code',sku.code,'name',sku.name,
              'quantity',i.ordered_quantity,'unit',coalesce(level.unit_name,'หน่วย')) order by i.sort_order,i.id)
            from public.customer_po_items i join public.skus sku on sku.id=i.sku_id
            left join public.sku_packaging_levels level on level.sku_id=i.sku_id and level.level=i.ordered_packaging_level
            where i.customer_po_id=po.id
          ),'[]'::jsonb)
        )
        from public.customer_purchase_orders po join public.customers c on c.id=po.customer_id
        join public.quotations quote on quote.id=f.quotation_id where po.id=target_id
      )
      where f.customer_po_id=target_id;
  else
    update public.sales_document_followups set signed_so_path=file_path where customer_po_id=target_id;
  end if;
  return target_id;
end;
$$;

-- Accepting the signed quote and opening the PO happen in the same transaction.
create function public.receive_signed_quotation(target_id uuid, file_path text)
returns uuid language plpgsql security definer set search_path = ''
as $$
begin
  perform public.record_quotation_customer_reply(target_id,'accept');
  return public.record_sales_document(target_id,'quotation',file_path,null);
end;
$$;
revoke all on function public.receive_signed_quotation(uuid,text) from public,anon;
grant execute on function public.receive_signed_quotation(uuid,text) to authenticated;

drop policy sales_document_download on storage.objects;
create policy sales_document_download on storage.objects for select to authenticated
using (bucket_id='sales-documents' and exists (
  select 1 from public.sales_document_followups f
  where (name=f.signed_quote_path and public.can_read_quotation_record(f.quotation_id))
     or (name in (f.customer_po_path,f.signed_so_path) and exists (
       select 1 from public.customer_purchase_orders p where p.id=f.customer_po_id
        and (p.created_by=auth.uid() or f.quotation_created_by=auth.uid() or (f.assigned_sales_id=auth.uid() and public.has_position('sales')) or public.has_position('executive','chief_accountant','planner'))
     ))
));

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
  case when public.can_see_billing() or public.has_position('sales') then quotation.credit_days end as credit_days,
  quotation.assigned_sales_id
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

create or replace function public.save_sales_order_presentation(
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
      or (f.assigned_sales_id=auth.uid() and public.has_position('sales'))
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

commit;
