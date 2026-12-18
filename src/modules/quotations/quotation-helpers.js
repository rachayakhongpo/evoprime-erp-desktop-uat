import { POSITIONS } from '../../shared/constants/positions.js';
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';

export const canSeeQuotationPrices = (position) =>
  position === POSITIONS.SALES || canSeeBilling(position);

/**
 * ตัวช่วยใบเสนอราคา (QT) — ฟังก์ชันล้วน เทสต์ได้ · migration ชุด 24
 * กติกาสำคัญ:
 *  - ราคาเก็บเป็นบาทต่อซอง (หน่วยเล็กสุด) ก่อน VAT เหมือนราคาใน PO ลูกค้า · แสดงราคาต่อหน่วยที่เสนอด้วย
 *    ตัวอย่าง: 4.20 บาท/ซอง · 1 ลัง = 900 ซอง → 3,780 บาท/ลัง · 50 ลัง = 189,000 บาท
 *  - ราคาต่อซองต่ำกว่าราคาตกลง หรือยังไม่มีราคาตกลง → ผู้บริหารอนุมัติก่อนส่ง (ฐานข้อมูลบังคับ)
 *  - สถานะที่เห็น: ร่าง · ส่งแล้ว · ลูกค้ายืนยัน · หมดอายุ (ส่งแล้วแต่เลยวันยืนราคา) · ยกเลิก
 */
export const QUOTATION_STATUSES = Object.freeze({
  draft: { label: 'ร่าง', tone: 'purple' },
  sent: { label: 'ส่งแล้ว', tone: 'gold' },
  confirmed: { label: 'ลูกค้ายืนยัน', tone: 'teal' },
  expired: { label: 'หมดอายุ', tone: 'red' },
  cancelled: { label: 'ยกเลิก', tone: 'neutral' },
});

export const PRICE_APPROVAL_LABELS = Object.freeze({
  not_required: null,
  pending: { label: 'รอผู้บริหารอนุมัติ', tone: 'gold' },
  approved: { label: 'อนุมัติแล้ว', tone: 'teal' },
  rejected: { label: 'ไม่อนุมัติ · แก้ไขร่าง', tone: 'red' },
});

/** แท็บหน้ารายการ · key = effective_status ที่กรอง (all = ทั้งหมด) */
export const QUOTATION_TABS = Object.freeze([
  { key: 'all', label: 'ทั้งหมด' },
  { key: 'draft', label: 'ร่าง' },
  { key: 'pending', label: 'รออนุมัติ' },
  { key: 'rejected', label: 'ส่งกลับแก้ไข' },
  { key: 'ready', label: 'พร้อมส่งลูกค้า' },
  { key: 'sent', label: 'รอลูกค้าตอบกลับ' },
  { key: 'confirmed', label: 'เปิด PO / SO แล้ว' },
  { key: 'expired', label: 'หมดอายุ' },
  { key: 'cancelled', label: 'ยกเลิก' },
]);

export const DEFAULT_VALID_DAYS = 30;

