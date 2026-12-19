/**
 * ตัวช่วยตัดสต็อค BOM+FIFO แบบ v1.11 (ฟังก์ชันล้วน เทสต์ได้) — ยกจาก calculateBatchRequirements/allocateFifo ระบบเดิม
 * ทำอะไร: จำนวนที่ต้องใช้ต่อสาร = สูตรต่อ Batch × จำนวน Batch × (1 + Loss %) (บรรจุภัณฑ์ไม่คูณ Loss)
 *         · เลือก Lot ตาม FIFO (รับก่อน → ใช้ก่อน) · พอ/ไม่พอ
 * กติกาสำคัญ: เป็นตัวอย่างก่อนส่งเท่านั้น — ตอนอนุมัติฐานข้อมูลคำนวณ FIFO ใหม่จากยอดจริง (decide_bom_stock_deduction)
 */
export const DEDUCTION_PURPOSES = [
  { value: 'urgent', label: 'งานด่วน' },
  { value: 'trial', label: 'งานทดลอง' },
  { value: 'rd', label: 'R&D' },
  { value: 'other', label: 'อื่น ๆ' },
];

export const DEDUCTION_STATUSES = Object.freeze({
  pending_approval: { label: 'รออนุมัติ', tone: 'gold' },
  executed: { label: 'ตัดแล้ว', tone: 'teal' },
  rejected: { label: 'ไม่อนุมัติ', tone: 'red' },
  cancelled: { label: 'ยกเลิก', tone: 'neutral' },
});

const round4 = (value) => Math.round(Number(value) * 10000) / 10000;

/**
 * ป้ายที่มาของใบตัดสต็อค (ชุด 25: เบิกสารทดลอง R&D ไม่มี SKU)
 * ตัวอย่าง: { sku_code: 'SKU-01', sku_name: 'ผงส้ม' } → 'SKU-01 · ผงส้ม'
 *          { rd_project_number: 'RD-2026-0001', rd_round_number: 2 } → 'ทดลอง R&D RD-2026-0001 รอบ 2'
 */
export function deductionSourceLabel(row, { withName = true } = {}) {
  if (!row.sku_code && row.rd_project_number)
    return `ทดลอง R&D ${row.rd_project_number} รอบ ${row.rd_round_number}`;
  return withName && row.sku_name ? `${row.sku_code} · ${row.sku_name}` : (row.sku_code ?? '-');
}

/**
 * จำนวน Batch จากจำนวนที่ขอ · ตัวอย่าง: 3,000 ซอง ÷ 9,000 ซอง/Batch = 0.3333… · 2 Batch = 2
 */
export function batchFactor(quantity, unit, outputPerBatch) {
  const value = Number(quantity);
  if (!(value > 0)) return 0;
  if (unit === 'batches') return value;
  // ไม่ปัดเศษ (เหมือนฐานข้อมูล) — ปัดตอนแสดงผลเท่านั้น · 3,000 ÷ 9,000 × 9,000 ใบ = 3,000 พอดี
  return Number(outputPerBatch) > 0 ? value / Number(outputPerBatch) : 0;
}

/**
 * ต้องใช้ต่อสาร · ตัวอย่าง: M-0017 122.4 kg/Batch × 0.333333 Batch × Loss 2% = 41.616 kg
 * @param {{ material_id: string, material_code: string, stock_unit: string, quantity_per_batch: number, usage_basis: string }[]} bomLines
 */
export function requiredQuantities(bomLines, factor, lossPercent) {
  const byMaterial = new Map();
  for (const line of bomLines) {
    const withLoss = line.usage_basis === 'per_batch' ? 1 + Number(lossPercent || 0) / 100 : 1;
    const current = byMaterial.get(line.material_id) ?? {
      material_id: line.material_id,
      material_code: line.material_code,
      stock_unit: line.stock_unit,
      required: 0,
    };
    current.required +=
      Number(line.issue_quantity_per_batch ?? Number(line.quantity_per_batch) * withLoss) * factor;
    byMaterial.set(line.material_id, current);
  }
  return [...byMaterial.values()]
    .map((row) => ({ ...row, required: round4(row.required) }))
    .filter((row) => row.required > 0)
    .sort((first, second) => first.material_code.localeCompare(second.material_code));
}

/**
 * เลือก Lot ตาม FIFO · lots = Lot ผ่าน QC ในคลังหลักของสารนั้น เรียง fifo_rank
 * ตัวอย่าง: ต้องใช้ 41.6 · Lot A 30 · Lot B 50 → A 30 + B 11.6 · พอ
 */
export function allocateFifo(lots, required) {
  let remaining = round4(required);
  const picks = [];
  for (const lot of [...lots].sort(
    (first, second) => (first.fifo_rank ?? 0) - (second.fifo_rank ?? 0)
  )) {
    if (remaining <= 0) break;
    const take = round4(Math.min(remaining, Number(lot.quantity)));
    if (take <= 0) continue;
    picks.push({ lot_id: lot.lot_id, lot_number: lot.lot_number, quantity: take });
    remaining = round4(remaining - take);
  }
  return { picks, shortage: Math.max(0, remaining), sufficient: remaining <= 0 };
}
