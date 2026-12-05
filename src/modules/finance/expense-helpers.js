/**
 * ตัวช่วยค่าใช้จ่าย/เจ้าหนี้ (ฟังก์ชันล้วน เทสต์ได้) — เฟส 3.5 ชุด B
 * ทำอะไร: ตัวเลือก VAT / หัก ณ ที่จ่าย (ตามแม่แบบ FlowAccount) · คำนวณยอดตัวอย่างก่อนบันทึก (สูตรเดียวกับ save_expense_lines)
 *         · ป้ายสถานะค้างจ่าย/เกินกำหนด
 * กติกาสำคัญ: ยอดจริงคำนวณที่ฐานข้อมูล · ปัดทีละบรรทัด 2 ตำแหน่ง
 */
export const EXPENSE_VAT_TYPES = ['7%', '0%', 'ยกเว้นภาษี'];
export const WITHHOLDING_FORMS = ['ภงด 3', 'ภงด 53'];
export const WITHHOLDING_RATES = [0.75, 1, 2, 3, 5, 10, 15];
// ชีต "ประเภทเงินได้" ของ Template-Import-Expense.xlsx (ข้อ 1–6) — ต้องตรงทุกตัวอักษร
export const INCOME_TYPES = [
  '1. เงินเดือน ค่าจ้าง เบี้ยเลี้ยง โบนัส ฯลฯ ตามมาตรา 40(1)',
  '2. ค่าธรรมเนียม ค่านายหน้า ฯลฯ ตามมาตรา 40(2)',
  '3. ค่าแห่งลิขสิทธิ์ ฯลฯ ตามมาตรา 40(3)',
  '4. (ก) ค่าดอกเบี้ย ฯลฯ ตามมาตรา 40(4)(ก)',
  '4. (ข)(1.1) กิจการที่ต้องเสียภาษีเงินได้นิติบุคคลในอัตราร้อยละ 25 ของกำไรสุทธิ',
  '4. (ข)(1.2) กิจการที่ต้องเสียภาษีเงินได้นิติบุคคลในอัตราร้อยละ 20 ของกำไรสุทธิ',
  '4. (ข)(1.3) กิจการที่ต้องเสียภาษีเงินได้นิติบุคคลในอัตราอื่น ของกำไรสุทธิ (กรุณาระบุ)',
  '4. (ข)(2.1) กำไรสุทธิของกิจการที่ได้รับยกเว้นเงินได้นิติบุคคล',
  '4. (ข)(2.2) เงินปันผลหรือเงินส่วนแบ่งของกำไรที่ได้รับยกเว้นฯ',
  '4. (ข)(2.3) กำไรสุทธิส่วนที่ได้หักผลขาดทุนสุทธิยกมาไม่เกิน 5 ปี',
  '4. (ข)(2.4) กำไรที่รับทางบัญชีโดยวิธีส่วนได้เสีย (equity method)',
  '4. (ข)(2.5) อื่นๆ (กรุณาระบุ)',
  '5. การจ่ายเงินได้ที่ต้องหักภาษี ณ ที่จ่ายตามคำสั่งกรมสรรพากรฯ',
  '6. อื่นๆ (กรุณาระบุ)',
];
/** ประเภทเงินได้ที่ต้องมีคำอธิบาย: ข้อ 6 · 4(ข)(1.3) · 4(ข)(2.5) */
export const needsIncomeDescription = (incomeType) =>
  /^6\.|^4\. \(ข\)\(1\.3\)|^4\. \(ข\)\(2\.5\)/.test(String(incomeType ?? ''));

export const PAYABLE_STATES = Object.freeze({
  pending_approval: { label: 'รออนุมัติ', tone: 'gold' },
  open: { label: 'ค้างจ่าย', tone: 'purple' },
  due_soon: { label: 'ครบกำหนดใน 7 วัน', tone: 'gold' },
  overdue: { label: 'เกินกำหนด', tone: 'red' },
  partially_paid: { label: 'จ่ายบางส่วน', tone: 'purple' },
  paid: { label: 'จ่ายแล้ว', tone: 'teal' },
  rejected: { label: 'ไม่อนุมัติ', tone: 'red' },
  cancelled: { label: 'ยกเลิก', tone: 'neutral' },
});

