/**
 * ตัวช่วยการเงินเบื้องต้น (ฟังก์ชันล้วน เทสต์ได้) — ยกจากระบบเดิม v1.11 shipmentAmounts/shipmentPayStatus
 * ทำอะไร: ยอดเงินใบวางบิล (ปัดทีละบรรทัด + VAT) · วันครบกำหนด · สถานะเงิน · วิธีรับเงิน
 * กติกาสำคัญ: ยอดจริงคำนวณที่ฐานข้อมูล (create_billing_note) — ที่นี่ใช้แสดงตัวอย่างก่อนกดสร้าง
 *             ใบวางบิลยังไม่ใช่เอกสารภาษี (สำนักงานบัญชีออกใบกำกับภาษี)
 */
export const VAT_CHOICES = [
  { value: 7, label: 'VAT 7%' },
  { value: 0, label: 'ไม่มี VAT (0%)' },
];

export const PAYMENT_METHODS = [
  { value: 'transfer', label: 'โอน' },
  { value: 'cash', label: 'เงินสด' },
  { value: 'cheque', label: 'เช็ค' },
  { value: 'other', label: 'อื่น ๆ' },
];

export const PAYMENT_STATES = Object.freeze({
  billed: { label: 'วางบิลแล้ว', tone: 'purple' },
  partially_paid: { label: 'รับบางส่วน', tone: 'purple' },
  due_soon: { label: 'ครบกำหนดใน 7 วัน', tone: 'gold' },
  overdue: { label: 'เกินกำหนด', tone: 'red' },
  paid: { label: 'รับเงินแล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'neutral' },
});

const round2 = (value) => Math.round((Number(value) + Number.EPSILON) * 100) / 100;

/**
 * ยอดใบวางบิล · ตัวอย่าง: [{base_units: 45000, unit_price: 4.5}] VAT 7 → 202,500 + 14,175 = 216,675
 * @param {{ base_units: number, unit_price: number|null }[]} lines
 * @returns {{ subtotal: number, vat: number, total: number, missingPrice: number }}
 */
export function billingAmounts(lines, vatPercent) {
  let subtotal = 0;
  let missingPrice = 0;
  for (const line of lines) {
    if (line.unit_price === null || line.unit_price === undefined || line.unit_price === '') {
      missingPrice += 1;
      continue;
    }
    subtotal += round2(Number(line.base_units) * Number(line.unit_price));
  }
  subtotal = round2(subtotal);
  const vat = round2((subtotal * Number(vatPercent)) / 100);
  return { subtotal, vat, total: round2(subtotal + vat), missingPrice };
}

/** วันครบกำหนด = วันวางบิล + เครดิต · ตัวอย่าง: ('2026-12-01', 30) → '2026-12-31' */
export function dueDateFrom(billedOn, creditDays) {
  const date = new Date(`${billedOn}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + Number(creditDays || 0));
  return date.toISOString().slice(0, 10);
}

/** ข้อความวันครบกำหนด · ตัวอย่าง: -10 → "เกินกำหนด 10 วัน" · 0 → "ครบกำหนดวันนี้" · 5 → "อีก 5 วัน" */
export function dueText(daysUntilDue) {
  const days = Number(daysUntilDue);
  if (days < 0) return `เกินกำหนด ${-days} วัน`;
  if (days === 0) return 'ครบกำหนดวันนี้';
  return `อีก ${days} วัน`;
}
