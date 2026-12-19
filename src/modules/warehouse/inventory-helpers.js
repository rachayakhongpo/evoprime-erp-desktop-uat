/**
 * ตัวช่วยคลัง/QC (ฟังก์ชันล้วน เทสต์ได้) — สถานะ Lot · ขาด/เกินตอนรับ · ส่วนต่างปรับยอด/คืนของ · หน่วย FG · พอกี่ Batch · ฟิลเตอร์หน้าสต็อก
 * กติกาสำคัญ: ตัวเลขทุกตัวมาจาก view ที่คำนวณจาก stock_movements — ไฟล์นี้แค่จัดรูปแบบ/เทียบ ไม่เก็บยอด
 */
import { formatNumber } from '../../shared/utils/thai-format.js';
import { splitBaseUnits } from '../../shared/utils/packaging-units.js';
import { thaiDateKey } from '../../shared/utils/thai-format.js';

// รับของ: ขาด/เกินไม่เกินนี้ = อยู่ในเกณฑ์ (ไม่ต้องแจ้งจัดซื้อ) — Blueprint ไม่ระบุ ใช้ 2% เท่าเกณฑ์ปรับยอด (DECISIONS)
export const RECEIPT_TOLERANCE_PERCENT = 2;

export const STOCK_TABS = [
  { key: 'raw_material', label: 'RM', categories: ['raw_material'] },
  { key: 'wip', label: 'WIP', categories: [] },
  { key: 'packaging', label: 'บรรจุภัณฑ์', categories: ['packaging', 'label', 'desiccant'] },
  { key: 'fg', label: 'สินค้า FG', categories: [] },
  { key: 'other', label: 'อื่น ๆ', categories: null }, // ประเภทที่เหลือทั้งหมด
];

export const LOCATION_TYPE_LABELS = {
  main: 'คลังหลัก',
  quarantine: 'กักกัน QC',
  wip: 'WIP',
  awaiting_packing: 'รอแพ็ค',
  fg: 'คลัง FG',
  scrap: 'ของเสีย/ทำลาย',
};

export const ADJUSTMENT_REASONS = [
  { value: 'weighing_error', label: 'ชั่งคลาดเคลื่อน' },
  { value: 'damaged', label: 'เสียหาย/หก' },
  { value: 'expired_destroyed', label: 'หมดอายุ ทำลาย' },
  { value: 'found_extra', label: 'พบของเกินจากนับ' },
  { value: 'other', label: 'อื่น ๆ (ระบุ)' },
];

export const RETURN_REASONS = [
  'เหลือจากปิด Batch',
  'เบิกเกินความต้องการ',
  'ยกเลิกใบสั่งผลิต',
  'อื่น ๆ (ระบุ)',
];

export const FG_DISPATCH_REASONS = [
  { value: 'customer', label: 'ส่งลูกค้า' },
  { value: 'sample', label: 'ตัวอย่าง' },
  { value: 'waste', label: 'ของเสีย' },
];

export const MOVEMENT_LABELS = {
  receive: 'รับเข้า',
  qc_release: 'QC ผ่าน → คลังหลัก',
  return_to_supplier: 'ส่งคืน Supplier',
  transfer: 'ย้ายห้อง',
  issue: 'จ่ายตามใบเบิก',
  return: 'คืนของ',
  production_loss: 'สูญเสียระหว่างผลิต',
  adjust_in: 'ปรับยอดเพิ่ม',
  adjust_out: 'ปรับยอดลด',
  scrap: 'ของเสีย/ทำลาย',
  fg_receive: 'รับ FG',
  fg_dispatch: 'ส่งออก FG',
  receive_non_po: 'รับเข้าไม่มี PO',
  non_po_rejected: 'ไม่อนุมัติรับเข้า',
  consume: 'ใช้ในการผลิต',
  production_output: 'ผลผลิตจาก Batch → รอแพ็ค',
};

/**
 * ป้ายสถานะ Lot (mockup 11) ตัวอย่าง: Lot ผ่าน QC ลำดับ FIFO 1 → "FIFO ถัดไป" · Lot ในกักกัน → "กักกัน QC"
 * @param {{ status: string, lot_kind: string, location_type?: string, fifo_rank?: number }} lot
 */
