/**
 * ตัวช่วยหน้าผลิต (ฟังก์ชันล้วน เทสต์ได้) — ชื่อขั้น/สถานะ · ส่วนต่างการชั่ง · บรรจุภัณฑ์ที่ควรตัด · ผลการชิม
 * กติกาสำคัญ: ฝ่ายผลิตเห็น Code + ปริมาณเท่านั้น (Blueprint 11.2) · ตัวเลขทุกตัวมาจากฐานข้อมูล
 */
import { formatNumber } from '../../shared/utils/thai-format.js';

export const STEP_LABELS = { weighing: 'ชั่ง', mixing: 'ผสม', filling: 'บรรจุ' };
export const STEP_ORDER = ['weighing', 'mixing', 'filling'];

export const STEP_STATUSES = Object.freeze({
  pending: { label: 'รอ', tone: 'neutral' },
  in_progress: { label: 'กำลังทำ', tone: 'purple' },
  qc_pending: { label: 'รอ QC', tone: 'gold' },
  passed: { label: 'QC ผ่าน', tone: 'teal' },
  failed: { label: 'QC ไม่ผ่าน — หยุดงาน', tone: 'red' },
});

export const BATCH_STATUSES = Object.freeze({
  waiting: { label: 'รอเริ่ม', tone: 'neutral' },
  weighing: { label: 'ขั้นชั่ง', tone: 'purple' },
  mixing: { label: 'ขั้นผสม', tone: 'purple' },
  filling: { label: 'ขั้นบรรจุ', tone: 'purple' },
  awaiting_close: { label: 'รอปิด Batch', tone: 'teal' },
  closed: { label: 'ปิดแล้ว', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
});

export const TASTING_RESULTS = [
  { value: 'normal', label: 'ผ่าน — รสปกติ' },
  { value: 'too_sweet', label: 'หวานไป' },
  { value: 'bland', label: 'จืดไป' },
  { value: 'odd_smell', label: 'กลิ่นผิดปกติ' },
  { value: 'other', label: 'อื่น ๆ (ระบุ)' },
];

export const ISSUE_TYPES = [
  { value: 'machine_down', label: 'เครื่องเสีย/หยุด' },
  { value: 'material_shortage', label: 'สารไม่พอ' },
  { value: 'waste', label: 'ของเสีย' },
  { value: 'quality', label: 'คุณภาพผิดปกติ' },
  { value: 'waiting', label: 'หยุดรอ' },
  { value: 'other', label: 'อื่น ๆ' },
];

/** ขั้นที่กำลังดำเนินอยู่ = ขั้นแรกที่ยังไม่ผ่าน (ครบ = null) */
export function activeStep(steps) {
  return (
    [...steps]
      .sort((first, second) => first.step_order - second.step_order)
      .find((step) => step.status !== 'passed') ?? null
  );
}

/**
 * ส่วนต่างการชั่งเทียบเป้า (เกณฑ์ ±%)
 * ตัวอย่าง: เป้า 122.4 ชั่งแล้ว 123.9 เกณฑ์ 1 → +1.23% เกินเกณฑ์ ต้องใส่เหตุผล
 */
export function describeWeighing({ target, weighed, tolerancePercent, unit }) {
  const target_ = Number(target);
  const weighed_ = Number(weighed);
  const percent = target_ > 0 ? Math.round(((weighed_ - target_) / target_) * 10000) / 100 : 0;
  const outOfTolerance = Math.abs(percent) > Number(tolerancePercent);
  const remaining = Math.round((target_ - weighed_) * 10000) / 10000;
  let text;
  if (weighed_ === 0) text = `เป้า ${formatNumber(target_, 4)} ${unit} · ยังไม่ชั่ง`;
  else if (remaining > 0 && outOfTolerance)
    text = `ยังขาด ${formatNumber(remaining, 4)} ${unit} (${formatNumber(percent)}%)`;
  else
    text = `${percent > 0 ? '+' : ''}${formatNumber(percent)}% จากเป้า${outOfTolerance ? ` · เกิน ±${formatNumber(tolerancePercent)}% ต้องใส่เหตุผล` : ' · อยู่ในเกณฑ์'}`;
  return { percent, outOfTolerance, remaining, text };
}

/** บรรจุภัณฑ์ที่ตัดอัตโนมัติตามจำนวนบรรจุ = ต่อหน่วย × บรรจุได้ · ตัวอย่าง: 1 ซองฟอยล์/ซอง × 8,900 = 8,900 */
export function expectedPackagingQuantity({ quantityPerUnit, filledUnits }) {
  return Math.round(Number(quantityPerUnit) * Number(filledUnits) * 10000) / 10000;
}

/** สถานะขั้น — ขั้นชั่งไม่ต้องรอ QC (คำตอบ PR #12 ข้อ 3) จึงแสดง "เสร็จ" แทน "QC ผ่าน" */
export function stepStatusOf(step) {
  if (step.step_type === 'weighing' && step.status === 'passed')
    return { label: 'เสร็จ', tone: 'teal' };
  return STEP_STATUSES[step.status];
}

/** ข้อความต่อ Batch ตัวอย่าง: "B-2026-0004-2 / 3 · ห้อง L1" */
export const batchTitle = (batch) =>
  `${batch.batch_number} / ${batch.planned_batch_count}${batch.room_code ? ` · ห้อง ${batch.room_code}` : ''}`;
