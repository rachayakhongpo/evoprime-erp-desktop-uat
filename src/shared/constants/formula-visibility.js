/**
 * ความลับสูตร — ใครเห็นอะไร (Blueprint 11.2)
 * ทำอะไร: ตารางสิทธิ์ฝั่ง UI ใช้ตัดสินว่าจะ "แสดงช่อง" ไหนบนหน้าจอ
 * กติกาสำคัญ:
 *  - ไฟล์นี้ไม่ใช่ตัวป้องกันข้อมูล! ตัวป้องกันจริงคือ RLS ในฐานข้อมูล
 *    (supabase/migrations/202611110004_formula_secrecy_rls.sql) ซึ่งไม่ส่งข้อมูลลับมาที่เครื่องเลย
 *  - ต้องตรงกับฟังก์ชัน can_see_material_names / can_see_formula_percentages / can_see_costs ใน SQL
 *    (มีเทสต์ใน tests/unit/formula-visibility.test.js และ tests/db/)
 *
 * | ตำแหน่ง              | ชื่อสารจริง | Code | สูตร % | ต้นทุน/ราคาซื้อ |
 * | ผู้บริหาร / R&D       |     ✓      |  ✓   |   ✓    |       ✓        |
 * | จัดซื้อ               |     ✓      |  ✓   |   ✗    |       ✓        |
 * | คลัง / QC            |     ✓      |  ✓   |   ✗    |       ✗        |
 * | ผู้จัดการโรงงาน        |     ✓      |  ✓   |   ✗    |       ✗        |
 * | วางแผน               |     ✗      |  ✓   |   ✗    |       ✗        |
 * | ผลิต / แพ็ค / ผู้ช่วย |     ✗      |  ✓   |   ✗    |       ✗        |
 * ผู้จัดการโรงงาน และคอลัมน์ "ต้นทุน" ไม่อยู่ใน 11.2 — เจ้าของโปรเจกต์ยืนยันตามตารางนี้ 2569-11-24
 * ผู้พัฒนาระบบ (ชุด 28): ไม่เห็นชื่อสารจริง/% สูตร/ต้นทุน แม้สลับดูในฐานะผู้บริหาร/R&D/จัดซื้อ
 *   → แอปเรียก setSecretsLocked(true) เมื่อตำแหน่งจริงเป็นผู้พัฒนาระบบ (ฐานข้อมูลบังคับเองอยู่แล้ว)
 */
import { POSITIONS } from './positions.js';

// ล็อกความลับสูตรทั้งแอป (บัญชีผู้พัฒนาระบบ) — ตั้งจาก app-context ทุกครั้งที่ profile เปลี่ยน
let secretsLocked = false;

/** ตัวอย่าง: setSecretsLocked(true) → canSeeMaterialNames('executive') = false */
export function setSecretsLocked(locked) {
  secretsLocked = Boolean(locked);
}

const MATERIAL_NAME_VIEWERS = new Set([
  POSITIONS.EXECUTIVE,
  POSITIONS.RD,
  POSITIONS.PURCHASING,
  POSITIONS.WAREHOUSE,
  POSITIONS.QC,
  POSITIONS.FACTORY_MANAGER,
]);

const FORMULA_PERCENTAGE_VIEWERS = new Set([POSITIONS.EXECUTIVE, POSITIONS.RD]);

const COST_VIEWERS = new Set([POSITIONS.EXECUTIVE, POSITIONS.RD, POSITIONS.PURCHASING]);

/** ทุกตำแหน่งเห็น Code (M-0001) ได้ — ใบชั่ง/ใบผลิต/ฉลาก ใช้ Code */
export function canSeeMaterialCode(positionCode) {
  return Object.values(POSITIONS).includes(positionCode);
}

export function canSeeMaterialNames(positionCode) {
  return !secretsLocked && MATERIAL_NAME_VIEWERS.has(positionCode);
}

export function canSeeFormulaPercentages(positionCode) {
  return !secretsLocked && FORMULA_PERCENTAGE_VIEWERS.has(positionCode);
}

export function canSeeCosts(positionCode) {
  return !secretsLocked && COST_VIEWERS.has(positionCode);
}

// ราคาขาย/ใบวางบิล/รับเงิน (ชุด 11) — ต้องตรงกับ can_see_billing() ใน SQL · ชุด 27: + หัวหน้าบัญชี
const BILLING_VIEWERS = new Set([
  POSITIONS.EXECUTIVE,
  POSITIONS.FINANCE,
  POSITIONS.CHIEF_ACCOUNTANT,
]);

/** ตัวอย่าง: canSeeBilling('finance') → true · canSeeBilling('packing') → false */
export function canSeeBilling(positionCode) {
  return BILLING_VIEWERS.has(positionCode);
}

/**
 * ชื่อที่ใช้แสดงสาร: ตำแหน่งที่เห็นชื่อจริงได้ → "M-0001 · วิตามินซี" · ตำแหน่งอื่น → "M-0001"
 * (ถ้าฐานข้อมูลไม่ส่งชื่อมา materialName จะเป็น null อยู่แล้ว ฟังก์ชันนี้กันพลาดอีกชั้น)
 */
export function formatMaterialLabel(positionCode, materialCode, materialName) {
  if (canSeeMaterialNames(positionCode) && materialName) return `${materialCode} · ${materialName}`;
  return materialCode;
}