const round2 = (value) => Math.round((Number(value) + Number.EPSILON) * 100) / 100;

/**
 * ยอดตัวอย่าง · ตัวอย่าง: ขนส่ง 1 × 1,000 VAT 7% หัก 1% → { subtotal 1000, vat 70, total 1070, withholding 10, net 1060 }
 * @param {{ quantity, unit_price, discount, vat_type, withholding_rate }[]} lines
 */
export function computeExpenseTotals(lines) {
  let subtotal = 0;
  let vat = 0;
  let withholding = 0;
  for (const line of lines) {
    const amount =
      round2(Number(line.quantity ?? 1) * Number(line.unit_price || 0)) -
      Number(line.discount || 0);
    subtotal += amount;
    if (line.vat_type === '7%') vat += round2(amount * 0.07);
    if (line.withholding_rate)
      withholding += round2((amount * Number(line.withholding_rate)) / 100);
  }
  subtotal = round2(subtotal);
  vat = round2(vat);
  withholding = round2(withholding);
  return {
    subtotal,
    vat,
    total: round2(subtotal + vat),
    withholding,
    net: round2(subtotal + vat - withholding),
  };
}

/** ตรวจบรรทัดก่อนส่ง (ฐานข้อมูลตรวจซ้ำ) · คืนข้อความผิด หรือ null */
export function validateExpenseLine(line, index) {
  const label = `รายการที่ ${index + 1}`;
  if (!line.category_id) return `${label}: เลือกหมวด`;
  if (!String(line.description ?? '').trim()) return `${label}: ใส่รายละเอียด`;
  if (!(Number(line.unit_price) >= 0) || line.unit_price === '') return `${label}: ใส่ราคาต่อหน่วย`;
  if (Number(line.quantity ?? 1) < 0) return `${label}: จำนวนห้ามติดลบ`;
  if ([...String(line.unit ?? '')].length > 10) return `${label}: หน่วยไม่เกิน 10 ตัวอักษร`;
  if (
    Number(line.discount || 0) > round2(Number(line.quantity ?? 1) * Number(line.unit_price || 0))
  )
    return `${label}: ส่วนลดเกินราคารวม`;
  const withholdingParts = [line.withholding_form, line.income_type, line.withholding_rate].filter(
    Boolean
  ).length;
  if (withholdingParts && withholdingParts < 3)
    return `${label}: หัก ณ ที่จ่ายต้องครบ (แบบฟอร์ม ประเภทเงินได้ อัตรา)`;
  if (
    needsIncomeDescription(line.income_type) &&
    !String(line.income_type_description ?? '').trim()
  )
    return `${label}: ประเภทเงินได้นี้ต้องมีคำอธิบาย`;
  return null;
}

/** แท็บหน้ารายการค่าใช้จ่าย · payable_state จาก v_expenses */
export const EXPENSE_TABS = [
  { key: 'pending', label: 'รออนุมัติ', states: ['pending_approval'] },
  { key: 'open', label: 'ค้างจ่าย', states: ['open', 'due_soon', 'overdue'] },
  { key: 'paid', label: 'จ่ายแล้ว', states: ['paid'] },
  { key: 'closed', label: 'ไม่อนุมัติ/ยกเลิก', states: ['rejected', 'cancelled'] },
  { key: 'aging', label: 'อายุหนี้ Supplier' },
  { key: 'returns', label: 'คืนของรอปรับบิล' },
];

/** ช่วงเดือน · ตัวอย่าง: '2026-02' → { start: '2026-02-01', end: '2026-02-28' } */
export function monthRange(month) {
  const [year, monthNumber] = month.split('-').map(Number);
  const last = new Date(Date.UTC(year, monthNumber, 0)).getUTCDate();
  return { start: `${month}-01`, end: `${month}-${String(last).padStart(2, '0')}` };
}

