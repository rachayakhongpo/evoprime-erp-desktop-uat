begin;
alter table public.quotations add column revision integer not null default 0 check (revision >= 0);
create table public.quotation_revision_archive (
  quotation_id uuid not null references public.quotations(id),
  revision integer not null,
  document_number text not null,
  saved_at timestamptz not null default now(),
  saved_by uuid,
  header_snapshot jsonb not null,
  item_snapshot jsonb not null,
  primary key (quotation_id,revision)
);
alter table public.quotation_revision_archive enable row level security;
revoke all on public.quotation_revision_archive from public,anon,authenticated;

create or replace function public.assign_quotation_document_number()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if tg_op='INSERT' then
    new.document_number := public.next_document_number(
      case when current_setting('erp.sales_document_kind',true)='pi' then 'proforma_invoice' else 'quotation' end);
  elsif new.document_number is distinct from old.document_number or new.revision is distinct from old.revision then
    if new.revision <> old.revision+1
      or new.document_number <> regexp_replace(old.document_number,'-R[0-9]+$','') || '-R' ||
         lpad(new.revision::text,greatest(2,length(new.revision::text)),'0') then
      raise exception 'เลขฉบับแก้ไขต้องออกจากระบบ' using errcode='check_violation';
    end if;
  end if;
  return new;
end;
$$;

create function public.revise_quotation_payment_details(
  target_id uuid, expected_revision integer, customer_ref uuid, valid_through date,
  line_items jsonb, planned_delivery date, vat numeric, payment_note text, document_note text,
  deposit numeric, before_delivery numeric, credit integer
)
returns public.quotations language plpgsql security definer set search_path=''
as $$
declare prior public.quotations; saved public.quotations; next_revision integer;
begin
  if not public.can_read_quotation_record(target_id) then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์แก้ใบเสนอราคา' using errcode='insufficient_privilege';
  end if;
  select * into prior from public.quotations where id=target_id for update;
  if prior.revision is distinct from expected_revision then
    raise exception 'มีฉบับใหม่แล้ว กรุณาเปิดใบเสนอราคาล่าสุดก่อนแก้ไข' using errcode='check_violation';
  end if;
  insert into public.quotation_revision_archive(quotation_id,revision,document_number,saved_by,header_snapshot,item_snapshot)
  values (target_id,prior.revision,prior.document_number,auth.uid(),to_jsonb(prior),
    coalesce((select jsonb_agg(to_jsonb(i) order by i.sort_order) from public.quotation_items i where i.quotation_id=target_id),'[]'::jsonb));
  saved := public.save_quotation_payment_details(target_id,customer_ref,valid_through,line_items,
    planned_delivery,vat,payment_note,document_note,deposit,before_delivery,credit);
  next_revision := prior.revision+1;
  update public.quotations set revision=next_revision,
    document_number=regexp_replace(prior.document_number,'-R[0-9]+$','') || '-R' ||
      case when next_revision < 10 then '0' else '' end || next_revision::text
  where id=saved.id returning * into saved;
  return saved;
end;
$$;
revoke all on function public.revise_quotation_payment_details(uuid,integer,uuid,date,jsonb,date,numeric,text,text,numeric,numeric,integer) from public,anon;
grant execute on function public.revise_quotation_payment_details(uuid,integer,uuid,date,jsonb,date,numeric,text,text,numeric,numeric,integer) to authenticated;

create function public.quotation_revision_index(target_id uuid)
returns table(revision integer, document_number text, saved_at timestamptz)
language sql stable security definer set search_path=''
as $$
  select a.revision,a.document_number,a.saved_at from public.quotation_revision_archive a
  where a.quotation_id=target_id and public.can_read_quotation_record(target_id)
  order by a.revision desc;
$$;
revoke all on function public.quotation_revision_index(uuid) from public,anon;
grant execute on function public.quotation_revision_index(uuid) to authenticated;

