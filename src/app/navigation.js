/**
 * เมนูล่าง 4 ช่อง (ตาม mockup 01/03: งานของฉัน · ตารางงาน · ช่องที่ 3 · ช่องที่ 4)
 * กติกาสำคัญ:
 *  - ช่องที่ 3 ขึ้นกับตำแหน่ง: คลัง/QC = "สต็อก" (mockup 10-12) · ตำแหน่งอื่น = "ใบสั่งผลิต" (เอกสารทั้งหมด: PO ลูกค้า จัดซื้อ สต็อก)
 *  - ช่องที่ 4 ใน mockup คือ "ค้นหา" (เฟส 4) — ระหว่างนี้ใช้ "ตั้งค่า" เพื่อเข้าข้อมูลหลัก/ผู้ใช้/ออกจากระบบ
 *  - ช่องใดเลือกอยู่ ดูจาก path ขึ้นต้นตรงกับ matchPrefixes
 */
import { POSITIONS } from '../shared/constants/positions.js';
import { ICONS } from '../shared/ui/icons.js';

const STOCK_PREFIXES = ['/stock', '/warehouse', '/qc', '/requisitions', '/packing', '/shipping'];

export const NAVIGATION_ITEMS = [
  // หน้าแรก = Dashboard + งานของฉัน (คำตอบ PR #26 ข้อ 2) · alsoPrefixes = หน้าย่อยที่ยังนับเป็นช่องนี้
  {
    href: '#/',
    label: 'หน้าแรก',
    icon: ICONS.tasks,
    matchPrefixes: ['/'],
    exact: true,
    alsoPrefixes: ['/dashboard', '/tasks'],
  },
  { href: '#/planning', label: 'ตารางงาน', icon: ICONS.calendar, matchPrefixes: ['/planning'] },
  {
    href: '#/production-orders',
    label: 'ใบสั่งผลิต',
    icon: ICONS.document,
    matchPrefixes: [
      '/production-orders',
      '/customer-pos',
      '/purchasing',
      '/production',
      '/batches',
      '/billing',
      '/invoices',
      '/receipts',
      '/quotations',
      '/accounting',
      '/expenses',
      '/finance',
      '/reports',
      ...STOCK_PREFIXES,
    ],
  },
  { href: '#/settings', label: 'ตั้งค่า', icon: ICONS.menu, matchPrefixes: ['/settings', '/rd'] },
];

// ช่องที่ 3 ของคลัง/QC (mockup 10-12: งานของฉัน · ตารางงาน · สต็อก)
const STOCK_ITEM = {
  href: '#/stock',
  label: 'สต็อก',
  icon: ICONS.box,
  matchPrefixes: STOCK_PREFIXES,
};
const STOCK_FIRST_POSITIONS = [POSITIONS.WAREHOUSE, POSITIONS.QC];

/** เมนูของตำแหน่งนี้ ตัวอย่าง: 'warehouse' → [..., สต็อก, ตั้งค่า] · 'planner' → [..., ใบสั่งผลิต, ตั้งค่า] */
export function navigationItemsFor(positionCode) {
  if (!STOCK_FIRST_POSITIONS.includes(positionCode)) return NAVIGATION_ITEMS;
  return NAVIGATION_ITEMS.map((item, index) => (index === 2 ? STOCK_ITEM : item));
}

/** ตัวอย่าง: '/settings/data/materials' → "ตั้งค่า" · '/customer-pos/1' → "ใบสั่งผลิต" · '/' และ '/dashboard/qc' → "หน้าแรก" */
export function findActiveNavigationItem(path, items = NAVIGATION_ITEMS) {
  return (
    items.find((item) =>
      item.exact
        ? item.matchPrefixes.includes(path) ||
          (item.alsoPrefixes ?? []).some((prefix) => path.startsWith(prefix))
        : item.matchPrefixes.some((prefix) => path.startsWith(prefix))
    ) ?? null
  );
}
