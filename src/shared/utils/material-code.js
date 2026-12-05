/**
 * Code สาร (M-0001)
 * ทำอะไร: จัดรูปแบบ/ตรวจ Code สาร ให้ตรงกับฐานข้อมูล
 * กติกาสำคัญ (CLAUDE.md ข้อ 4, DECISIONS 2569-10-27):
 *  - Code = "M-" + เลขรันล้วน อย่างน้อย 4 หลัก ไม่สื่อประเภทสาร (กันเดาสูตร)
 *  - เลขจริงออกโดยฐานข้อมูล (sequence) เท่านั้น ฝั่งเว็บห้ามคิดเลขเอง กันเลขซ้ำเมื่อหลายคนสร้างพร้อมกัน
 *  - ตัวอย่าง: 1 → M-0001 · 42 → M-0042 · 10000 → M-10000 (เกิน 4 หลักก็ไม่ตัดทิ้ง)
 */
const MATERIAL_CODE_PREFIX = 'M-';
const MATERIAL_CODE_MIN_DIGITS = 4;
const MATERIAL_CODE_PATTERN = /^M-\d{4,}$/;

export function formatMaterialCode(runningNumber) {
  if (!Number.isInteger(runningNumber) || runningNumber < 1) {
    throw new Error(`เลขรัน Code สารต้องเป็นจำนวนเต็มตั้งแต่ 1 (ได้รับ ${runningNumber})`);
  }
  return MATERIAL_CODE_PREFIX + String(runningNumber).padStart(MATERIAL_CODE_MIN_DIGITS, '0');
}

export function isValidMaterialCode(code) {
  return typeof code === 'string' && MATERIAL_CODE_PATTERN.test(code);
}