create function public.edit_customer_po_summary(target_id uuid, reference_text text, delivery_on date, notes_text text)
returns void language plpgsql security definer set search_path=''
as $$
declare p public.customer_purchase_orders;
begin
  select * into p from public.customer_purchase_orders where id=target_id for update;
  if not public.is_active_staff() or p.status is distinct from 'open'
    or not (public.has_position('executive','planner','chief_accountant')
      or p.created_by=auth.uid()
      or exists (select 1 from public.sales_document_followups f where f.customer_po_id=p.id
        and public.has_position('sales') and auth.uid() in (f.assigned_sales_id,f.quotation_created_by))) then
    raise exception 'ไม่มีสิทธิ์แก้ PO นี้' using errcode='insufficient_privilege';
  end if;
  if exists (select 1 from public.sales_document_followups f where f.customer_po_id=p.id and f.customer_po_path is not null) then
    raise exception 'ออก SO แล้ว กรุณาแก้รายละเอียดที่หน้า SO' using errcode='check_violation';
  end if;
  update public.customer_purchase_orders set customer_reference=nullif(left(btrim(reference_text),160),''),
    requested_delivery_date=delivery_on,notes=nullif(left(btrim(notes_text),3000),'') where id=p.id;
end;
$$;
revoke all on function public.edit_customer_po_summary(uuid,text,date,text) from public,anon;
grant execute on function public.edit_customer_po_summary(uuid,text,date,text) to authenticated;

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
  quotation.assigned_sales_id, quotation.revision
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

