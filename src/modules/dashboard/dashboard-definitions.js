/**
 * นิยาม Dashboard ต่อฝ่าย: ตัวเลขใหญ่ (kpis) + กราฟ (charts) + ป้ายภาษาไทย
 * ทำอะไร: จับคู่ key ที่ฐานข้อมูลคืน (department_dashboard ใน migration ชุด 20) กับชื่อ/รูปแบบตัวเลข/ลิงก์
 * กติกาสำคัญ:
 *  - ตัวเลขทุกตัวมาจากฐานข้อมูล (คำนวณจากข้อมูลจริง ผ่าน RLS ของผู้ดู) — หน้านี้ไม่มีช่องกรอกมือ
 *  - ฝ่ายที่แต่ละตำแหน่งเห็น: dashboardsFor() · ต้นทุน/กำไรเฉพาะผู้บริหาร (ฐานข้อมูลคืน null ให้ตำแหน่งอื่น)
 */
import { POSITIONS } from '../../shared/constants/positions.js';
import { PLAN_ACTIVITY_TYPES } from '../../shared/constants/plan-activity-types.js';
import { PRODUCTION_ORDER_STATUSES } from '../../shared/constants/production-order-status.js';
import { formatMoney, formatNumber } from '../../shared/utils/thai-format.js';

/** รูปแบบตัวเลข · ตัวอย่าง: count 1234 → "1,234" · money 1500 → "1,500.00" · percent 98.5 → "98.5%" */
export const FORMATS = Object.freeze({
  count: (value) => formatNumber(value, 0),
  units: (value) => formatNumber(value, 0),
  money: (value) => formatMoney(value),
  percent: (value) => `${formatNumber(value, 1)}%`,
  signedPercent: (value) => `${Number(value) > 0 ? '+' : ''}${formatNumber(value, 2)}%`,
  yesNo: (value) => (Number(value) ? 'ปิดแล้ว' : 'ยังไม่ปิด'),
});

/** ค่าที่แสดง: null = "—" (ไม่มีข้อมูล/ไม่มีสิทธิ์เห็น) */
export function formatValue(value, format) {
  if (value === null || value === undefined || value === '') return '—';
  return (FORMATS[format] ?? FORMATS.count)(Number(value));
}

const THAI_SHORT_MONTHS = [
  'ม.ค.',
  'ก.พ.',
  'มี.ค.',
  'เม.ย.',
  'พ.ค.',
  'มิ.ย.',
  'ก.ค.',
  'ส.ค.',
  'ก.ย.',
  'ต.ค.',
  'พ.ย.',
  'ธ.ค.',
];

/** ป้ายวันที่สั้น · ตัวอย่าง: '2026-12-02' → "2 ธ.ค." */
export function shortDayLabel(dateKey) {
  const [, month, day] = String(dateKey).split('-').map(Number);
  return `${day} ${THAI_SHORT_MONTHS[month - 1]}`;
}

/** ป้ายเดือน · ตัวอย่าง: '2026-11' → "พ.ย. 69" (พ.ศ. 2 หลัก) */
export function shortMonthLabel(monthKey) {
  const [year, month] = String(monthKey).split('-').map(Number);
  return `${THAI_SHORT_MONTHS[month - 1]} ${String(year + 543).slice(-2)}`;
}

const fromStatusMap = (map) => (key) => map[key]?.label ?? key;
const fromMap = (map) => (key) => map[key] ?? key;

