/**
 * ตัวช่วยใบแจ้งหนี้ (IV) · ใบเสร็จ (RC) · มัดจำ/งวด (ฟังก์ชันล้วน เทสต์ได้) — migration ชุด 26
 * กติกาสำคัญ (ยอดจริงคำนวณที่ฐานข้อมูล — ที่นี่ใช้แสดงตัวอย่างก่อนกดและจัดการหน้าจอ):
 *  - งวดล่วงหน้า = ยอด PO ก่อน VAT × % · ตัวอย่าง: PO 100,000 มัดจำ 30% → 30,000 + VAT 7% = 32,100
 *  - ใบแจ้งหนี้ตามใบส่งของ หักงวดล่วงหน้าตามสัดส่วน: ค่าสินค้า × (งวดที่ออกใบแล้ว ÷ ยอด PO) ไม่เกินที่ยังไม่หัก
 *    ใบที่ทำให้ PO ออกใบครบ → หักที่เหลือทั้งหมด
 *    ตัวอย่าง: PO 100,000 งวดล่วงหน้า 50,000 · ส่ง 50,000 → หัก 25,000 · ส่งที่เหลือ 50,000 → หัก 25,000
 *  - ใบเสร็จ 1 ใบตัดได้หลายใบแจ้งหนี้ (ของลูกค้าเดียวกัน) · กรอกยอดรวม → ตัดใบเก่าสุดก่อน
 *  - ใบแจ้งหนี้/ใบเสร็จ ไม่ใช่ใบกำกับภาษี (สำนักงานบัญชีออกใน FlowAccount)
 */
export const INVOICE_TYPES = Object.freeze({
  deposit: { label: 'มัดจำ', tone: 'gold' },
  pre_delivery: { label: 'งวดก่อนส่ง', tone: 'purple' },
  delivery: { label: 'ตามใบส่งของ', tone: 'teal' },
});

