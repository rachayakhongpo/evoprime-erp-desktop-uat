export const menuGroups = [
  [
    'Sales & Customer',
    'การขายและลูกค้า',
    'users',
    [
      ['ลูกค้า', '/settings/data/customers'],
      ['ใบเสนอราคา', '/quotations'],
      ['PO / SO ลูกค้า', '/customer-pos'],
    ],
  ],
  [
    'Finance Management',
    'การเงินและบัญชี',
    'wallet',
    [
      ['Dashboard การเงิน', '/finance/dashboard'],
      ['วางบิล / รับเงิน', '/billing'],
      ['ค่าใช้จ่าย / เจ้าหนี้', '/expenses'],
      ['รายงานการเงิน', '/finance/reports'],
      ['FlowAccount', '/accounting'],
      ['ปิดเดือน', '/accounting/close'],
    ],
  ],
  [
    'Warehouse Management',
    'คลังสินค้าและสต็อก',
    'box',
    [
      ['สต็อกสาร RM', '/stock'],
      ['สต็อกสาร WIP', '/stock/wip'],
      ['สต็อก Packaging', '/stock/packaging'],
      ['สต็อก FG', '/stock/fg'],
      ['กลุ่มสาร', '/settings/data/material-groups'],
      ['SKU สินค้า', '/settings/data/skus'],
      ['BOM และการตั้งค่า Loss', '/warehouse/bom'],
    ],
  ],
  [
    'Production Management',
    'การผลิตและจัดส่ง',
    'factory',
    [
      ['ใบสั่งผลิต', '/production-orders'],
      ['วางแผนการผลิต', '/planning'],
      ['จองวัตถุดิบ', '/planning/reservations'],
      ['Batch การผลิต', '/production'],
      ['ห้องผลิต', '/settings/data/production-rooms'],
      ['แพ็คสินค้า', '/packing'],
      ['จัดส่งสินค้า', '/shipping'],
    ],
  ],
  [
    'Procurement Management',
    'จัดซื้อและซัพพลายเออร์',
    'cart',
    [
      ['รายการจัดซื้อ / PR / PO', '/purchasing'],
      ['Supplier', '/settings/data/suppliers'],
    ],
  ],
  [
    'R&D & Product',
    'วิจัยและพัฒนาผลิตภัณฑ์',
    'flask',
    [
      ['โครงการ R&D', '/rd'],
      ['งานส่งต่อจาก R&D', '/rd-handoffs'],
    ],
  ],
  [
    'Quality Management',
    'ควบคุมคุณภาพ',
    'shield',
    [
      ['คิวตรวจ QC', '/qc'],
      ['แม่แบบ QC', '/settings/qc-forms'],
    ],
  ],
  [
    'Reports & Analytics',
    'รายงานและวิเคราะห์',
    'chart',
    [
      ['รายงานโรงงาน', '/reports'],
      ['Dashboard ฝ่าย', '/dashboard'],
    ],
  ],
  [
    'Organization & Admin',
    'องค์กรและการตั้งค่า',
    'menu',
    [
      ['บัญชีพนักงาน', '/settings/users'],
      ['จัดการสิทธิ์', '/settings/permissions'],
      ['ข้อมูลบริษัท', '/settings/company'],
      ['ตั้งค่าคลัง', '/settings/inventory'],
      ['หมวดค่าใช้จ่าย', '/settings/expense-categories'],
      ['ตั้งค่าบัญชี', '/settings/accounting'],
      ['นำเข้าข้อมูล', '/settings/import'],
      ['แจ้งเตือน LINE', '/settings/notifications'],
      ['Audit Log', '/settings/audit'],
      ['Google Drive', '/settings/drive-archive'],
    ],
  ],
  [
    'People Management',
    'บุคลากรและการประเมิน',
    'users',
    [
      ['ประเมินตนเอง', '/people/assessments/self'],
      ['ประเมินเพื่อนร่วมงาน', '/people/assessments/peer'],
      ['สรุปผลการประเมิน', '/people/assessment-report'],
    ],
  ],
  [
    'หน้าหลักและงาน',
    'ควบคุมการแสดงหน้าเริ่มต้นและรายการงาน',
    'menu',
    [
      ['หน้าหลัก (Dashboard)', '/'],
      ['งานของฉัน', '/tasks'],
    ],
  ],
];

const warehouseGroup = menuGroups.findIndex(([label]) => label === 'Warehouse Management');
const warehouseWorkflowRoutes = [
  '/settings/data/materials',
  '/warehouse/receiving',
  '/requisitions',
  '/stock/deductions',
  '/settings/data/storage-locations',
  '/labels/qr',
].map((base) => ({ base, group: warehouseGroup }));

export function roleMenuAllows(profile, path = '', operation = 'view') {
  if (!profile?.menuRules || profile.realPositionCode === 'developer') return true;
  path = path.replace(/\/+$/, '') || '/';
  const route = menuGroups
    .flatMap(([, , , items], group) => items.map(([, base]) => ({ base, group })))
    .concat(warehouseWorkflowRoutes)
    .filter(({ base }) => path === base || path.startsWith(base + '/'))
    .sort((a, b) => b.base.length - a.base.length)[0];
  if (!route) return true;
  const rules = profile.menuRules;
  const item = rules[route.base] ?? (route.base === '/stock/wip' ? rules['/stock'] : undefined);
  return (
    rules['group:' + route.group] !== false && item?.view !== false && item?.[operation] !== false
  );
}

export function menuRouteOperation(path, pattern) {
  if (pattern.split('/').includes('new')) return 'add';
  if (
    pattern.split('/').includes('edit') ||
    (path.startsWith('/settings/data/') && pattern.endsWith('/:id'))
  )
    return 'edit';
  return 'view';
}