const addDays = (dateKey, days) => {
  const date = new Date(`${dateKey}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
};

/** วันยืนราคาเริ่มต้น · ตัวอย่าง: วันนี้ 2026-12-02 → 2027-01-01 (30 วัน) */
export const defaultValidUntil = (todayKey, days = DEFAULT_VALID_DAYS) => addDays(todayKey, days);

const round = (value, digits) => Math.round(value * 10 ** digits) / 10 ** digits;

/**
 * ยอดต่อรายการ · ตัวอย่าง: (50 ลัง, 900 ซอง/ลัง, 4.20 บาท/ซอง)
 *   → { baseUnits: 45000, pricePerLevel: 3780, amount: 189000 }
 */
export function lineTotals({ quantity, baseUnitsPerLevel, unitPrice }) {
  const baseUnits = Number(quantity) * Number(baseUnitsPerLevel);
  return {
    baseUnits,
    pricePerLevel: round(Number(unitPrice) * Number(baseUnitsPerLevel), 4),
    amount: round(baseUnits * Number(unitPrice), 2),
  };
}

/** ยอดรวมทั้งใบ · ตัวอย่าง: ([189,000], VAT 7) → { subtotal: 189000, vat: 13230, total: 202230 } */
export function quotationTotals(amounts, vatPercent = 7) {
  const subtotal = round(
    amounts.reduce((sum, amount) => sum + (Number(amount) || 0), 0),
    2
  );
  const vat = round((subtotal * Number(vatPercent)) / 100, 2);
  return { subtotal, vat, total: round(subtotal + vat, 2) };
}

/**
 * เทียบกับราคาตกลง (บาท/ซอง)
 * ตัวอย่าง: (4.20, 4.50) → ต่ำกว่า 6.67% ต้องอนุมัติ · (4.50, 4.50) → ไม่ต้อง · (4.0, null) → ยังไม่มีราคาตกลง ต้องอนุมัติ
 */
export function checkPrice(unitPrice, agreedUnitPrice) {
  if (agreedUnitPrice === null || agreedUnitPrice === undefined || agreedUnitPrice === '')
    return { needsApproval: true, text: 'ยังไม่มีราคาตกลง — ผู้บริหารอนุมัติก่อนส่ง' };
  const agreed = Number(agreedUnitPrice);
  const price = Number(unitPrice);
  if (price >= agreed) return { needsApproval: false, text: null };
  const percent = agreed > 0 ? round(((agreed - price) / agreed) * 100, 2) : 0;
  return {
    needsApproval: true,
    text: `ต่ำกว่าราคาตกลง ${agreed.toFixed(2)} บาท/ซอง (${percent}%) — ผู้บริหารอนุมัติก่อนส่ง`,
  };
}

/**
 * แถวที่กรอก → รายการส่ง save_quotation() (แถวว่างทั้งแถวข้าม)
 * ตัวอย่าง: [{ skuId:'a', quantity:'50', level:'3', unitPrice:'4.2' }] → [{ sku_id:'a', quantity:50, packaging_level:3, unit_price:4.2 }]
 * ชุด 26: วางแผน (withPrice = false) กรอกจำนวน/กำหนดส่งอย่างเดียว → unit_price = null (การเงินใส่ราคาทีหลัง)
 */
export function readQuotationRows(rawRows, { withPrice = true } = {}) {
  const items = [];
  for (const [index, row] of rawRows.entries()) {
    if (!row.skuId && !row.quantity && !row.unitPrice) continue;
    const label = `รายการที่ ${index + 1}`;
    const quantity = Number(row.quantity);
    const unitPrice = row.unitPrice === '' || row.unitPrice === null ? NaN : Number(row.unitPrice);
    if (!row.skuId) return { items, errorMessage: `${label}: เลือก SKU` };
    if (!Number.isInteger(quantity) || quantity <= 0)
      return { items, errorMessage: `${label}: จำนวนต้องเป็นจำนวนเต็มมากกว่า 0` };
    if (!row.level) return { items, errorMessage: `${label}: เลือกหน่วย` };
    if (withPrice && !(unitPrice >= 0)) return { items, errorMessage: `${label}: กรอกราคาต่อซอง` };
    items.push({
      sku_id: row.skuId,
      quantity,
      packaging_level: Number(row.level),
      unit_price: withPrice ? unitPrice : null,
      requested_delivery_date: row.deliveryDate || null,
      notes: row.notes || null,
    });
  }
  return { items, errorMessage: items.length ? null : 'เพิ่มอย่างน้อย 1 รายการ' };
}

/**
 * ปุ่มที่ทำได้ตามสถานะ/ตำแหน่ง
 * ตัวอย่าง: ร่าง + การเงิน → แก้ · ส่ง · ยกเลิก · พิมพ์ · คัดลอก
 *          ร่าง + วางแผน → แก้ · พิมพ์ · คัดลอก (ส่ง/ยืนยัน/ยกเลิก = ผู้บริหาร/การเงิน)
 *          รออนุมัติ + ผู้บริหาร → อนุมัติ/ไม่อนุมัติราคา
 *          ลูกค้ายืนยัน + ผู้บริหาร → อัปเดตราคาตกลง SKU เป็นราคาในใบ
 *          ใดๆ + พนักงานบัญชี (ชุด 27) → พิมพ์อย่างเดียว (ทำ/ส่ง = หัวหน้าบัญชี/ผู้บริหาร)
 */
export function quotationActions(quotation, { isExecutive, canManage = true, canDraft = true }) {
  const status = quotation.effective_status ?? quotation.status;
  const pending = quotation.status === 'draft' && quotation.price_approval_status === 'pending';
  return {
    edit: canDraft && quotation.status === 'draft' && !pending,
    submit:
      canManage &&
      quotation.status === 'draft' &&
      quotation.price_approval_status === 'not_required',
    send:
      canManage && quotation.status === 'draft' && quotation.price_approval_status === 'approved',
    decidePrice: pending && isExecutive,
    confirm: canManage && status === 'sent',
    cancel: canManage && ['draft', 'sent'].includes(quotation.status),
    print: quotation.status !== 'cancelled',
    copy: canDraft,
    applyPrices: isExecutive && quotation.status === 'confirmed',
  };
}

/** คำถามผู้บริหารหลังลูกค้ายืนยัน (คำตอบ PR #31 ข้อ 4 — ไม่อัตโนมัติ) */
export const APPLY_PRICE_QUESTION = 'อัปเดตราคาตกลง SKU นี้เป็นราคาในใบไหม?';

export const salesDocumentKind = (quotation) =>
  quotation?.document_number?.startsWith('PI-') ? 'pi' : 'qt';

export const salesDocumentTitle = (quotation) =>
  salesDocumentKind(quotation) === 'pi' ? 'Pro Forma Invoice (PI)' : 'ใบเสนอราคา (QT)';