create or replace function public.fifo_suggested_lot(target_material_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select lot.id
  from public.v_lot_location_balances as balance
  join public.lots as lot on lot.id = balance.lot_id and lot.status = 'released' and lot.material_id = target_material_id
  join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'main'
  where public.lot_free_for_picking(lot.id, balance.location_id) > 0
    and (lot.expiry_date is null or lot.expiry_date >= (now() at time zone 'Asia/Bangkok')::date)
  order by lot.expiry_date nulls last, lot.received_at, lot.lot_number
  limit 1
$$;


alter table public.lots add column manufactured_on date;
alter table public.lots add constraint lots_manufacturing_before_expiry
check (manufactured_on is null or expiry_date is null or manufactured_on <= expiry_date);

create function public.receive_purchase_lot_dated(
  target_receipt_id uuid, target_order_item_id uuid, received_quantity numeric,
  container_count integer, supplier_lot_number text, manufactured_on date,
  expiry_date date, notes text, photo_paths text[], device text
)
returns public.lots language plpgsql security definer set search_path=''
as $$
declare category text; received public.lots;
begin
  select m.category_code into category
    from public.purchase_order_items i join public.materials m on m.id=i.material_id
    where i.id=target_order_item_id;
  if category='raw_material' and
    (nullif(btrim(supplier_lot_number),'') is null or manufactured_on is null or expiry_date is null) then
    raise exception 'รับวัตถุดิบต้องระบุ Lot ผู้ขาย วันที่ผลิต และวันหมดอายุ' using errcode='check_violation';
  end if;
  if manufactured_on > (now() at time zone 'Asia/Bangkok')::date or manufactured_on > expiry_date then
    raise exception 'วันที่ผลิตต้องไม่อยู่ในอนาคตหรือหลังวันหมดอายุ' using errcode='check_violation';
  end if;
  select * into received from public.receive_purchase_lot(target_receipt_id,target_order_item_id,
    received_quantity,container_count,supplier_lot_number,expiry_date,notes,photo_paths,device);
  update public.lots set manufactured_on=receive_purchase_lot_dated.manufactured_on
    where id=received.id returning * into received;
  return received;
end;
$$;
revoke all on function public.receive_purchase_lot_dated(uuid,uuid,numeric,integer,text,date,date,text,text[],text) from public,anon;
grant execute on function public.receive_purchase_lot_dated(uuid,uuid,numeric,integer,text,date,date,text,text[],text) to authenticated;

create or replace function public.trace_lot(target_lot_id uuid)
returns jsonb
language plpgsql
stable
set search_path = ''
as $$
declare
  lot_row record;
  related_batches uuid[];
  fg_lots uuid[];
  result jsonb;
begin
  select lot.*, material.code as material_code, secret.name as material_name, material.stock_unit,
         sku.code as sku_code, sku.name as sku_name
  into lot_row
  from public.lots as lot
  left join public.materials as material on material.id = lot.material_id
  left join public.material_secrets as secret on secret.material_id = lot.material_id
  left join public.skus as sku on sku.id = lot.sku_id
  where lot.id = target_lot_id;
  if lot_row.id is null then
    raise exception 'ไม่พบ Lot (หรือไม่มีสิทธิ์ดู)' using errcode = 'no_data_found';
  end if;

  -- Batch ที่เกี่ยวข้อง: Lot วัตถุดิบ → Batch ที่ชั่ง/ใช้ · Lot WIP-FG → Batch ของมัน · Lot FG → Batch ของ WIP-FG ที่แพ็คเข้า
  select array_agg(distinct batch_id) into related_batches from (
    select step.batch_id from public.batch_weighings as weighing join public.batch_steps as step on step.id = weighing.batch_step_id
    where weighing.lot_id = target_lot_id
    union
    select step.batch_id from public.batch_packaging_uses as use_row join public.batch_steps as step on step.id = use_row.batch_step_id
    where use_row.lot_id = target_lot_id
    union
    select lot_row.production_batch_id where lot_row.production_batch_id is not null
    union
    select wip.production_batch_id from public.packing_runs as run
    join public.packing_run_sources as source on source.packing_run_id = run.id
    join public.lots as wip on wip.id = source.wip_fg_lot_id
    where run.fg_lot_id = target_lot_id and wip.production_batch_id is not null
  ) as batches;

  -- Lot FG ที่เกี่ยวข้อง: ตัวเอง (FG) หรือ FG ที่แพ็คจาก WIP-FG ของ Batch ที่เกี่ยวข้อง
  select array_agg(distinct fg_lot_id) into fg_lots from (
    select target_lot_id as fg_lot_id where lot_row.lot_kind = 'fg' and lot_row.production_batch_id is null
    union
    select run.fg_lot_id from public.packing_runs as run
    join public.packing_run_sources as source on source.packing_run_id = run.id
    join public.lots as wip on wip.id = source.wip_fg_lot_id
    where wip.production_batch_id = any (coalesce(related_batches, '{}')) and run.fg_lot_id is not null
  ) as fg;

  select jsonb_build_object(
    'lot', jsonb_build_object(
      'id', lot_row.id, 'lot_number', lot_row.lot_number, 'lot_kind', lot_row.lot_kind, 'status', lot_row.status,
      'item_code', coalesce(lot_row.material_code, lot_row.sku_code), 'item_name', coalesce(lot_row.material_name, lot_row.sku_name),
      'unit', coalesce(lot_row.stock_unit, 'ซอง'), 'received_at', lot_row.received_at, 'expiry_date', lot_row.expiry_date,
      'supplier_lot_number', lot_row.supplier_lot_number,
      'manufactured_on', lot_row.manufactured_on,
      'is_wip_fg', lot_row.production_batch_id is not null),
    'origin', (
      select jsonb_build_object(
        'purchase_order_id', purchase_order.id, 'purchase_order_number', purchase_order.document_number,
        'supplier_name', supplier.name, 'goods_receipt_number', receipt.document_number,
        'production_order_id', production_order.id, 'production_order_number', production_order.document_number)
      from (select 1) as anchor
      left join public.purchase_order_items as item on item.id = lot_row.purchase_order_item_id
      left join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
      left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
      left join public.goods_receipts as receipt on receipt.id = lot_row.goods_receipt_id
      left join public.production_orders as production_order on production_order.id = lot_row.production_order_id),
    'qc', coalesce((
      select jsonb_agg(jsonb_build_object('result', inspection.result, 'note', inspection.note, 'at', inspection.created_at,
                                          'by', coalesce(nullif(inspector.nickname, ''), inspector.full_name))
                       order by inspection.created_at)
      from public.qc_inspections as inspection
      left join public.profiles as inspector on inspector.id = inspection.created_by
      where inspection.lot_id = target_lot_id), '[]'::jsonb),
    'batches', coalesce((
      select jsonb_agg(jsonb_build_object('id', batch.id, 'batch_number', batch.batch_number, 'status', batch.status,
                                          'production_order_id', production_order.id,
                                          'production_order_number', production_order.document_number,
                                          'produced_units', closure.produced_units, 'yield_percent', closure.yield_percent,
                                          'closed_at', closure.closed_at)
                       order by batch.batch_number)
      from public.production_batches as batch
      join public.production_orders as production_order on production_order.id = batch.production_order_id
      left join public.batch_closures as closure on closure.batch_id = batch.id
      where batch.id = any (coalesce(related_batches, '{}'))), '[]'::jsonb),
    -- Lot วัตถุดิบ/บรรจุภัณฑ์ที่ใช้ใน Batch ที่เกี่ยวข้อง (ย้อนกลับ) — ไม่แสดงเมื่อเริ่มจาก Lot วัตถุดิบ
    'inputs', case when lot_row.lot_kind = 'material' then '[]'::jsonb else coalesce((
      select jsonb_agg(row_data order by row_data ->> 'batch_number', row_data ->> 'usage_kind', row_data ->> 'material_code')
      from (
        select jsonb_build_object('batch_number', batch.batch_number, 'usage_kind', usage_row.usage_kind,
                                  'lot_id', input_lot.id, 'lot_number', input_lot.lot_number,
                                  'material_code', material.code, 'material_name', secret.name, 'unit', material.stock_unit,
                                  'quantity', usage_row.quantity, 'supplier_name', supplier.name,
                                  'purchase_order_number', purchase_order.document_number,
                                  'goods_receipt_number', receipt.document_number,
                                  'qc_result', (select inspection.result from public.qc_inspections as inspection
                                                where inspection.lot_id = input_lot.id order by inspection.created_at desc limit 1)) as row_data
        from (
          select step.batch_id, 'สูตร'::text as usage_kind, weighing.lot_id, weighing.material_id, sum(weighing.weighed_quantity) as quantity
          from public.batch_weighings as weighing join public.batch_steps as step on step.id = weighing.batch_step_id
          where step.batch_id = any (coalesce(related_batches, '{}'))
          group by step.batch_id, weighing.lot_id, weighing.material_id
          union all
          select step.batch_id, 'บรรจุภัณฑ์', use_row.lot_id, use_row.material_id, sum(use_row.quantity)
          from public.batch_packaging_uses as use_row join public.batch_steps as step on step.id = use_row.batch_step_id
          where step.batch_id = any (coalesce(related_batches, '{}'))
          group by step.batch_id, use_row.lot_id, use_row.material_id
        ) as usage_row
        join public.production_batches as batch on batch.id = usage_row.batch_id
        left join public.lots as input_lot on input_lot.id = usage_row.lot_id
        left join public.materials as material on material.id = usage_row.material_id
        left join public.material_secrets as secret on secret.material_id = usage_row.material_id
        left join public.purchase_order_items as item on item.id = input_lot.purchase_order_item_id
        left join public.purchase_orders as purchase_order on purchase_order.id = item.purchase_order_id
        left join public.suppliers as supplier on supplier.id = purchase_order.supplier_id
        left join public.goods_receipts as receipt on receipt.id = input_lot.goods_receipt_id
      ) as inputs), '[]'::jsonb) end,
    -- Lot FG ที่ทำจาก Lot นี้ (ไปข้างหน้า) — ไม่รวมตัวเอง
    'outputs', coalesce((
      select jsonb_agg(jsonb_build_object('lot_id', fg_lot.id, 'lot_number', fg_lot.lot_number, 'status', fg_lot.status,
                                          'sku_code', sku.code, 'sku_name', sku.name, 'received_at', fg_lot.received_at)
                       order by fg_lot.lot_number)
      from public.lots as fg_lot left join public.skus as sku on sku.id = fg_lot.sku_id
      where fg_lot.id = any (coalesce(fg_lots, '{}')) and fg_lot.id <> target_lot_id), '[]'::jsonb),
    -- ส่งลูกค้าไหน: ใบส่งของของ Lot FG ที่เกี่ยวข้อง
    'deliveries', coalesce((
      select jsonb_agg(jsonb_build_object('delivery_note_id', note.id, 'document_number', note.document_number,
                                          'customer_name', customer.name, 'status', note.status, 'lot_number', fg_lot.lot_number,
                                          'base_units', item.base_units, 'dispatched_at', note.dispatched_at,
                                          'delivered_at', note.delivered_at)
                       order by coalesce(note.dispatched_at, note.created_at))
      from public.delivery_note_items as item
      join public.delivery_notes as note on note.id = item.delivery_note_id and note.status <> 'cancelled'
      join public.lots as fg_lot on fg_lot.id = item.lot_id
      left join public.customers as customer on customer.id = note.customer_id
      where item.lot_id = any (coalesce(fg_lots, '{}'))), '[]'::jsonb),
    'timeline', coalesce((
      select jsonb_agg(event order by event ->> 'at')
      from (
        select jsonb_build_object('at', movement.created_at, 'kind', movement.movement_type,
                                  'text', case movement.movement_type
                                    when 'receive' then 'รับเข้า'
                                    when 'qc_release' then 'QC ผ่าน → คลังหลัก'
                                    when 'return_to_supplier' then 'ส่งคืน Supplier'
                                    when 'transfer' then 'ย้ายห้อง'
                                    when 'issue' then 'จ่ายเข้า WIP'
                                    when 'return' then 'คืนจาก WIP'
                                    when 'production_loss' then 'สูญเสียระหว่างผลิต'
                                    when 'adjust_in' then 'ปรับยอดเพิ่ม'
                                    when 'adjust_out' then 'ปรับยอดลด'
                                    when 'scrap' then 'ทิ้ง/ของเสีย'
                                    when 'fg_receive' then 'รับเข้าคลัง FG'
                                    when 'fg_dispatch' then 'ส่งออก FG'
                                    else movement.movement_type end
                                    || ' ' || trim(to_char(movement.quantity, 'FM999999990.####')) || ' '
                                    || coalesce(lot_row.stock_unit, 'ซอง')
                                    || coalesce(' · ' || nullif(btrim(movement.reason), ''), '')) as event
        from public.stock_movements as movement where movement.lot_id = target_lot_id
        union all
        select jsonb_build_object('at', inspection.created_at, 'kind', 'qc',
                                  'text', 'ตรวจ QC: ' || case inspection.result when 'passed' then 'ผ่าน' else 'ไม่ผ่าน' end
                                    || coalesce(' · ' || nullif(btrim(inspection.note), ''), ''))
        from public.qc_inspections as inspection where inspection.lot_id = target_lot_id
        union all
        select jsonb_build_object('at', closure.closed_at, 'kind', 'batch_closed',
                                  'text', 'ปิด Batch ' || batch.batch_number || ' · Yield ' || closure.yield_percent || '%')
        from public.batch_closures as closure join public.production_batches as batch on batch.id = closure.batch_id
        where closure.batch_id = any (coalesce(related_batches, '{}')) and closure.closed_at is not null
        union all
        select jsonb_build_object('at', run.created_at, 'kind', 'packed',
                                  'text', 'แพ็คเป็น ' || fg_lot.lot_number || ' (' || run.base_units || ' ซอง)')
        from public.packing_runs as run join public.lots as fg_lot on fg_lot.id = run.fg_lot_id
        where run.fg_lot_id = any (coalesce(fg_lots, '{}'))
        union all
        select jsonb_build_object('at', coalesce(note.delivered_at, note.dispatched_at), 'kind', 'delivered',
                                  'text', case when note.delivered_at is not null then 'ส่งถึง ' else 'ออกรถ ' end
                                    || coalesce(customer.name, '') || ' · ' || note.document_number)
        from public.delivery_note_items as item
        join public.delivery_notes as note on note.id = item.delivery_note_id
        left join public.customers as customer on customer.id = note.customer_id
        where item.lot_id = any (coalesce(fg_lots, '{}')) and coalesce(note.delivered_at, note.dispatched_at) is not null
      ) as events), '[]'::jsonb)
  ) into result;
  return result;
end;
$$;

create function public.prevent_expired_requisition_pick()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if exists (select 1 from public.lots l where l.id=new.lot_id
       and l.expiry_date < (now() at time zone 'Asia/Bangkok')::date) then
    raise exception 'Lot หมดอายุแล้ว ไม่สามารถเบิกเข้าผลิต' using errcode='check_violation';
  end if;
  return new;
end;
$$;
create trigger requisition_pick_not_expired before insert or update of lot_id on public.material_requisition_picks
for each row execute function public.prevent_expired_requisition_pick();

commit;