/** สถานะเงินของใบแจ้งหนี้ (v_invoices.payment_state) */
export const INVOICE_STATES = Object.freeze({
  issued: { label: 'รอรับเงิน', tone: 'purple' },
  partially_paid: { label: 'รับบางส่วน', tone: 'purple' },
  due_soon: { label: 'ครบกำหนดใน 7 วัน', tone: 'gold' },
  overdue: { label: 'เกินกำหนด', tone: 'red' },
  paid: { label: 'รับเงินแล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'neutral' },
});

/** สถานะมัดจำต่อ PO (customer_po_deposit_state) */
export const DEPOSIT_STATES = Object.freeze({
  disabled: { label: 'ปิดการเตือนมัดจำ', tone: 'neutral' },
  not_required: { label: 'ไม่มีมัดจำ', tone: 'neutral' },
  not_invoiced: { label: 'ยังไม่ออกใบแจ้งหนี้มัดจำ', tone: 'red' },
  unpaid: { label: 'มัดจำยังไม่เข้า', tone: 'red' },
  paid: { label: 'มัดจำเข้าแล้ว', tone: 'teal' },
});

const round2 = (value) => Math.round((Number(value) + Number.EPSILON) * 100) / 100;

/**
 * ยอดงวด (ก่อน VAT / VAT / รวม) · ตัวอย่าง: (100000, 30, 7) → { amount: 30000, vat: 2100, total: 32100 }
 */
export function installmentAmounts(orderSubtotal, percent, vatPercent = 7) {
  const amount = round2((Number(orderSubtotal) * Number(percent)) / 100);
  const vat = round2((amount * Number(vatPercent)) / 100);
  return { amount, vat, total: round2(amount + vat) };
}

/**
 * ตัวอย่างยอดหักงวดล่วงหน้าในใบแจ้งหนี้ตามใบส่งของ (เหมือน create_delivery_invoice)
 * @param {{ deliveredGoods: number, orderSubtotal: number, advanceInvoiced: number, advanceDeducted: number, isFinal: boolean }} input
 * ตัวอย่าง: (50,000 · PO 100,000 · ล่วงหน้า 50,000 · หักแล้ว 0 · ไม่ใช่ใบสุดท้าย) → 25,000
 */
export function advanceDeductionPreview({
  deliveredGoods,
  orderSubtotal,
  advanceInvoiced,
  advanceDeducted,
  isFinal,
}) {
  const remaining = round2(Number(advanceInvoiced) - Number(advanceDeducted));
  if (!(remaining > 0)) return 0;
  let deduction = Math.min(remaining, Number(deliveredGoods));
  if (!isFinal && Number(orderSubtotal) > 0)
    deduction = Math.min(
      deduction,
      round2((Number(deliveredGoods) * Number(advanceInvoiced)) / Number(orderSubtotal))
    );
  return round2(Math.max(deduction, 0));
}

/**
 * กรอกยอดรับรวม → ตัดใบแจ้งหนี้เก่าสุดก่อน (ครบกำหนดก่อน → เลขก่อน)
 * ตัวอย่าง: รับ 30,000 · [IV-1 คงเหลือ 21,400, IV-2 คงเหลือ 26,750] → [21,400, 8,600]
 * @returns {{ invoice_id: string, amount: number }[]} เฉพาะใบที่ได้ยอด > 0
 */
export function allocateOldestFirst(totalAmount, invoices) {
  let left = round2(totalAmount);
  const sorted = [...invoices].sort(
    (a, b) =>
      String(a.due_date).localeCompare(String(b.due_date)) ||
      String(a.document_number).localeCompare(String(b.document_number))
  );
  const allocations = [];
  for (const invoice of sorted) {
    if (!(left > 0)) break;
    const amount = round2(Math.min(left, Number(invoice.outstanding_amount)));
    if (amount > 0) allocations.push({ invoice_id: invoice.id, amount });
    left = round2(left - amount);
  }
  return allocations;
}

/**
 * อ่านแถวรับเงินต่อใบ → allocations ส่ง record_receipt() + ตรวจก่อนส่ง
 * rows: [{ invoice, amount, withholding }] (ค่าที่กรอก เป็นข้อความได้)
 * ตัวอย่าง: [{ invoice: {document_number:'IV-1', outstanding_amount: 26750}, amount: '26000', withholding: '750' }]
 *   → { allocations: [{ invoice_id, amount: 26000, withholding_amount: 750 }], total: 26000, withheld: 750 }
 */
export function readReceiptRows(rows, note = '') {
  const allocations = [];
  let total = 0;
  let withheld = 0;
  for (const row of rows) {
    const amount = round2(Number(row.amount || 0));
    const withholding = round2(Number(row.withholding || 0));
    if (amount < 0 || withholding < 0)
      return { errorMessage: `${row.invoice.document_number}: ยอดต้องไม่ติดลบ` };
    if (amount + withholding === 0) continue;
    if (round2(amount + withholding) > round2(row.invoice.outstanding_amount))
      return {
        errorMessage: `${row.invoice.document_number}: ยอดเกินคงเหลือ (${row.invoice.outstanding_amount})`,
      };
    allocations.push({ invoice_id: row.invoice.id, amount, withholding_amount: withholding });
    total = round2(total + amount);
    withheld = round2(withheld + withholding);
  }
  if (!allocations.length) return { errorMessage: 'กรอกยอดรับอย่างน้อย 1 ใบ' };
  if (withheld > 0 && !String(note).trim())
    return { errorMessage: 'มีหัก ณ ที่จ่าย — ใส่หมายเหตุ (เช่น เลขหนังสือรับรอง 3%)' };
  return { allocations, total, withheld, errorMessage: null };
}

/** ปุ่มที่ทำได้ของใบแจ้งหนี้ (ผู้บริหาร/การเงิน) */
export function invoiceActions(invoice) {
  const open = ['issued', 'partially_paid'].includes(invoice.status);
  return {
    receive: open,
    cancel:
      invoice.status === 'issued' && !invoice.billing_note_id && !invoice.flowaccount_export_id,
    addToBillingNote: open && !invoice.billing_note_id,
  };
}

/**
 * ข้อความเงื่อนไขชำระ · ตัวอย่าง: (30, 20, 30) → "มัดจำ 30% · ก่อนส่ง 20% · ที่เหลือเครดิต 30 วัน"
 */
export function paymentTermsText(terms) {
  if (!terms) return 'ยังไม่ตั้งเงื่อนไขชำระ';
  const parts = [];
  if (Number(terms.deposit_percent) > 0) parts.push(`มัดจำ ${Number(terms.deposit_percent)}%`);
  if (Number(terms.pre_delivery_percent) > 0)
    parts.push(`ก่อนส่ง ${Number(terms.pre_delivery_percent)}%`);
  const credit = Number(terms.credit_days) > 0 ? `เครดิต ${terms.credit_days} วัน` : 'ชำระทันที';
  parts.push(parts.length ? `ที่เหลือ${credit}` : credit);
  return parts.join(' · ');
}

/** ตรวจเงื่อนไขชำระที่กรอก · ตัวอย่าง: (60, 50, 30) → ข้อความผิด · (30, 20, 30) → null */
export function validatePaymentTerms(depositPercent, preDeliveryPercent, creditDays) {
  const deposit = Number(depositPercent);
  const pre = Number(preDeliveryPercent);
  const credit = Number(creditDays);
  if (![deposit, pre, credit].every(Number.isFinite)) return 'กรอกตัวเลขให้ครบ';
  if (deposit < 0 || pre < 0 || deposit + pre > 100)
    return 'มัดจำ + งวดก่อนส่ง ต้องอยู่ระหว่าง 0–100%';
  if (credit < 0 || !Number.isInteger(credit)) return 'เครดิตต้องเป็นจำนวนวันเต็ม ไม่ติดลบ';
  return null;
}

/**
 * การ์ด "มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต" (งานของฉัน) — แถวจาก v_deposit_holds (ไม่มียอดเงิน)
 * เห็น: ผู้บริหาร · ผู้จัดการ · วางแผน · ผลิต · บัญชี 2 ระดับ (บัญชีมีการ์ด "ออกใบแจ้งหนี้มัดจำ" แยก)
 */
export const DEPOSIT_HOLD_POSITIONS = Object.freeze([
  'executive',
  'factory_manager',
  'planner',
  'production',
  'finance',
  'chief_accountant',
]);

export function buildDepositHoldTasks(positionCode, holds) {
  if (!DEPOSIT_HOLD_POSITIONS.includes(positionCode) || !holds?.length) return [];
  const tasks = [
    {
      key: 'deposit-hold',
      title: `มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต (${holds.length})`,
      description: holds
        .slice(0, 3)
        .map(
          (hold) =>
            `${hold.customer_po_number} ${hold.customer_name}${hold.production_order_numbers ? ` → ${hold.production_order_numbers}` : ''}`
        )
        .join(' · '),
      chip: { text: 'ยังไม่เริ่มผลิต', tone: 'red' },
      href: `#/customer-pos/${holds[0].customer_po_id}`,
      actionText: holds.length > 1 ? 'ดู PO แรก →' : 'ดู PO →',
    },
  ];
  const notInvoiced = holds.filter((hold) => hold.deposit_state === 'not_invoiced');
  if (['executive', 'finance', 'chief_accountant'].includes(positionCode) && notInvoiced.length)
    tasks.push({
      key: 'deposit-invoice',
      title: `ออกใบแจ้งหนี้มัดจำ (${notInvoiced.length})`,
      description: notInvoiced
        .slice(0, 3)
        .map((hold) => `${hold.customer_po_number} ${hold.customer_name}`)
        .join(' · '),
      chip: { text: 'ออกใบแจ้งหนี้', tone: 'gold' },
      href: `#/customer-pos/${notInvoiced[0].customer_po_id}`,
      actionText: 'ออกใบแจ้งหนี้มัดจำ →',
    });
  return tasks;
}

/** ข้อความแถบเตือนบนใบสั่งผลิต · ตัวอย่าง: { deposit_state: 'unpaid', customer_po_number: 'CPO-1' } */
export function depositHoldBanner(hold) {
  if (!hold) return null;
  return `${DEPOSIT_STATES[hold.deposit_state]?.label ?? 'มัดจำยังไม่เข้า'} (${hold.customer_po_number}) — ยังไม่เริ่มผลิต รอการเงินยืนยันรับมัดจำ`;
}

const THAI_DIGITS = ['', 'หนึ่ง', 'สอง', 'สาม', 'สี่', 'ห้า', 'หก', 'เจ็ด', 'แปด', 'เก้า'];
const THAI_PLACES = ['', 'สิบ', 'ร้อย', 'พัน', 'หมื่น', 'แสน'];

/** อ่านเลขจำนวนเต็ม (ไม่เกิน 6 หลัก/ชุด) เป็นคำไทย · ตัวอย่าง: 21 → "ยี่สิบเอ็ด" · 11 → "สิบเอ็ด" */
function readThaiGroup(number, afterMillion = false) {
  const digits = String(number).split('').map(Number);
  let text = '';
  digits.forEach((digit, index) => {
    const place = digits.length - index - 1;
    if (digit === 0) return;
    if (place === 1 && digit === 1) text += 'สิบ';
    else if (place === 1 && digit === 2) text += 'ยี่สิบ';
    else if (place === 0 && digit === 1 && (digits.length > 1 || afterMillion)) text += 'เอ็ด';
    else text += THAI_DIGITS[digit] + THAI_PLACES[place];
  });
  return text;
}

function readThaiInteger(number) {
  if (number === 0) return 'ศูนย์';
  const millions = Math.floor(number / 1000000);
  const rest = number % 1000000;
  return (
    (millions ? readThaiInteger(millions) + 'ล้าน' : '') +
    (rest ? readThaiGroup(rest, millions > 0) : '')
  );
}

/**
 * จำนวนเงินเป็นตัวอักษร (ใบเสร็จ/ใบแจ้งหนี้ A4)
 * ตัวอย่าง: 32100 → "สามหมื่นสองพันหนึ่งร้อยบาทถ้วน" · 26750.5 → "สองหมื่นหกพันเจ็ดร้อยห้าสิบบาทห้าสิบสตางค์"
 *          1,000,001 → "หนึ่งล้านเอ็ดบาทถ้วน"
 */
export function bahtText(amount) {
  const satang = Math.round(Math.abs(Number(amount)) * 100);
  const baht = Math.floor(satang / 100);
  const fraction = satang % 100;
  if (baht === 0 && fraction) return readThaiInteger(fraction) + 'สตางค์';
  return readThaiInteger(baht) + 'บาท' + (fraction ? readThaiInteger(fraction) + 'สตางค์' : 'ถ้วน');
}
