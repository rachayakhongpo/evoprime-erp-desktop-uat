-- ถอย migration 20: ซื้อเงินสดด่วนไม่อัปเดตราคาซื้อล่าสุด (ราคาที่บันทึกไปแล้วยังอยู่ในประวัติราคา)
begin;
create or replace function public.decide_non_po_receipt(
  target_receipt_id uuid,
  approve boolean,
  note text default null,
  device text default null
)
returns public.non_po_receipts
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_receipt public.non_po_receipts;
  clean_note text := nullif(btrim(note), '');
  quarantine_balance record;
begin
  if not public.has_position('executive', 'factory_manager') then
    raise exception 'อนุมัติรับเข้าไม่มี PO ได้เฉพาะผู้จัดการโรงงานหรือผู้บริหาร' using errcode = 'insufficient_privilege';
  end if;
  select * into saved_receipt from public.non_po_receipts where id = target_receipt_id for update;
  if saved_receipt.id is null or saved_receipt.status <> 'pending_approval' then
    raise exception 'ใบนี้ไม่ได้รออนุมัติแล้ว' using errcode = 'check_violation';
  end if;
  if saved_receipt.created_by = auth.uid() then
    raise exception 'อนุมัติใบของตัวเองไม่ได้' using errcode = 'insufficient_privilege';
  end if;
  if not approve and clean_note is null then
    raise exception 'ไม่อนุมัติต้องใส่เหตุผล' using errcode = 'check_violation';
  end if;
  if not approve then
    -- ไม่อนุมัติ: เอายอดออกจากกักกัน (ของไม่ถูกรับเข้าระบบ) · Lot เป็น "ไม่ผ่าน"
    for quarantine_balance in
      select balance.lot_id, balance.location_id, balance.quantity
      from public.non_po_receipt_lines as line
      join public.v_lot_location_balances as balance on balance.lot_id = line.lot_id
      join public.storage_locations as location on location.id = balance.location_id and location.location_type = 'quarantine'
      where line.receipt_id = target_receipt_id and balance.quantity > 0
    loop
      perform public.record_stock_movement(quarantine_balance.lot_id, 'non_po_rejected', quarantine_balance.location_id,
        null, quarantine_balance.quantity, 'ไม่อนุมัติรับเข้าไม่มี PO', clean_note, device);
    end loop;
    update public.lots set status = 'rejected', status_changed_at = now(), status_changed_by = auth.uid()
    where id in (select lot_id from public.non_po_receipt_lines where receipt_id = target_receipt_id);
  end if;
  update public.non_po_receipts
  set status = case when approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(device), ''), 300), decision_note = clean_note
  where id = target_receipt_id
  returning * into saved_receipt;
  return saved_receipt;
end;
$$;
delete from supabase_migrations.schema_migrations where version = '202612011010';
commit;
