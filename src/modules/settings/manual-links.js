/**
 * ลิงก์ "ดาวน์โหลดคู่มือของฉัน" (คู่มืออบรม PDF แยกตามตำแหน่ง — สร้างด้วย npm run manuals)
 * กติกาสำคัญ:
 *  - ไฟล์อยู่ที่ docs/manuals/<code>.pdf ใน repo · ตอน build ถูกคัดลอกไปเสิร์ฟที่ /manuals/<code>.pdf (vite.config.js)
 *  - "คู่มือของฉัน" = ตำแหน่งที่กำลังใช้อยู่ (ถ้าผู้บริหารดูในฐานะคลัง → ได้คู่มือคลัง)
 *  - ผู้บริหาร / ผู้พัฒนาระบบ (ตำแหน่งจริง) เห็นลิงก์คู่มือครบทุกตำแหน่ง ไว้ส่งให้พนักงาน/ใช้อบรม/ช่วยแก้ปัญหา
 *  ตัวอย่าง: manualLinksFor('warehouse', 'warehouse') → { mine: { href: '/manuals/warehouse.pdf', label: 'คู่มือคลังสินค้า' }, all: [] }
 */
import { POSITION_NAMES_TH, POSITIONS } from '../../shared/constants/positions.js';

// เรียงตามลำดับในหน้าจอ (เหมือนลำดับงานในโรงงาน)
export const MANUAL_POSITION_CODES = Object.freeze([
  POSITIONS.EXECUTIVE,
  POSITIONS.FACTORY_MANAGER,
  POSITIONS.PLANNER,
  POSITIONS.PURCHASING,
  POSITIONS.WAREHOUSE,
  POSITIONS.QC,
  POSITIONS.PRODUCTION,
  POSITIONS.PACKING,
  POSITIONS.FINANCE,
  POSITIONS.CHIEF_ACCOUNTANT,
  POSITIONS.RD,
  POSITIONS.ASSISTANT,
  POSITIONS.DEVELOPER,
]);

const SEES_ALL_MANUALS = new Set([POSITIONS.EXECUTIVE, POSITIONS.DEVELOPER]);

function manualLink(code) {
  return { code, href: `/manuals/${code}.pdf`, label: `คู่มือ${POSITION_NAMES_TH[code]}` };
}

/** คืน { mine, all } — mine = null ถ้ายังไม่มีตำแหน่ง · all มีเฉพาะผู้บริหาร/ผู้พัฒนาระบบ */
export function manualLinksFor(positionCode, realPositionCode = positionCode) {
  const mine = MANUAL_POSITION_CODES.includes(positionCode) ? manualLink(positionCode) : null;
  const all = SEES_ALL_MANUALS.has(realPositionCode) ? MANUAL_POSITION_CODES.map(manualLink) : [];
  return { mine, all };
}
