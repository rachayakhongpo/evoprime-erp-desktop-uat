begin;

create function public.save_quotation_by_validity_days(
  target_id uuid, expected_revision integer, customer_ref uuid, validity_days integer,
  line_items jsonb, planned_delivery date, vat numeric, payment_note text, document_note text,
  deposit numeric, before_delivery numeric, credit integer
)
returns public.quotations language plpgsql security definer set search_path=''
as $$
declare
  quote_date date;
begin
  if validity_days is null or validity_days < 0 then
    raise exception 'กรุณากรอกจำนวนวันยืนราคาเป็นจำนวนเต็มตั้งแต่ 0 วัน' using errcode='check_violation';
  end if;
  if target_id is null then
    quote_date := (now() at time zone 'Asia/Bangkok')::date;
    return public.save_quotation_payment_details(null,customer_ref,quote_date+validity_days,
      line_items,planned_delivery,vat,payment_note,document_note,deposit,before_delivery,credit);
  end if;

  if not public.can_read_quotation_record(target_id) then
    raise exception 'บัญชีนี้ไม่มีสิทธิ์แก้ใบเสนอราคา' using errcode='insufficient_privilege';
  end if;
  select (q.created_at at time zone 'Asia/Bangkok')::date into quote_date
    from public.quotations q where q.id=target_id for update;
  return public.revise_quotation_payment_details(target_id,expected_revision,customer_ref,quote_date+validity_days,
    line_items,planned_delivery,vat,payment_note,document_note,deposit,before_delivery,credit);
end;
$$;
revoke all on function public.save_quotation_by_validity_days(uuid,integer,uuid,integer,jsonb,date,numeric,text,text,numeric,numeric,integer) from public,anon;
grant execute on function public.save_quotation_by_validity_days(uuid,integer,uuid,integer,jsonb,date,numeric,text,text,numeric,numeric,integer) to authenticated;

commit;
