/**
 * สีประจำตำแหน่ง (ตาม docs/mockups/README.md "สีมาตรฐาน")
 * ใช้เป็นสีเน้น (เมนูที่เลือก ปุ่มหลักของหน้างาน) ให้แต่ละฝ่ายจำหน้าจอตัวเองได้
 *   กรมท่า = สำนักงาน/ผู้บริหาร · ม่วง = วางแผน/ผลิต · เขียวน้ำทะเล = คลัง/QC · ทอง = แพ็ค/ส่ง
 *   เทา = ผู้พัฒนาระบบ (ชุด 28 · อ่านอย่างเดียว — สีกลางแยกจากทุกฝ่ายชัดเจน)
 * ตำแหน่งที่ mockup ไม่ระบุ (จัดซื้อ R&D ผู้จัดการ ผู้ช่วย) จัดตามงานใกล้เคียง — รอทบทวน
 */
import { POSITIONS } from './positions.js';

const ACCENT_BY_POSITION = {
  [POSITIONS.EXECUTIVE]: 'var(--color-navy)',
  [POSITIONS.FACTORY_MANAGER]: 'var(--color-navy)',
  [POSITIONS.PURCHASING]: 'var(--color-navy)',
  [POSITIONS.PLANNER]: 'var(--color-purple)',
  [POSITIONS.PRODUCTION]: 'var(--color-purple)',
  [POSITIONS.RD]: 'var(--color-purple)',
  [POSITIONS.WAREHOUSE]: 'var(--color-teal)',
  [POSITIONS.QC]: 'var(--color-teal)',
  [POSITIONS.PACKING]: 'var(--color-gold)',
  [POSITIONS.ASSISTANT]: 'var(--color-gold)',
  [POSITIONS.DEVELOPER]: 'var(--color-gray)',
};

export function accentColorFor(positionCode) {
  return ACCENT_BY_POSITION[positionCode] ?? 'var(--color-purple)';
}