/**
 * อนุมัติจ่าย (ชุด 27) — สำเนาฝั่งหน้าจอของ payment_approval_error() ในฐานข้อมูล (ฐานข้อมูลตรวจซ้ำเสมอ)
 * บิลที่รออนุมัติจ่าย = ค้างจ่าย/จ่ายบางส่วน และยังไม่มีผู้อนุมัติจ่าย
 * (ยังไม่ได้รัน SQL ชุด 27 → ไม่มีคอลัมน์ payment_approved_at → ไม่ถือว่ารอ)
 */
export function needsPaymentApproval(expense) {
  return (
    ['approved', 'partially_paid'].includes(expense?.status) &&
    expense.payment_approved_at === null &&
    !expense.payment_rejected_at
  );
}

/**
 * ไม่อนุมัติจ่าย (ชุด 27) — บันทึกจ่ายไม่ได้จนกว่าคนในบัญชีแก้แล้วกด "ส่งขออนุมัติใหม่"
 * ตัวอย่าง: EXP-2026-0010 ถูกไม่อนุมัติ เหตุผล "ยอดไม่ตรงใบกำกับ" → true
 */
export function isPaymentRejected(expense) {
  return (
    ['approved', 'partially_paid'].includes(expense?.status) &&
    Boolean(expense?.payment_rejected_at)
  );
}

/**
 * จ่ายค่าอะไร (บนการ์ดอนุมัติจ่าย) · คำอธิบายบิลก่อน ไม่มีก็ใช้ชื่อหมวด
 * ตัวอย่าง: { description: null, category_names: 'ค่าขนส่ง' } → 'ค่าขนส่ง'
 */
export function paymentPurposeText(expense) {
  return expense?.description || expense?.category_names || 'ไม่ระบุรายการ';
}

/**
 * ตำแหน่งนี้อนุมัติจ่ายบิลนี้ได้ไหม · ตัวอย่าง วงเงิน 50,000:
 *  - ผู้บริหาร → ทุกบิล
 *  - หัวหน้าบัญชี → บิลระดับ 'chief_accountant' (ไม่เกินวงเงิน) ที่ไม่ได้บันทึกเอง · บิล 64,200 → ไม่ได้
 *  - พนักงานบัญชี/ตำแหน่งอื่น → ไม่ได้
 */
export function canApprovePayment(positionCode, expense, profileId) {
  if (positionCode === 'executive') return true;
  if (positionCode !== 'chief_accountant') return false;
  if (expense?.payment_approval_level === 'executive') return false;
  return !(expense?.source === 'manual' && expense?.created_by === profileId);
}

/** ข้อความสถานะอนุมัติจ่าย · ตัวอย่าง: "อนุมัติจ่ายโดย สมศรี 3 ธ.ค. 69 14:05 · มือถือหัวหน้าบัญชี" */
export function paymentApprovalText(expense, formatDateTime) {
  if (isPaymentRejected(expense))
    return [
      `ไม่อนุมัติจ่ายโดย ${expense.payment_rejected_by_name ?? '-'} ${formatDateTime(expense.payment_rejected_at)}`,
      expense.payment_rejection_device,
      `เหตุผล: ${expense.payment_rejection_reason ?? '-'}`,
    ]
      .filter(Boolean)
      .join(' · ');
  if (expense?.payment_approved_at)
    return [
      `อนุมัติจ่ายโดย ${expense.payment_approved_by_name ?? '-'} ${formatDateTime(expense.payment_approved_at)}`,
      expense.payment_approval_device,
      expense.payment_approval_note,
    ]
      .filter(Boolean)
      .join(' · ');
  if (needsPaymentApproval(expense))
    return expense.payment_approval_level === 'executive'
      ? 'รออนุมัติจ่าย — เกินวงเงินหัวหน้าบัญชี ผู้บริหารอนุมัติเท่านั้น'
      : 'รออนุมัติจ่าย — หัวหน้าบัญชีหรือผู้บริหารอนุมัติ';
  return null;
}
