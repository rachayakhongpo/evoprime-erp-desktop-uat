/**
 * ตัวช่วยจัดซื้อ (ฟังก์ชันล้วน เทสต์ได้) — สถานะ ยอดเงิน ข้อความบนการ์ด
 * กติกาสำคัญ: ยอดเงินต้องตรงกับ view v_purchase_orders (ปัด 2 ตำแหน่ง)
 *   ตัวอย่าง (mockup 04): 150 × 180 = 27,000 · 120 × 42 = 5,040 · รวมก่อน VAT 32,040 · VAT 7% 2,242.80 · รวม 34,282.80
 */
import { formatNumber } from '../../shared/utils/thai-format.js';

export const PURCHASE_ORDER_STATUSES = Object.freeze({
  draft: { label: 'ร่าง', tone: 'purple' },
  pending_approval: { label: 'รออนุมัติ', tone: 'gold' },
  approved: { label: 'อนุมัติแล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
});

export const PURCHASE_REQUEST_STATUSES = Object.freeze({
  open: { label: 'รอทำ PO', tone: 'gold' },
  ordered: { label: 'ทำ PO แล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
});

export const VAT_OPTIONS = [
  { value: '7', label: 'VAT 7%' },
  { value: '0', label: 'ไม่มี VAT (0%)' },
];

const round2 = (value) => Math.round(value * 100) / 100;

/** ยอดเงิน PO จากรายการ { quantity, unitPrice } */
export function calculatePurchaseTotals(items, vatPercent) {
  const subtotal = round2(
    items.reduce((sum, item) => sum + Number(item.quantity) * Number(item.unitPrice), 0)
  );
  const vatAmount = round2((subtotal * Number(vatPercent)) / 100);
  return { subtotal, vatAmount, total: round2(subtotal + vatAmount) };
}

/** ข้อความรายการแบบ mockup 04 ตัวอย่าง: "M-0017 · 150 kg × 180 บาท · ราคาซื้อล่าสุด 175" */
export function describePurchaseLine({ code, quantity, stockUnit, unitPrice, lastPurchasePrice }) {
  const parts = [
    code,
    `${formatNumber(quantity, 4)} ${stockUnit}${unitPrice === null || unitPrice === undefined ? '' : ` × ${formatNumber(unitPrice, 4)} บาท`}`,
  ];
  if (lastPurchasePrice !== null && lastPurchasePrice !== undefined)
    parts.push(`ราคาซื้อล่าสุด ${formatNumber(lastPurchasePrice, 4)}`);
  return parts.join(' · ');
}

/** ชื่อผู้ขอแบบ mockup 04 ตัวอย่าง: { nickname: 'ปรีชา', position: 'จัดซื้อ' } → "คุณปรีชา (จัดซื้อ)" */
export function describeRequester(name, positionName) {
  if (!name) return '-';
  return `คุณ${name}${positionName ? ` (${positionName})` : ''}`;
}

/** หัวหน้าอนุมัติ ตัวอย่าง: ใบที่ 2 จากรออนุมัติ 4 ใบ → "รออนุมัติ · 2 จาก 4 รายการ" */
export function describeApprovalQueue(pendingIds, currentId) {
  const index = pendingIds.indexOf(currentId);
  return index < 0 ? null : `รออนุมัติ · ${index + 1} จาก ${pendingIds.length} รายการ`;
}

/** ใบถัดไปที่รออนุมัติ (หลังกดอนุมัติ/ตีกลับ) · ไม่มี → null */
export function nextPendingId(pendingIds, currentId) {
  const remaining = pendingIds.filter((id) => id !== currentId);
  if (remaining.length === 0) return null;
  const index = pendingIds.indexOf(currentId);
  return remaining[Math.min(Math.max(index, 0), remaining.length - 1)];
}

/**
 * แถวสารที่ขาด → รายการใบขอซื้อ (ข้ามแถวที่ไม่เลือกหรือจำนวน ≤ 0)
 * ตัวอย่าง: [{ materialId: 'a', selected: true, quantity: '334.4' }] → [{ material_id: 'a', quantity: 334.4 }]
 */
export function buildRequestItemsFromShortages(rows) {
  return rows
    .filter((row) => row.selected && Number(row.quantity) > 0)
    .map((row) => ({ material_id: row.materialId, quantity: Number(row.quantity) }));
}
