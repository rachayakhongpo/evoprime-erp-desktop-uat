-- =====================================================================
-- Migration 20: ซื้อเงินสดด่วน → อัปเดต "ราคาซื้อล่าสุด" ของสาร (คำตอบคำถาม PR #10 ข้อ 2 แบบ ข)
-- ทำอะไร: decide_non_po_receipt() เมื่ออนุมัติใบรับเข้าไม่มี PO เหตุผล "ซื้อเงินสดด่วน" ที่กรอกต้นทุนต่อหน่วยไว้
--         → เพิ่มราคา last_purchase ของสาร (ที่มา "จาก NR-2026-0003 (ซื้อเงินสด)") ใช้ในต้นทุน BOM แบบราคาซื้อล่าสุด
-- กติกาสำคัญ: เหตุผลอื่น (ยกยอดตั้งต้น · ตัวอย่าง · คืนจากลูกค้า · อื่น ๆ) ไม่ใช่ราคาซื้อ → ไม่อัปเดต
--             อัปเดตหลังผู้จัดการ/ผู้บริหารอนุมัติเท่านั้น · ไม่กรอกต้นทุน = ไม่อัปเดต
-- ตัวอย่าง: ซื้อ M-0042 เงินสด 25 kg ต้นทุน 48 บาท/kg → อนุมัติ → ราคาซื้อล่าสุด M-0042 = 48
-- Rollback: supabase/rollbacks/202612011010_cash_purchase_last_price.rollback.sql
-- =====================================================================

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
  -- ซื้อเงินสดด่วน: อนุมัติแล้วต้นทุนต่อหน่วยเป็น "ราคาซื้อล่าสุด" ของสาร (คำตอบ PR #10 ข้อ 2 แบบ ข)
  if approve and saved_receipt.reason_code = 'cash_purchase' then
    insert into public.material_prices (material_id, supplier_id, price_type, unit_price, effective_from, notes)
    select line.material_id, saved_receipt.supplier_id, 'last_purchase', cost.unit_cost,
           (now() at time zone 'Asia/Bangkok')::date, 'จาก ' || saved_receipt.document_number || ' (ซื้อเงินสด)'
    from public.non_po_receipt_lines as line
    join public.lot_unit_costs as cost on cost.lot_id = line.lot_id
    where line.receipt_id = target_receipt_id;
  end if;
  update public.non_po_receipts
  set status = case when approve then 'approved' else 'rejected' end, decided_at = now(), decided_by = auth.uid(),
      decision_device = left(nullif(btrim(device), ''), 300), decision_note = clean_note
  where id = target_receipt_id
  returning * into saved_receipt;
  return saved_receipt;
end;
$$;
