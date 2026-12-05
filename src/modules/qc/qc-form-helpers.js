/**
 * ตัวช่วยฟอร์ม QC ปรับได้ (ฟังก์ชันล้วน เทสต์ได้)
 * ตัวอย่าง: ความชื้น max 6 → " · เกณฑ์ ≤ 6" · ค่า 6.4 → นอกเกณฑ์
 */
import { formatNumber } from '../../shared/utils/thai-format.js';

export const QC_FIELD_TYPES = [
  { value: 'pass_fail', label: 'ผ่าน/ไม่ผ่าน' },
  { value: 'number', label: 'ตัวเลข (min-max)' },
  { value: 'choice', label: 'ตัวเลือก' },
  { value: 'text', label: 'ข้อความ' },
  { value: 'photo', label: 'รูป' },
];

export const QC_CHECKPOINTS = [
  { value: 'receiving', label: 'QC รับเข้า (วัตถุดิบ/บรรจุภัณฑ์)' },
  { value: 'fg_release', label: 'QC FG ก่อนพร้อมส่ง' },
  { value: 'mixing', label: 'QC ขั้นผสม' },
  { value: 'filling', label: 'QC ขั้นบรรจุ' },
];

/** ข้อความเกณฑ์ ตัวอย่าง: {min:null,max:6} → " · เกณฑ์ ≤ 6" · {min:2,max:4} → " · เกณฑ์ 2–4" */
export function describeCriteria(field) {
  const hasMin = field.min_value !== null && field.min_value !== undefined;
  const hasMax = field.max_value !== null && field.max_value !== undefined;
  if (field.field_type !== 'number' || (!hasMin && !hasMax)) return '';
  if (hasMin && hasMax)
    return ` · เกณฑ์ ${formatNumber(field.min_value, 4)}–${formatNumber(field.max_value, 4)}`;
  return hasMax
    ? ` · เกณฑ์ ≤ ${formatNumber(field.max_value, 4)}`
    : ` · เกณฑ์ ≥ ${formatNumber(field.min_value, 4)}`;
}

/** ค่าตัวเลขนอกเกณฑ์ไหม (ค่าว่าง = ยังไม่ตัดสิน → false) */
export function isOutOfRange(field, rawValue) {
  if (
    field.field_type !== 'number' ||
    rawValue === '' ||
    rawValue === null ||
    rawValue === undefined
  )
    return false;
  const value = Number(rawValue);
  if (field.min_value !== null && field.min_value !== undefined && value < Number(field.min_value))
    return true;
  return (
    field.max_value !== null && field.max_value !== undefined && value > Number(field.max_value)
  );
}

/**
 * แถวในหน้าแก้แม่แบบ → JSON สำหรับ save_qc_form_template
 * ตัวอย่าง: { label: 'สภาพซีล', fieldType: 'choice', optionsText: 'ปกติ, มีรอยย่น' } → options ['ปกติ','มีรอยย่น']
 * @returns {{ fields: object[], error: string|null }}
 */
export function buildTemplateFields(rows) {
  const fields = [];
  for (const [index, row] of rows.entries()) {
    const label = row.label.trim();
    if (!label) return { fields: [], error: `แถวที่ ${index + 1}: ใส่ชื่อช่อง` };
    const field = { label, field_type: row.fieldType, is_required: Boolean(row.isRequired) };
    if (row.fieldType === 'number') {
      field.unit = row.unit?.trim() || null;
      field.min_value =
        row.minValue === '' || row.minValue === null || row.minValue === undefined
          ? null
          : Number(row.minValue);
      field.max_value =
        row.maxValue === '' || row.maxValue === null || row.maxValue === undefined
          ? null
          : Number(row.maxValue);
      if (field.min_value !== null && field.max_value !== null && field.min_value > field.max_value)
        return { fields: [], error: `"${label}": ค่าต่ำสุดมากกว่าค่าสูงสุด` };
    }
    if (row.fieldType === 'choice') {
      field.options = (row.optionsText ?? '')
        .split(',')
        .map((option) => option.trim())
        .filter(Boolean);
      if (field.options.length < 2)
        return { fields: [], error: `"${label}": ตัวเลือกต้องมีอย่างน้อย 2 ตัว (คั่นด้วย ,)` };
    }
    fields.push(field);
  }
  if (!fields.length) return { fields: [], error: 'ฟอร์มต้องมีอย่างน้อย 1 ช่อง' };
  return { fields, error: null };
}