const BATCH_STEP_LABELS = {
  waiting: 'รอเริ่ม',
  weighing: 'ขั้นชั่ง',
  mixing: 'ขั้นผสม',
  filling: 'ขั้นบรรจุ',
  awaiting_close: 'รอปิด Batch',
};
const PURCHASE_ORDER_LABELS = {
  draft: 'ร่าง',
  pending_approval: 'รออนุมัติ',
  approved: 'อนุมัติแล้ว',
  cancelled: 'ยกเลิก',
};
const DELIVERY_LABELS = {
  pending_release: 'รออนุมัติปล่อย',
  released: 'รอออกรถ',
  in_transit: 'กำลังส่ง',
  delivered: 'ถึงแล้ว (ในช่วง)',
};
const CHECKPOINT_LABELS = { receiving: 'รับเข้า', in_process: 'ระหว่างผลิต', fg_release: 'FG' };
const ISSUE_LABELS = {
  machine_down: 'เครื่องเสีย/หยุด',
  material_shortage: 'สารไม่พอ',
  waste: 'ของเสีย',
  quality: 'คุณภาพผิดปกติ',
  waiting: 'หยุดรอ',
  other: 'อื่น ๆ',
};
const BOM_LABELS = { draft: 'ร่าง', active: 'ใช้งานอยู่', archived: 'เก็บแล้ว' };
const AGING_LABELS = {
  not_due: 'ยังไม่ถึงกำหนด',
  '1_30': 'เกิน 1-30 วัน',
  '31_60': 'เกิน 31-60 วัน',
  '61_90': 'เกิน 61-90 วัน',
  over_90: 'เกิน 90 วัน',
};
const DEPARTMENT_LABELS = {
  purchasing: 'จัดซื้อ (PO รออนุมัติ)',
  planner: 'วางแผน (ขอเลื่อน)',
  warehouse: 'คลัง (ปรับยอด + ใบเบิก)',
  qc: 'QC (รอตรวจ)',
  production: 'ผลิต (ปัญหาค้าง)',
  packing: 'ส่งของ (รอปล่อย)',
};

/**
 * ฝ่ายทั้งหมด (ลำดับ = ลำดับแท็บของผู้บริหาร)
 * kpis: key · label · format · href (แตะแล้วไปหน้าทำงาน) · tone (สีเน้นเมื่อ > 0 เช่น งานค้าง)
 * charts: key · title · format · labelFor(key) แปลงป้ายแท่ง
 */
