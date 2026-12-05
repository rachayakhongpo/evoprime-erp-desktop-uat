/**
 * ตัวช่วยของ PO ลูกค้า (ฟังก์ชันล้วน เทสต์ได้)
 * ตัวอย่างหลัก: สั่ง 50 ลัง · 1 ลัง = 900 ซอง → 45,000 ซอง · วางแผนแล้ว 27,000 → เหลือ 18,000 ซอง (= 20 ลัง)
 */
import { splitBaseUnits } from '../../shared/utils/packaging-units.js';
import { formatNumber } from '../../shared/utils/thai-format.js';

export const CUSTOMER_PO_STATUSES = Object.freeze({
  open: { label: 'เปิดอยู่', tone: 'purple' },
  completed: { label: 'ส่งครบแล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
});

/**
 * แสดงจำนวนหน่วยเล็กสุดพร้อมหน่วยใหญ่ (ถ้าลงตัวหรือมีหลายชั้น)
 * ตัวอย่าง: 45,000 ซอง (ลัง 900) → "45,000 ซอง (50 ลัง)" · 45,015 → "45,015 ซอง (50 ลัง 15 ซอง)"
 * @param {number} baseUnits
 * @param {{ level: number, unitName: string, unitsPerLevelBelow: number }[]} levels
 */
export function describeQuantity(baseUnits, levels) {
  if (!levels || levels.length === 0) return `${formatNumber(baseUnits, 0)} หน่วย`;
  const baseUnitName = levels[0].unitName;
  const text = `${formatNumber(baseUnits, 0)} ${baseUnitName}`;
  if (levels.length === 1 || !Number.isInteger(baseUnits) || baseUnits <= 0) return text;
  // แสดงแค่ชั้นใหญ่สุด + เศษหน่วยเล็กสุด (อ่านง่ายหน้างาน) ข้ามชั้นที่เป็น 0
  const parts = splitBaseUnits(levels, baseUnits).filter((part) => part.quantity > 0);
  if (parts.length === 1 && parts[0].level === 1) return text;
  return `${text} (${parts.map((part) => `${formatNumber(part.quantity, 0)} ${part.unitName}`).join(' ')})`;
}

/**
 * จำนวน Batch ที่แนะนำ = ปัดขึ้น (ยอดที่เหลือ ÷ ได้ต่อ Batch)
 * ตัวอย่าง: เหลือ 45,000 ซอง · Batch ละ 20,000 → 3 Batch (ได้ 60,000 เผื่อของเสีย/เศษ)
 */
export function suggestBatchCount(remainingBaseUnits, outputBaseUnitsPerBatch) {
  if (!(remainingBaseUnits > 0) || !(outputBaseUnitsPerBatch > 0)) return 1;
  return Math.ceil(remainingBaseUnits / outputBaseUnitsPerBatch);
}

/** รวมรายการ PO เป็นข้อความสั้นบนการ์ด ตัวอย่าง: "Protein Vanilla 10g · 45,000 ซอง" หรือ "3 รายการ · 90,000 หน่วย" */
export function summarizePoItems(items) {
  if (items.length === 0) return 'ยังไม่มีรายการ';
  const total = items.reduce((sum, item) => sum + item.ordered_base_units, 0);
  if (items.length === 1) return `${items[0].skus?.name ?? ''} · ${formatNumber(total, 0)} หน่วย`;
  return `${items.length} รายการ · ${formatNumber(total, 0)} หน่วย`;
}