export function describeLotStatus(lot) {
  if (lot.status === 'rejected') return { label: 'ไม่ผ่าน QC', tone: 'red' };
  if (lot.status === 'hold')
    return { label: lot.lot_kind === 'fg' ? 'รอ QC FG' : 'กักกัน QC', tone: 'gold' };
  if (lot.lot_kind === 'wip_fg') return { label: 'รอแพ็ค (WIP-FG)', tone: 'purple' };
  if (lot.lot_kind === 'fg') return { label: 'พร้อมส่ง', tone: 'teal' };
  if (lot.location_type === 'wip') return { label: 'อยู่ใน WIP', tone: 'purple' };
  if (lot.fifo_rank === 1) return { label: 'FIFO ถัดไป', tone: 'solid-teal' };
  return { label: 'ผ่าน QC', tone: 'teal' };
}

/** ข้อความหน่วยที่ปัดสวย ตัวอย่าง: (1.5, 'kg') → "1.5 kg" */
export const quantityText = (quantity, unit) => `${formatNumber(quantity, 4)} ${unit ?? ''}`.trim();

/**
 * ขาด/เกินจากที่สั่ง (mockup 10)
 * ตัวอย่าง: สั่ง 600 รับแล้ว 0 รับครั้งนี้ 598.5 → ขาด 1.5 kg (0.25%) · อยู่ในเกณฑ์ ไม่ต้องแจ้งจัดซื้อ
 */
export function describeReceiptDifference({ ordered, receivedBefore = 0, receivingNow = 0, unit }) {
  const received = Number(receivedBefore) + Number(receivingNow);
  const difference = Math.round((received - ordered) * 10000) / 10000;
  const percent = ordered > 0 ? Math.round((Math.abs(difference) / ordered) * 10000) / 100 : 0;
  const withinTolerance = percent <= RECEIPT_TOLERANCE_PERCENT;
  if (difference === 0)
    return { difference, percent, withinTolerance: true, text: 'ครบตามที่สั่ง' };
  const direction = difference < 0 ? 'ขาด' : 'เกิน';
  const rule = withinTolerance
    ? 'อยู่ในเกณฑ์ ไม่ต้องแจ้งจัดซื้อ'
    : 'เกินเกณฑ์ — แจ้งจัดซื้อ (รับบางส่วนได้)';
  return {
    difference,
    percent,
    withinTolerance,
    text: `${direction} ${quantityText(Math.abs(difference), unit)} จากที่สั่ง (${formatNumber(percent)}%) · ${rule}`,
  };
}

/**
 * ปรับยอด (mockup 12) ตัวอย่าง: ระบบ 42.0 นับ 40.5 เกณฑ์ 2 → ส่วนต่าง -1.5 kg (-3.57%) · เกิน 2% → ผู้จัดการอนุมัติ
 */
export function describeAdjustment({ systemQuantity, countedQuantity, thresholdPercent, unit }) {
  const difference = Math.round((countedQuantity - systemQuantity) * 10000) / 10000;
  const percent =
    systemQuantity === 0 ? 100 : Math.round((Math.abs(difference) / systemQuantity) * 10000) / 100;
  const needsApproval = difference !== 0 && percent > thresholdPercent;
  const sign = difference > 0 ? '+' : '-';
  const text =
    difference === 0
      ? 'ตรงกับระบบ ไม่ต้องปรับยอด'
      : `ส่วนต่าง ${sign}${quantityText(Math.abs(difference), unit)} (${sign}${formatNumber(percent)}%) · ${
          needsApproval
            ? `เกิน ${formatNumber(thresholdPercent)}% → ผู้จัดการอนุมัติ`
            : `ไม่เกิน ${formatNumber(thresholdPercent)}% → บันทึกได้ทันที`
        }`;
  return { difference, percent, needsApproval, text };
}

/** คืนของจาก WIP ตัวอย่าง: ระบบคาด 7.8 ชั่งได้ 7.6 → ส่วนต่าง -0.2 kg บันทึกเป็น "สูญเสียระหว่างผลิต" */
export function describeReturn({ expected, weighed, unit }) {
  const loss = Math.round((expected - weighed) * 10000) / 10000;
  if (weighed > expected)
    return { loss, valid: false, text: 'ชั่งได้มากกว่าระบบ — ใช้ "ปรับยอด" แทน' };
  const base = `ระบบคาด ${quantityText(expected, unit)} · ชั่งได้ ${quantityText(weighed, unit)}`;
  return {
    loss,
    valid: true,
    text:
      loss > 0
        ? `${base} → ส่วนต่าง -${quantityText(loss, unit)} บันทึกเป็น "สูญเสียระหว่างผลิต" ของ Batch นี้`
        : `${base} → ไม่มีส่วนต่าง`,
  };
}

