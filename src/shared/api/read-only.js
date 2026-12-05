/**
 * บัญชีอ่านอย่างเดียว (ตำแหน่ง "ผู้พัฒนาระบบ" — ชุด 28)
 * ทำอะไร: ตัดสินฝั่งหน้าจอว่าการเรียกฐานข้อมูลครั้งนี้เป็น "การเขียน" ไหม → ไม่ส่งไปเลย + ขึ้นข้อความ + จดลง audit
 * กติกาสำคัญ:
 *  - ไฟล์นี้ไม่ใช่ตัวป้องกันข้อมูล! ฐานข้อมูลปฏิเสธเองทุกตาราง ทุก RPC (is_read_only_user + trigger ทุกตาราง)
 *    ไฟล์นี้แค่ให้ข้อความชัดและจดว่ากดปุ่มอะไร (ตรวจย้อนหลังได้)
 *  - ตรวจจาก "ตำแหน่งจริง" เสมอ — สลับดูในฐานะผู้บริหารแล้วก็ยังอ่านอย่างเดียว
 *  - ปุ่มบันทึก/อนุมัติ/เพิ่ม/ลบ ยังแสดงตามตำแหน่งที่สลับดู (ให้เห็นว่าหน้านี้มีปุ่มอะไร) แต่กดแล้วขึ้นข้อความนี้
 *  - ชุด 29 (คำตอบ PR #36): หน้าการเงิน/R&D ยังเปิดได้ (ดูว่าหน้าทำงาน) แต่ฐานข้อมูลไม่ส่งแถวมา
 *    → หน้าจอขึ้นแถบแจ้งว่า "เป็นความลับ" แทนหน้าเปล่า และยอดเงินเป็น •••
 */
import { POSITIONS } from '../constants/positions.js';

/** ข้อความที่พนักงานเห็นเมื่อกดปุ่มเขียน · ตัวอย่าง: กด "บันทึกลูกค้า" → "บัญชีผู้พัฒนาระบบดูได้อย่างเดียว" */
export const READ_ONLY_MESSAGE = 'บัญชีผู้พัฒนาระบบดูได้อย่างเดียว';

/** ข้อความที่ฐานข้อมูลส่งกลับ (ต้องตรง public.read_only_message() ใน migration ชุด 28) */
export const DATABASE_READ_ONLY_MESSAGE =
  'ตำแหน่งผู้พัฒนาระบบเป็นแบบอ่านอย่างเดียว — แก้ไขข้อมูลไม่ได้';

/**
 * RPC ที่บัญชีอ่านอย่างเดียวเรียกได้ (ไม่เขียนข้อมูล หรือเป็นข้อยกเว้นที่ฐานข้อมูลอนุญาต)
 * RPC อื่นส่งไปให้ฐานข้อมูลตัดสิน (รายงาน/Dashboard เป็นการอ่าน → ผ่าน · อนุมัติ/ปิดเดือน → ฐานข้อมูลปฏิเสธ)
 */
const ALWAYS_ALLOWED_RPCS = new Set(['update_employee_access', 'log_read_only_denial']);

/**
 * Edge Function ที่ทำงานแทนผู้ใช้ (เชิญพนักงาน · ส่งไฟล์ขึ้น Drive · เก็บถาวร audit · ส่ง LINE)
 * = การเขียนทั้งหมด → ไม่เรียกเลย (ฝั่ง Edge Function ปฏิเสธซ้ำอีกชั้น)
 */
const WRITE_FUNCTIONS = new Set(['invite-employee', 'drive-sync', 'audit-archive', 'line-notify']);

/** ตัวอย่าง: { realPositionCode: 'developer', viewingAs: 'executive' } → true · ผู้บริหาร → false */
export const isReadOnlyProfile = (profile) => profile?.realPositionCode === POSITIONS.DEVELOPER;

export const isAlwaysAllowedRpc = (functionName) => ALWAYS_ALLOWED_RPCS.has(functionName);

export const isWriteFunction = (functionName) => WRITE_FUNCTIONS.has(functionName);

/** error จากฐานข้อมูลเป็นการปฏิเสธเพราะอ่านอย่างเดียวไหม · ตัวอย่าง: { message: 'ตำแหน่งผู้พัฒนาระบบ…' } → true */
export function isReadOnlyDatabaseError(error) {
  if (!error) return false;
  return (
    error.hint === 'read_only_user' ||
    String(error.message ?? '').includes(DATABASE_READ_ONLY_MESSAGE)
  );
}

/** หน้าที่กดอยู่ (เก็บไว้ใน audit ว่ากดจากหน้าไหน) · ตัวอย่าง: '#/customers/new' */
export function currentScreen() {
  return typeof window === 'undefined' ? null : (window.location?.hash ?? null);
}

/** แถบแจ้งบนหน้าการเงิน (ชุด 29) — ราคาขาย ยอดเงิน ใบแจ้งหนี้ รับเงิน ค่าใช้จ่าย */
export const FINANCE_SECRET_MESSAGE = 'ข้อมูลการเงินเป็นความลับ ไม่แสดงสำหรับตำแหน่งนี้';

/** แถบแจ้งบนหน้า R&D (คำตอบ PR #36 ข้อ 2) — แทนหน้าเปล่า */
export const RD_SECRET_MESSAGE = 'ข้อมูล R&D เป็นความลับ ไม่แสดงสำหรับตำแหน่งนี้';

// หน้าที่เนื้อหาหลักเป็นเงิน (ฐานข้อมูลไม่ส่งแถวมาให้ผู้พัฒนาระบบ)
const FINANCE_PATH_PREFIXES = [
  '/billing',
  '/invoices',
  '/receipts',
  '/expenses',
  '/accounting',
  '/finance',
  '/quotations',
  '/settings/accounting',
];

const startsWithSegment = (path, prefix) => path === prefix || path.startsWith(`${prefix}/`);

/**
 * ข้อความแถบแจ้งความลับของหน้านี้ (หรือ null = ไม่ต้องแสดง)
 * ตัวอย่าง: ('/billing/tab/invoices', true) → ข้อความการเงิน · ('/rd', true) → ข้อความ R&D
 *           ('/billing', false) → null (ผู้บริหารตัวจริงเห็นข้อมูลปกติ) · ('/stock', true) → null
 */
export function secretNoticeFor(path, isReadOnly) {
  if (!isReadOnly || !path) return null;
  const cleanPath = String(path).replace(/^#/, '').split('?')[0];
  if (startsWithSegment(cleanPath, '/rd')) return RD_SECRET_MESSAGE;
  if (FINANCE_PATH_PREFIXES.some((prefix) => startsWithSegment(cleanPath, prefix)))
    return FINANCE_SECRET_MESSAGE;
  return null;
}
