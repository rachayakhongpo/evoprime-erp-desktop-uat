import { thaiDateKey } from '../../shared/utils/thai-format.js';
/**
 * ตัวช่วยใบเบิก / รับเข้าไม่มี PO (ฟังก์ชันล้วน เทสต์ได้)
 * กติกาสำคัญ: ใบเบิกแสดงสารเป็น Code เท่านั้น (Blueprint 11.2) · ตัวเลขทุกตัวมาจากฐานข้อมูล
 */
import { formatNumber } from '../../shared/utils/thai-format.js';

export const REQUISITION_STATUSES = Object.freeze({
  requested: { label: 'รอจ่าย', tone: 'gold' },
  partially_delivered: { label: 'ส่งมอบบางส่วน', tone: 'gold' },
  delivered: { label: 'ส่งมอบแล้ว รอรับ', tone: 'purple' },
  received: { label: 'รับแล้ว', tone: 'teal' },
  disputed: { label: 'รับไม่ตรง', tone: 'red' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
});

export const ISSUE_STATUSES = Object.freeze({
  none: { label: 'ยังไม่เบิก', tone: 'neutral' },
  partial: { label: 'เบิกบางส่วน', tone: 'gold' },
  complete: { label: 'เบิกครบ', tone: 'teal' },
});

export const NON_PO_REASONS = [
  { value: 'opening_balance', label: 'ยกยอดตั้งต้นจากระบบเดิม' },
  { value: 'supplier_sample', label: 'ตัวอย่างจาก Supplier' },
  { value: 'cash_purchase', label: 'ซื้อเงินสดด่วน' },
  { value: 'customer_return', label: 'คืนจากลูกค้า' },
  { value: 'other', label: 'อื่น ๆ (ระบุ)' },
];

export const APPROVAL_STATUSES = Object.freeze({
  pending_approval: { label: 'รออนุมัติ', tone: 'gold' },
  approved: { label: 'อนุมัติแล้ว', tone: 'teal' },
  rejected: { label: 'ไม่อนุมัติ', tone: 'red' },
});

/** ยกยอดตั้งต้น = หลายรายการในใบเดียว · เหตุผลอื่น = 1 รายการ */
export const allowsMultipleItems = (reasonCode) => reasonCode === 'opening_balance';

/**
 * ส่วนเกิน/ขาดของรายการเบิก (mockup 06)
 * ตัวอย่าง: ต้องการ 367.2 จ่ายแล้ว 0 กำลังจ่าย 375 → "เบิกเกิน 7.8 kg · ส่วนเกินจะอยู่ใน WIP-MO-2026-0004"
 *          ต้องการ 367.2 จ่าย 300 → "ยังขาด 67.2 kg (จ่ายเพิ่มจาก Lot ถัดไปได้)"
 */
export function describePickBalance({ required, pickedBefore = 0, pickingNow = 0, unit, wipCode }) {
  const total = Number(pickedBefore) + Number(pickingNow);
  const difference = Math.round((total - Number(required)) * 10000) / 10000;
  if (difference === 0) return { difference, tone: 'teal', text: 'ครบตามที่ต้องการพอดี' };
  if (difference > 0)
    return {
      difference,
      tone: 'gold',
      text: `เบิกเกิน ${formatNumber(difference, 4)} ${unit} (เต็มถุง) · ส่วนเกินจะอยู่ใน ${wipCode ?? 'WIP ของใบสั่งผลิตนี้'}`,
    };
  return {
    difference,
    tone: 'red',
    text: `ยังขาด ${formatNumber(-difference, 4)} ${unit} (จ่ายเพิ่มจาก Lot ถัดไปได้)`,
  };
}

/**
 * Lot ที่หยิบได้ของสาร เรียง FEFO (วันหมดอายุ → วันรับ) = ยอดในคลังหลัก − ที่จ่ายค้างส่งมอบ
 * @param {object[]} stockLots แถว v_stock_lots
 * @param {object[]} stagedPicks แถว v_requisition_picks ที่ยังไม่ส่งมอบ (stock_movement_id = null)
 */
export function pickableLots(stockLots, stagedPicks, materialId, date = thaiDateKey(new Date())) {
  const staged = {};
  for (const pick of stagedPicks) {
    const key = `${pick.lot_id}|${pick.source_location_id}`;
    staged[key] = (staged[key] ?? 0) + Number(pick.quantity);
  }
  return stockLots
    .filter(
      (lot) =>
        lot.material_id === materialId &&
        lot.status === 'released' &&
        lot.location_type === 'main' &&
        (!lot.expiry_date || lot.expiry_date >= date)
    )
    .map((lot) => ({
      ...lot,
      free_quantity: Number(lot.quantity) - (staged[`${lot.lot_id}|${lot.location_id}`] ?? 0),
    }))
    .filter((lot) => lot.free_quantity > 0)
    .sort(
      (first, second) =>
        String(first.expiry_date ?? '9999').localeCompare(String(second.expiry_date ?? '9999')) ||
        String(first.received_at).localeCompare(String(second.received_at)) ||
        first.lot_number.localeCompare(second.lot_number)
    );
}

/**
 * ปุ่มส่งมอบรอบนี้ ตัวอย่าง: รอบ 1 ยังจ่ายไม่ครบ 1 รายการ → "ส่งมอบรอบ 1 (ยังค้างจ่าย 1 รายการ)" · ครบ → "ส่งมอบรอบ 1 (ครบทั้งใบ)"
 */
export function deliverButtonText(lines, roundNumber = 1) {
  const remaining = lines.filter(
    (line) => Number(line.picked_quantity) < Number(line.required_quantity)
  ).length;
  return remaining
    ? `ส่งมอบรอบ ${roundNumber} (ยังค้างจ่าย ${remaining} รายการ)`
    : `ส่งมอบรอบ ${roundNumber} (ครบทั้งใบ)`;
}