/**
 * FG เป็นหน่วยบรรจุ ตัวอย่าง: ลังละ 1,200 ซอง · 90,000 ซอง → "75 ลัง (90,000 ซอง)" · 90,060 → "75 ลัง 60 ซอง (90,060 ซอง)"
 * @param {{ level: number, unit_name: string, units_per_level_below: number }[]} levelRows แถว sku_packaging_levels
 */
export function formatFgQuantity(levelRows, baseUnits) {
  const total = Math.round(Number(baseUnits) || 0);
  if (!levelRows?.length) return `${formatNumber(total, 0)} หน่วย`;
  const levels = levelRows.map((row) => ({
    level: row.level,
    unitName: row.unit_name,
    unitsPerLevelBelow: row.units_per_level_below,
  }));
  try {
    const parts = splitBaseUnits(levels, total).filter((part) => part.quantity > 0);
    const baseName = levels.find((level) => level.level === 1)?.unitName ?? 'หน่วย';
    if (parts.length === 0) return `0 ${baseName}`;
    const text = parts
      .map((part) => `${formatNumber(part.quantity, 0)} ${part.unitName}`)
      .join(' ');
    return parts.length === 1 && parts[0].level === 1
      ? text
      : `${text} (${formatNumber(total, 0)} ${baseName})`;
  } catch {
    return `${formatNumber(total, 0)} หน่วย`;
  }
}

/**
 * สต็อกพอผลิตกี่ Batch (ฟิลเตอร์ "สต็อกของสินค้า")
 * ตัวอย่าง: BOM ต่อ Batch M-0017 122.4 kg, M-0042 30 kg · ใช้ได้ M-0017 414.1, M-0042 180 → min(3, 6) = 3 Batch (ติดที่ M-0017)
 * @param {{ material_id: string, material_code: string, quantity_per_batch: number }[]} bomRows
 * @param {Record<string, number>} availableByMaterial
 */
export function batchesPossible(bomRows, availableByMaterial) {
  let batches = Infinity;
  let limitingCode = null;
  for (const row of bomRows) {
    const required = row.issue_quantity_per_batch ?? row.quantity_per_batch;
    if (!(required > 0)) continue;
    const possible = Math.floor((availableByMaterial[row.material_id] ?? 0) / required);
    if (possible < batches) {
      batches = possible;
      limitingCode = row.material_code;
    }
  }
  return { batches: batches === Infinity ? 0 : batches, limitingCode };
}

/** แท็บของสาร ตัวอย่าง: 'desiccant' → 'packaging' */
export function tabForCategory(categoryCode) {
  return STOCK_TABS.find((tab) => tab.categories?.includes(categoryCode))?.key ?? 'other';
}

/**
 * ช่วง "ของที่เข้ามา" → ตัวกรองวันที่รับ (เวลาไทย)
 * @param {{ kind: 'all'|'today'|'7'|'30'|'custom', from?: string, to?: string }} range
 * @returns {(receivedAt: string) => boolean}
 */
export function receivedWithin(range, now = new Date()) {
  if (!range || range.kind === 'all') return () => true;
  const today = thaiDateKey(now);
  if (range.kind === 'custom') {
    return (receivedAt) => {
      const key = thaiDateKey(receivedAt);
      return (!range.from || key >= range.from) && (!range.to || key <= range.to);
    };
  }
  const days = range.kind === 'today' ? 1 : Number(range.kind);
  const start = thaiDateKey(new Date(now.getTime() - (days - 1) * 86400000));
  return (receivedAt) => {
    const key = thaiDateKey(receivedAt);
    return key >= start && key <= today;
  };
}

/** ค้นหา Code/ชื่อ/เลข Lot (สแกน QR ได้เลข Lot) ตัวอย่าง: 'm-0017' ตรงกับ M-0017 และ Lot M-0017-2611-004 */
export function matchesStockSearch(searchText, material, lots) {
  const query = searchText.trim().toLowerCase();
  if (!query) return true;
  const haystack = [
    material.material_code,
    material.material_name,
    ...lots.map((lot) => lot.lot_number),
  ]
    .filter(Boolean)
    .join(' ')
    .toLowerCase();
  return haystack.includes(query);
}