export const DEPARTMENTS = Object.freeze({
  overview: {
    title: 'ภาพรวมโรงงาน',
    kpis: [
      {
        key: 'produced_units',
        label: 'ผลิตได้ (ชิ้น)',
        format: 'units',
        href: '#/reports/production',
      },
      { key: 'shipped_units', label: 'ส่งออก (ชิ้น)', format: 'units', href: '#/reports/delivery' },
      {
        key: 'average_yield',
        label: 'Yield เฉลี่ย',
        format: 'percent',
        href: '#/reports/production',
      },
      { key: 'total_pending', label: 'งานค้างรวม', format: 'count', tone: 'red' },
      {
        key: 'sales',
        label: 'ยอดขาย (ก่อน VAT)',
        format: 'money',
        href: '#/finance/dashboard',
        hideWhenNull: true,
      },
      {
        key: 'gross_profit',
        label: 'กำไรขั้นต้น',
        format: 'money',
        href: '#/finance/dashboard',
        hideWhenNull: true,
      },
    ],
    charts: [
      {
        key: 'produced_per_day',
        title: 'ผลิตได้ต่อวัน (ชิ้น)',
        format: 'units',
        labelFor: shortDayLabel,
      },
      {
        key: 'shipped_per_day',
        title: 'ส่งออกต่อวัน (ชิ้น)',
        format: 'units',
        labelFor: shortDayLabel,
      },
      {
        key: 'pending_by_department',
        title: 'งานค้างต่อฝ่าย',
        format: 'count',
        labelFor: fromMap(DEPARTMENT_LABELS),
      },
      {
        key: 'profit_by_sku',
        title: 'กำไรขั้นต้นต่อ SKU (ผู้บริหาร)',
        format: 'money',
        hideWhenEmpty: true,
      },
    ],
  },
  planner: {
    title: 'วางแผนผลิต',
    kpis: [
      {
        key: 'open_customer_pos',
        label: 'PO ลูกค้าเปิดอยู่',
        format: 'count',
        href: '#/customer-pos',
      },
      {
        key: 'active_orders',
        label: 'ใบสั่งผลิตที่ยังไม่ปิด',
        format: 'count',
        href: '#/production-orders',
      },
      {
        key: 'overdue_orders',
        label: 'เลยกำหนด',
        format: 'count',
        tone: 'red',
        href: '#/production-orders',
      },
      {
        key: 'missing_materials',
        label: 'สารขาด (รายการ)',
        format: 'count',
        tone: 'red',
        href: '#/planning/reservations',
      },
      {
        key: 'pending_reschedules',
        label: 'ขอเลื่อนรออนุมัติ',
        format: 'count',
        tone: 'gold',
        href: '#/planning',
      },
      { key: 'orders_created', label: 'ใบสั่งผลิตใหม่ในช่วง', format: 'count' },
    ],
    charts: [
      {
        key: 'orders_by_status',
        title: 'ใบสั่งผลิตตามสถานะ',
        format: 'count',
        labelFor: fromStatusMap(PRODUCTION_ORDER_STATUSES),
      },
      {
        key: 'schedule_next_7_days',
        title: 'ตารางงาน 7 วันข้างหน้า (การ์ดงาน)',
        format: 'count',
        labelFor: shortDayLabel,
      },
      {
        key: 'activities_by_type',
        title: 'งาน 7 วันข้างหน้าตามขั้น',
        format: 'count',
        labelFor: fromStatusMap(PLAN_ACTIVITY_TYPES),
      },
    ],
  },
  purchasing: {
    title: 'จัดซื้อ',
    kpis: [
      {
        key: 'po_pending_approval',
        label: 'PO รออนุมัติ',
        format: 'count',
        tone: 'gold',
        href: '#/purchasing',
      },
      { key: 'po_awaiting_delivery', label: 'PO รอของเข้า', format: 'count', href: '#/purchasing' },
      {
        key: 'deliveries_due_today',
        label: 'ของเข้าวันนี้',
        format: 'count',
        href: '#/purchasing',
      },
      {
        key: 'deliveries_overdue',
        label: 'เลยนัดส่ง',
        format: 'count',
        tone: 'red',
        href: '#/purchasing',
      },
      {
        key: 'below_reorder',
        label: 'ต่ำกว่าจุดสั่งซื้อ',
        format: 'count',
        tone: 'red',
        href: '#/stock',
      },
      { key: 'po_approved_in_period', label: 'PO อนุมัติในช่วง', format: 'count' },
    ],
    charts: [
      {
        key: 'late_suppliers',
        title: 'Supplier ส่งช้า (ครั้ง · ตามวันนัดในช่วง)',
        format: 'count',
      },
      {
        key: 'deliveries_next_7_days',
        title: 'นัดส่ง 7 วันข้างหน้า',
        format: 'count',
        labelFor: shortDayLabel,
      },
      {
        key: 'po_by_status',
        title: 'PO ที่สร้างในช่วง ตามสถานะ',
        format: 'count',
        labelFor: fromMap(PURCHASE_ORDER_LABELS),
      },
    ],
  },
  warehouse: {
    title: 'คลังสินค้า',
    kpis: [
      {
        key: 'receipts_today',
        label: 'รับเข้าวันนี้',
        format: 'count',
        href: '#/warehouse/receiving',
      },
      { key: 'awaiting_qc', label: 'รอ QC', format: 'count', tone: 'gold', href: '#/qc' },
      {
        key: 'requisitions_to_issue',
        label: 'ใบเบิกรอจ่าย',
        format: 'count',
        tone: 'gold',
        href: '#/requisitions',
      },
      { key: 'below_reorder', label: 'สต็อกต่ำ', format: 'count', tone: 'red', href: '#/stock' },
      { key: 'near_expiry', label: 'ใกล้หมดอายุ', format: 'count', tone: 'red', href: '#/stock' },
      {
        key: 'adjustments_pending',
        label: 'ปรับยอดรออนุมัติ',
        format: 'count',
        tone: 'gold',
        href: '#/stock',
      },
      { key: 'fg_on_hand', label: 'FG คงเหลือ (ชิ้น)', format: 'units', href: '#/stock' },
      { key: 'fg_in_today', label: 'FG เข้าวันนี้', format: 'units' },
      { key: 'fg_out_today', label: 'FG ออกวันนี้', format: 'units' },
    ],
    charts: [
      {
        key: 'receipts_per_day',
        title: 'ใบรับของต่อวัน',
        format: 'count',
        labelFor: shortDayLabel,
      },
      {
        key: 'requisitions_issued_per_day',
        title: 'จ่ายใบเบิกต่อวัน (รอบ)',
        format: 'count',
        labelFor: shortDayLabel,
      },
      { key: 'fg_by_sku', title: 'FG คงเหลือต่อ SKU (ชิ้น)', format: 'units' },
    ],
  },
  qc: {
    title: 'QC',
    kpis: [
      {
        key: 'awaiting_receiving',
        label: 'รอตรวจรับเข้า',
        format: 'count',
        tone: 'gold',
        href: '#/qc',
      },
      {
        key: 'awaiting_in_process',
        label: 'รอตรวจระหว่างผลิต',
        format: 'count',
        tone: 'gold',
        href: '#/production',
      },
      { key: 'awaiting_fg', label: 'รอตรวจ FG', format: 'count', tone: 'gold', href: '#/qc' },
      { key: 'passed', label: 'ผ่านในช่วง', format: 'count' },
      { key: 'failed', label: 'ไม่ผ่านในช่วง', format: 'count', tone: 'red', href: '#/reports/qc' },
      { key: 'pass_rate', label: '% ผ่าน', format: 'percent' },
    ],
    charts: [
      {
        key: 'pass_rate_per_day',
        title: '% ผ่านต่อวัน',
        format: 'percent',
        labelFor: shortDayLabel,
      },
      {
        key: 'failed_by_checkpoint',
        title: 'ไม่ผ่านตามจุดตรวจ',
        format: 'count',
        labelFor: fromMap(CHECKPOINT_LABELS),
      },
      { key: 'failure_causes', title: 'สาเหตุไม่ผ่าน (หัวข้อในฟอร์ม)', format: 'count' },
    ],
  },
  production: {
    title: 'ผลิต',
    kpis: [
      { key: 'batches_in_progress', label: 'Batch กำลังทำ', format: 'count', href: '#/production' },
      {
        key: 'batches_closed',
        label: 'Batch ปิดในช่วง',
        format: 'count',
        href: '#/reports/production',
      },
      { key: 'produced_units', label: 'ผลิตได้ (ชิ้น)', format: 'units' },
      { key: 'average_yield', label: 'Yield เฉลี่ย', format: 'percent' },
      {
        key: 'open_issues',
        label: 'ปัญหาที่ยังไม่แก้',
        format: 'count',
        tone: 'red',
        href: '#/production',
      },
      {
        key: 'awaiting_receipt',
        label: 'สารส่งมา รอรับ',
        format: 'count',
        tone: 'gold',
        href: '#/requisitions',
      },
    ],
    charts: [
      {
        key: 'batches_by_step',
        title: 'Batch ที่ยังไม่ปิด ตามขั้น',
        format: 'count',
        labelFor: fromMap(BATCH_STEP_LABELS),
      },
      { key: 'yield_per_batch', title: 'Yield ต่อ Batch (ล่าสุด)', format: 'percent' },
      { key: 'waste_by_cause', title: 'ของเสียตามสาเหตุ (ครั้ง)', format: 'count' },
      {
        key: 'issues_by_type',
        title: 'ปัญหาที่แจ้งในช่วง ตามประเภท',
        format: 'count',
        labelFor: fromMap(ISSUE_LABELS),
      },
    ],
  },
  packing: {
    title: 'แพ็ค / ส่งของ',
    kpis: [
      {
        key: 'awaiting_packing',
        label: 'รอแพ็ค (ใบสั่งผลิต)',
        format: 'count',
        tone: 'gold',
        href: '#/packing',
      },
      { key: 'fg_ready_lots', label: 'Lot FG พร้อมส่ง', format: 'count', href: '#/shipping' },
      {
        key: 'dn_pending_release',
        label: 'ใบส่งของรออนุมัติปล่อย',
        format: 'count',
        tone: 'gold',
        href: '#/shipping',
      },
      { key: 'dn_released', label: 'รอออกรถ', format: 'count', href: '#/shipping' },
      { key: 'dn_in_transit', label: 'กำลังส่ง', format: 'count', href: '#/shipping' },
      { key: 'dn_dispatched', label: 'ออกรถในช่วง', format: 'count', href: '#/reports/delivery' },
      {
        key: 'on_time_percent',
        label: 'ส่งตรงเวลา',
        format: 'percent',
        href: '#/reports/delivery',
      },
    ],
    charts: [
      {
        key: 'delivery_notes_by_status',
        title: 'ใบส่งของตามสถานะ',
        format: 'count',
        labelFor: fromMap(DELIVERY_LABELS),
      },
      {
        key: 'dispatches_per_day',
        title: 'ออกรถต่อวัน (ใบ)',
        format: 'count',
        labelFor: shortDayLabel,
      },
      { key: 'late_by_customer', title: 'ส่งช้าตามลูกค้า (ใบ)', format: 'count' },
    ],
  },
  finance: {
    title: 'การเงิน',
    kpis: [
      { key: 'sales', label: 'ยอดขายในช่วง (ก่อน VAT)', format: 'money', href: '#/billing' },
      { key: 'receivables', label: 'ลูกหนี้คงค้าง', format: 'money', href: '#/billing' },
      {
        key: 'receivables_overdue',
        label: 'ลูกหนี้เกินกำหนด',
        format: 'money',
        tone: 'red',
        href: '#/billing',
      },
      {
        key: 'payables_due_7_days',
        label: 'เจ้าหนี้ครบกำหนด ≤ 7 วัน',
        format: 'money',
        tone: 'gold',
        href: '#/expenses',
      },
      { key: 'expenses', label: 'ค่าใช้จ่ายในช่วง', format: 'money', href: '#/expenses' },
      {
        key: 'previous_month_closed',
        label: 'ปิดเดือนก่อน',
        format: 'yesNo',
        href: '#/accounting/close',
      },
    ],
    charts: [
      {
        key: 'sales_by_month',
        title: 'ยอดขาย 6 เดือน (ก่อน VAT)',
        format: 'money',
        labelFor: shortMonthLabel,
      },
      {
        key: 'receivable_aging',
        title: 'อายุลูกหนี้',
        format: 'money',
        labelFor: fromMap(AGING_LABELS),
      },
      { key: 'expenses_by_category', title: 'ค่าใช้จ่ายตามหมวด', format: 'money' },
    ],
  },
  rd: {
    title: 'R&D',
    kpis: [
      {
        key: 'draft_boms',
        label: 'BOM ร่าง/รอใช้งาน',
        format: 'count',
        tone: 'gold',
        href: '#/settings/data/skus',
      },
      { key: 'active_boms', label: 'BOM ใช้งานอยู่', format: 'count' },
      {
        key: 'skus_without_bom',
        label: 'SKU ยังไม่มี BOM',
        format: 'count',
        tone: 'red',
        href: '#/settings/data/skus',
      },
      {
        key: 'usage_alerts',
        label: 'ใช้สารต่างจากสูตรเกินเกณฑ์',
        format: 'count',
        tone: 'red',
        href: '#/reports/usage',
      },
    ],
    charts: [
      {
        key: 'boms_by_status',
        title: 'BOM ตามสถานะ',
        format: 'count',
        labelFor: fromMap(BOM_LABELS),
      },
      {
        key: 'usage_variance_by_material',
        title: 'ใช้จริงต่างจากสูตรเฉลี่ย (%) ต่อสาร',
        format: 'signedPercent',
      },
    ],
  },
});

