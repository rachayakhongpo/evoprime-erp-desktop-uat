/**
 * ตัวช่วยปิด Batch + รายงาน Batch (ฟังก์ชันล้วน เทสต์ได้) — mockup 08-batch-report
 * ทำอะไร: Yield % · แปลงหน่วยบรรจุ (ซอง/กล่อง/ลัง → ซอง) · ชนิด/สาเหตุของเสีย · ตรวจรายการของเสียก่อนส่ง
 *         · ข้อความส่วนต่างใช้สารจริง vs สูตร · เวลาแต่ละขั้น · ข้อความต้นทุนต่อ Batch/ซอง/ลัง
 * กติกาสำคัญ: ตัวเลขยืนยันซ้ำที่ฐานข้อมูล (close_production_batch) — ไฟล์นี้ช่วยแสดงผลและเตือนก่อนส่งเท่านั้น
 */
import { formatMoney, formatNumber } from '../../shared/utils/thai-format.js';
import { baseUnitsPerLevel } from '../../shared/utils/packaging-units.js';

export const DEFAULT_YIELD_ALERT_PERCENT = 95;

// ชนิดของเสีย + สาเหตุที่เลือกได้ (mockup 08) · ซอง/กล่อง ต้องเลือก Lot บรรจุภัณฑ์ใน WIP
export const WASTE_TYPES = [
  {
    value: 'powder',
    label: 'สารผสมเสีย (ผง)',
    unitHint: 'kg',
    causes: ['ตกค้างในเครื่อง', 'หกระหว่างชั่ง', 'ปนเปื้อน'],
    lotRequired: false,
  },
  {
    value: 'sachet',
    label: 'ซองเสีย',
    unitHint: 'ซอง',
    causes: ['ซีลไม่สนิท', 'น้ำหนักเกินเกณฑ์', 'พิมพ์เพี้ยน'],
    lotRequired: true,
  },
  {
    value: 'box',
    label: 'กล่องเสีย',
    unitHint: 'ใบ',
    causes: ['บุบ/ฉีก', 'พิมพ์เพี้ยน', 'ประกอบผิด'],
    lotRequired: true,
  },
  { value: 'other', label: 'อื่น ๆ', unitHint: 'หน่วย', causes: [], lotRequired: false },
];

export const wasteTypeOf = (value) => WASTE_TYPES.find((type) => type.value === value);

/**
 * Yield = ได้จริง ÷ เป้า × 100 (ทศนิยม 2 ตำแหน่ง เหมือนฐานข้อมูล)
 * ตัวอย่าง: ได้ 19,640 เป้า 20,000 → 98.2 · เกณฑ์ 95 → ไม่ต่ำ
 */
export function computeYield(
  producedUnits,
  targetUnits,
  alertPercent = DEFAULT_YIELD_ALERT_PERCENT
) {
  const produced = Number(producedUnits) || 0;
  const target = Number(targetUnits) || 0;
  const percent = target > 0 ? Math.round((produced / target) * 10000) / 100 : 0;
  return { percent, belowAlert: percent < Number(alertPercent), difference: produced - target };
}

/**
 * แปลงจำนวนในชั้นบรรจุที่เลือกเป็นหน่วยเล็กสุด (ซอง) — รับแถว sku_packaging_levels จากฐานข้อมูล
 * ตัวอย่าง: SKU 30 ซอง/กล่อง · 30 กล่อง/ลัง → 21 ลัง (ชั้น 3) = 18,900 ซอง
 * @returns {number|null} null = ตั้งหน่วยบรรจุไม่ครบ/ชั้นไม่ถูกต้อง
 */
export function levelQuantityToBaseUnits(levelRows, quantity, level) {
  if (!levelRows?.length) return Number(level) === 1 ? Number(quantity) : null;
  try {
    const levels = levelRows.map((row) => ({
      level: row.level,
      unitName: row.unit_name,
      unitsPerLevelBelow: row.units_per_level_below,
    }));
    return Math.round(Number(quantity) * baseUnitsPerLevel(levels, Number(level)));
  } catch {
    return null;
  }
}

/**
 * ตรวจรายการของเสียก่อนส่ง (ฐานข้อมูลตรวจซ้ำ)
 * @param {boolean} noWaste เลือก "ไม่มีของเสีย"
 * @param {{ wasteType: string, quantity: string|number, cause: string, lotId?: string }[]} rows
 * @returns {string|null} ข้อความผิดพลาด หรือ null ถ้าผ่าน
 */
