/**
 * ตัวช่วยแพ็ค/ส่ง (ฟังก์ชันล้วน เทสต์ได้) — mockup 09
 * ทำอะไร: รวมจำนวนแพ็ค (ลัง/กล่อง/ซอง → ซอง) · เช็คแพ็คครบไหม · เลือก Lot FG ตาม FIFO · ป้าย QR ต่อลัง · สถานะใบส่งของ
 * กติกาสำคัญ: ฐานข้อมูลตรวจซ้ำทุกตัว (pack_wip_fg / create_delivery_note) — ไฟล์นี้ช่วยแสดงผลก่อนกดบันทึก
 */
import { baseUnitsPerLevel } from '../../shared/utils/packaging-units.js';
import { formatNumber } from '../../shared/utils/thai-format.js';

export const DELIVERY_STATUSES = Object.freeze({
  pending_release: { label: 'รออนุมัติปล่อย', tone: 'gold' },
  released: { label: 'อนุมัติแล้ว รอออกรถ', tone: 'purple' },
  in_transit: { label: 'กำลังส่ง', tone: 'purple' },
  delivered: { label: 'ถึงแล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
});

/** แถว sku_packaging_levels → รูปแบบของ packaging-units */
export const toLevels = (levelRows) =>
  (levelRows ?? []).map((row) => ({
    level: row.level,
    unitName: row.unit_name,
    unitsPerLevelBelow: row.units_per_level_below,
  }));

/**
 * รวมจำนวนแพ็คเป็นหน่วยเล็กสุด · ตัวอย่าง: SKU 30 ซอง/กล่อง · 30 กล่อง/ลัง · {3: 66} → 59,400 · {3: 8, 1: 690} → 7,890
 * @returns {number|null} null = จำนวนไม่ถูกต้อง/ไม่มีชั้นนี้
 */
export function packedBaseUnits(levelRows, packedLevels) {
  try {
    const levels = toLevels(levelRows);
    let total = 0;
    for (const [level, rawQuantity] of Object.entries(packedLevels)) {
      const quantity = Number(rawQuantity || 0);
      if (!Number.isInteger(quantity) || quantity < 0) return null;
      if (quantity === 0) continue;
      total += quantity * baseUnitsPerLevel(levels, Number(level));
    }
    return total;
  } catch {
    return null;
  }
}

/**
 * เช็คแพ็คเทียบของรอแพ็ค (mockup: "66 ลัง × 900 ซอง = 59,400 ซอง ✓ ครบ")
 * @returns {{ total: number|null, remaining: number, state: 'invalid'|'empty'|'over'|'complete'|'partial', text: string }}
 */
export function describePacking(levelRows, waitingUnits, packedLevels) {
  const total = packedBaseUnits(levelRows, packedLevels);
  const baseName = levelRows?.find((row) => row.level === 1)?.unit_name ?? 'หน่วย';
  if (total === null)
    return {
      total,
      remaining: waitingUnits,
      state: 'invalid',
      text: 'จำนวนต้องเป็นจำนวนเต็มไม่ติดลบ',
    };
  const remaining = Number(waitingUnits) - total;
  if (total === 0) return { total, remaining, state: 'empty', text: 'กรอกจำนวนที่แพ็ค' };
  if (remaining < 0)
    return {
      total,
      remaining,
      state: 'over',
      text: `${formatNumber(total, 0)} ${baseName} เกินของรอแพ็ค ${formatNumber(-remaining, 0)} ${baseName}`,
    };
  return {
    total,
    remaining,
    state: remaining === 0 ? 'complete' : 'partial',
    text:
      remaining === 0
        ? `= ${formatNumber(total, 0)} ${baseName} ✓ ครบ`
        : `= ${formatNumber(total, 0)} ${baseName} · เหลือรอแพ็ค ${formatNumber(remaining, 0)} ${baseName}`,
  };
}

/**
 * Lot ที่จองให้ PO ลูกค้าไว้ (FG ยกมา · ชุด 24) ใช้ได้เฉพาะใบส่งของของ PO นั้น
 * ตัวอย่าง: จองให้ CPO-A → ใบส่งของ CPO-A ใช้ได้ · CPO-B/ไม่ระบุ PO ใช้ไม่ได้ · ไม่ได้จอง → ใช้ได้ทุกใบ
 */
export const isLotUsableForPo = (lot, customerPoId) =>
  !lot.reserved_customer_po_id || lot.reserved_customer_po_id === customerPoId;

/**
 * เลือก Lot FG พร้อมส่งตาม FIFO (fifo_rank น้อยก่อน) ให้ได้จำนวนที่ต้องการ
 * ตัวอย่าง: ต้องการ 45,000 · Lot A เหลือ 40,000 · Lot B 20,000 → A 40,000 + B 5,000
 * @returns {{ picks: { lot_id: string, lot_number: string, base_units: number }[], shortage: number }}
 */
export function pickFifoLots(availableLots, requiredUnits) {
  let remaining = Math.max(0, Math.round(Number(requiredUnits) || 0));
  const picks = [];
  for (const lot of [...availableLots].sort(
    (first, second) => first.fifo_rank - second.fifo_rank
  )) {
    if (remaining <= 0) break;
    const take = Math.min(remaining, Math.floor(Number(lot.available_quantity)));
    if (take <= 0) continue;
    picks.push({ lot_id: lot.lot_id, lot_number: lot.lot_number, base_units: take });
    remaining -= take;
  }
  return { picks, shortage: remaining };
}

/**
 * ข้อความ QR ป้าย FG · ต่อลัง: "FG-2611-004-01#C01/66" · ต่อ Lot: "FG-2611-004-01"
 * (สแกนแล้วตัดส่วนหลัง # ได้เลข Lot เสมอ — ดู labelToLotNumber)
 */
export function fgLabelCodes(lotNumber, mode, cartonCount) {
  if (mode !== 'per_carton' || !(cartonCount > 0)) return [lotNumber];
  const width = String(cartonCount).length < 2 ? 2 : String(cartonCount).length;
  return Array.from(
    { length: cartonCount },
    (_, index) => `${lotNumber}#C${String(index + 1).padStart(width, '0')}/${cartonCount}`
  );
}

/** ข้อความจากการสแกน → เลข Lot · ตัวอย่าง: "FG-2611-004-01#C12/66" → "FG-2611-004-01" */
export const labelToLotNumber = (code) =>
  String(code ?? '')
    .split('#')[0]
    .trim();