/** แท็บของผู้บริหาร (ภาพรวม + ทุกฝ่าย) · ผู้จัดการโรงงาน = เหมือนกันแต่ไม่มีการเงิน */
const ALL_TABS = [
  'overview',
  'planner',
  'purchasing',
  'warehouse',
  'qc',
  'production',
  'packing',
  'finance',
  'rd',
];

/**
 * Dashboard ที่ตำแหน่งนี้เห็น
 * ตัวอย่าง: 'executive' → ทุกแท็บ · 'factory_manager' → ทุกแท็บยกเว้นการเงิน · 'warehouse' → ['warehouse']
 *          'assistant' → [] (ไม่มี Dashboard ฝ่าย เห็นเฉพาะงานค้าง)
 */
export function dashboardsFor(positionCode) {
  switch (positionCode) {
    case POSITIONS.EXECUTIVE:
      return ALL_TABS;
    case POSITIONS.FACTORY_MANAGER:
      return ALL_TABS.filter((key) => key !== 'finance');
    case POSITIONS.PLANNER:
    case POSITIONS.PURCHASING:
    case POSITIONS.WAREHOUSE:
    case POSITIONS.QC:
    case POSITIONS.PRODUCTION:
    case POSITIONS.PACKING:
    case POSITIONS.FINANCE:
    case POSITIONS.RD:
      return [positionCode];
    case POSITIONS.CHIEF_ACCOUNTANT:
      return ['finance']; // หัวหน้าบัญชีใช้ Dashboard การเงินเดียวกับพนักงานบัญชี
    default:
      return [];
  }
}

/** ตำแหน่งที่ใช้โหลด "งานค้าง" ด้านล่างของแต่ละแท็บ · ตัวอย่าง: แท็บคลัง → งานของตำแหน่งคลัง */
export function taskPositionFor(department, viewerPosition) {
  // หัวหน้าบัญชีดูแท็บการเงิน → งานของหัวหน้าบัญชีเอง (มีการ์ดรออนุมัติจ่าย/ปิดเดือน)
  if (department === 'finance' && viewerPosition === POSITIONS.CHIEF_ACCOUNTANT)
    return viewerPosition;
  return department === 'overview' ? viewerPosition : department;
}