export function validateWasteRows(noWaste, rows) {
  if (noWaste === null || noWaste === undefined) return 'เลือก "ไม่มีของเสีย" หรือ "มีของเสีย"';
  if (noWaste) return null;
  if (!rows.length) return 'มีของเสีย — เพิ่มอย่างน้อย 1 รายการ';
  for (const [index, row] of rows.entries()) {
    const label = `ของเสียรายการ ${index + 1}`;
    const type = wasteTypeOf(row.wasteType);
    if (!type) return `${label}: เลือกชนิด`;
    if (!(Number(row.quantity) > 0)) return `${label}: กรอกจำนวนมากกว่า 0`;
    if (!String(row.cause ?? '').trim()) return `${label}: เลือก/พิมพ์สาเหตุ`;
    if (type.lotRequired && !row.lotId) return `${label}: เลือก Lot บรรจุภัณฑ์ใน WIP`;
  }
  return null;
}

/**
 * ข้อความส่วนต่างใช้จริง vs สูตร ตัวอย่าง: สูตร 122.4 ใช้จริง 124.1 → "+1.39%" (โทนทอง ถ้าเกิน ±เกณฑ์)
 */
export function describeUsageDifference(row, tolerancePercent = 1) {
  const percent = row.difference_percent === null ? null : Number(row.difference_percent);
  if (percent === null) return { text: '-', tone: 'neutral' };
  const sign = percent > 0 ? '+' : percent < 0 ? '−' : '';
  return {
    text: `${sign}${formatNumber(Math.abs(percent))}%`,
    tone: Math.abs(percent) > Number(tolerancePercent) ? 'gold' : 'teal',
  };
}

/** เวลาที่ใช้ ตัวอย่าง: 08:10 → 09:55 = "1 ชม. 45 นาที" · ยังไม่จบ = null */
export function durationText(startedAt, finishedAt) {
  if (!startedAt || !finishedAt) return null;
  const minutes = Math.round((new Date(finishedAt) - new Date(startedAt)) / 60000);
  if (!(minutes >= 0)) return null;
  const hours = Math.floor(minutes / 60);
  return hours ? `${hours} ชม. ${minutes % 60} นาที` : `${minutes} นาที`;
}

/**
 * สรุปต้นทุนจริงต่อ Batch (แถว v_batch_actual_costs) → บรรทัดสำหรับแสดง
 * ตัวอย่าง: 11,015 บาท/Batch · 1.2376 บาท/ซอง · 1,113.88 บาท/ลัง · มาตรฐาน 1.1789 → +4.98%
 */
export function describeCost(row, { baseUnitName = 'ซอง', topUnitName = 'ลัง' } = {}) {
  if (!row) return null;
  const difference = row.difference_percent === null ? null : Number(row.difference_percent);
  return {
    perBatch: `${formatMoney(row.total_cost)} บาท/Batch`,
    perUnit:
      row.cost_per_base_unit === null
        ? '-'
        : `${formatNumber(row.cost_per_base_unit, 4)} บาท/${baseUnitName}`,
    perTopLevel:
      row.cost_per_top_level_unit === null
        ? '-'
        : `${formatMoney(row.cost_per_top_level_unit)} บาท/${topUnitName}`,
    standardPerUnit:
      row.standard_cost_per_base_unit === null
        ? 'ยังไม่มีราคามาตรฐานครบ'
        : `${formatNumber(row.standard_cost_per_base_unit, 4)} บาท/${baseUnitName}`,
    differenceText:
      difference === null
        ? '-'
        : `${difference > 0 ? '+' : difference < 0 ? '−' : ''}${formatNumber(Math.abs(difference))}%`,
    differenceTone: difference === null ? 'neutral' : difference > 0 ? 'red' : 'teal',
    incomplete: Number(row.missing_cost_count) > 0,
  };
}

/**
 * ของเสียรวม % ของ Batch (สูตรเดียวกับ close_production_batch — คำตอบ PR #14 ข้อ 2)
 *   ผงไม่เลือก Lot ÷ น้ำหนักสูตรต่อ Batch · มี Lot บรรจุภัณฑ์ ÷ บรรจุภัณฑ์ต่อ Batch · อื่น ๆ ÷ เป้า (ซอง)
 * ตัวอย่าง: ซองเสีย 120 จากซองฟอยล์ 20,000 (0.6%) + ผง 0.3 จากสูตร 204 kg (0.15%) = 0.75%
 * @param {{ wasteType: string, quantity: string|number, lotId?: string }[]} rows
 * @param {{ formulaQuantity: number, targetUnits: number, packagingPerBatchByLot: Record<string, number> }} basis
 */
export function estimateWastePercent(
  rows,
  { formulaQuantity, targetUnits, packagingPerBatchByLot }
) {
  let percent = 0;
  for (const row of rows) {
    const quantity = Number(row.quantity) || 0;
    const packagingPerBatch = row.lotId ? Number(packagingPerBatchByLot[row.lotId] || 0) : 0;
    if (row.wasteType === 'powder' && !packagingPerBatch)
      percent += formulaQuantity > 0 ? (quantity / formulaQuantity) * 100 : 0;
    else if (packagingPerBatch > 0) percent += (quantity / packagingPerBatch) * 100;
    else percent += targetUnits > 0 ? (quantity / targetUnits) * 100 : 0;
  }
  return Math.round(percent * 100) / 100;
}
