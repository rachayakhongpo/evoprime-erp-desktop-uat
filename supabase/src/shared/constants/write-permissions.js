/**
 * ใครเพิ่ม/แก้อะไรได้ — สำเนาฝั่งหน้าจอของ policy ในฐานข้อมูล
 * ทำอะไร: ใช้ตัดสินว่าจะ "แสดงปุ่มเพิ่ม/แก้/บันทึก" ไหม (ให้พนักงานไม่กดแล้วเจอ error)
 * กติกาสำคัญ:
 *  - ไม่ใช่ตัวป้องกันข้อมูล! ฐานข้อมูลตรวจซ้ำทุกครั้งด้วย RLS (ถึงแก้ไฟล์นี้ก็เขียนไม่ได้)
 *  - ต้องตรงกับ migration: 202611110930 (ข้อมูลหลัก/BOM), 202611110900 (profiles), 202611241000-1030 (ชุด 2),
 *    202611271000-1010 (ชุด 3), 202611281000-1010 (ชุด 4), 202611291000-1020 (ชุด 5), 202611301000-1020 (ชุด 6), 202612011000-1010 (ชุด 7), 202612021000 (ชุด 8)
 */
import { POSITIONS } from './positions.js';

const {
  EXECUTIVE,
  SALES,
  FACTORY_MANAGER,
  PLANNER,
  PURCHASING,
  WAREHOUSE,
  QC,
  RD,
  PRODUCTION,
  PACKING,
  FINANCE,
  CHIEF_ACCOUNTANT,
} = POSITIONS;

export const WRITE_PERMISSIONS = Object.freeze({
  profiles: [EXECUTIVE],
  material_categories: [EXECUTIVE],
  materials: [EXECUTIVE, RD, PURCHASING],
  material_secrets: [EXECUTIVE, RD, PURCHASING],
  material_groups: [EXECUTIVE, RD, PURCHASING],
  material_prices: [EXECUTIVE, PURCHASING],
  suppliers: [EXECUTIVE, PURCHASING, FINANCE, CHIEF_ACCOUNTANT],
  material_suppliers: [EXECUTIVE, PURCHASING],
  customers: [EXECUTIVE, SALES, PLANNER, FINANCE, CHIEF_ACCOUNTANT],
  customer_finance_terms: [EXECUTIVE],
  skus: [EXECUTIVE, SALES, PLANNER],
  sku_packaging_levels: [EXECUTIVE, SALES, PLANNER],
  sku_prices: [EXECUTIVE],
  // ชุด 24: ใบเสนอราคา (ราคาขาย) — อนุมัติราคาต่ำกว่าราคาตกลง = ผู้บริหาร
  // ชุด 25: วางแผนทำ/แก้ "ร่าง" ได้ · ส่งลูกค้า/ลูกค้ายืนยัน/ยกเลิก = ผู้บริหาร/การเงินเท่านั้น
  // ชุด 27: ทำ/ส่งใบเสนอราคา = หัวหน้าบัญชี/ผู้บริหาร · พนักงานบัญชีเปิดดูได้อย่างเดียว
  //   ตัวอย่าง: พนักงานบัญชีเปิด QT-2026-0005 ดูราคาได้ แต่ไม่มีปุ่ม แก้/ส่ง/ยืนยัน/ยกเลิก/คัดลอก
  quotations_view: [EXECUTIVE, SALES, FINANCE, CHIEF_ACCOUNTANT, PLANNER],
  quotations: [EXECUTIVE, SALES, CHIEF_ACCOUNTANT, PLANNER],
  quotations_manage: [EXECUTIVE, SALES, CHIEF_ACCOUNTANT],
  // ชุด 25: R&D พัฒนาสูตร — ความลับสูงสุด (ฐานข้อมูลบังคับ)
  rd_projects: [EXECUTIVE, RD],
  production_rooms: [EXECUTIVE, FACTORY_MANAGER, PLANNER],
  storage_locations: [EXECUTIVE, FACTORY_MANAGER, WAREHOUSE],
  boms: [EXECUTIVE, RD],
  bom_items: [EXECUTIVE, RD],
  bom_item_formula_percentages: [EXECUTIVE, RD],
  customer_purchase_orders: [EXECUTIVE, PLANNER],
  customer_po_items: [EXECUTIVE, PLANNER],
  production_orders: [EXECUTIVE, FACTORY_MANAGER, PLANNER],
  production_order_status: [EXECUTIVE, FACTORY_MANAGER, PLANNER],
  production_order_cancel: [EXECUTIVE, FACTORY_MANAGER],
  plan_activities: [EXECUTIVE, PLANNER],
  material_reservations: [EXECUTIVE, PLANNER],
  // ชุด 3: คำขอเลื่อนแผน — ขอ: คลัง จัดซื้อ ผลิต · ตัดสิน: ผู้บริหาร วางแผน (decide_reschedule_request)
  plan_reschedule_requests: [WAREHOUSE, PURCHASING, PRODUCTION],
  reschedule_decision: [EXECUTIVE, PLANNER],
  // หน้าแก้สูตร (save_bom_formula) — ผู้บริหาร R&D
  bom_formula: [EXECUTIVE, RD],
  // ชุด 4 จัดซื้อ (เขียนผ่านฟังก์ชันที่ตรวจตำแหน่งในตัว — migration 202611281000-1010)
  purchase_requests: [EXECUTIVE, PURCHASING, PLANNER],
  purchase_orders: [EXECUTIVE, PURCHASING],
  purchase_order_approval: [EXECUTIVE],
  purchase_deliveries: [EXECUTIVE, PURCHASING],
  // ชุด 5 คลัง/QC (ฟังก์ชันตรวจตำแหน่งในตัว — migration 202611291000-1020)
  goods_receipts: [EXECUTIVE, FACTORY_MANAGER, WAREHOUSE],
  qc_inspections: [EXECUTIVE, QC],
  qc_form_templates: [EXECUTIVE, QC],
  supplier_returns: [EXECUTIVE, PURCHASING, WAREHOUSE],
  stock_operations: [EXECUTIVE, FACTORY_MANAGER, WAREHOUSE],
  // ย้าย WIP → WIP / ทิ้งเป็นของเสีย / อนุมัติปรับยอดเกินเกณฑ์ (Blueprint 3, 4.7)
  stock_manager_actions: [EXECUTIVE, FACTORY_MANAGER],
  fg_manual: [EXECUTIVE, FACTORY_MANAGER, WAREHOUSE],
  inventory_settings: [EXECUTIVE],
  // ชุด 6: รับเข้าไม่มี PO (อนุมัติ = stock_manager_actions) · ใบเบิก · ขอส่งออก FG (= fg_manual, อนุมัติ = stock_manager_actions)
  non_po_receipts: [EXECUTIVE, FACTORY_MANAGER, WAREHOUSE],
  requisitions_create: [EXECUTIVE, FACTORY_MANAGER, PLANNER],
  requisitions_supplementary: [EXECUTIVE, FACTORY_MANAGER, PLANNER, PRODUCTION],
  requisitions_issue: [EXECUTIVE, FACTORY_MANAGER, WAREHOUSE],
  requisitions_receive: [EXECUTIVE, FACTORY_MANAGER, PRODUCTION],
  // ชุด 8 ผลิต 3 ขั้น (QC ระหว่างผลิต = qc_inspections · เปิดทำใหม่/ปิดเรื่องปัญหา = stock_manager_actions)
  production_batches_create: [EXECUTIVE, FACTORY_MANAGER, PLANNER, PRODUCTION],
  production_steps: [EXECUTIVE, FACTORY_MANAGER, PRODUCTION],
  production_tasting: [EXECUTIVE, FACTORY_MANAGER, PRODUCTION, QC, RD],
  production_issues_report: [EXECUTIVE, FACTORY_MANAGER, PRODUCTION, QC, PLANNER, WAREHOUSE],
  // ชุด 10 ปิด Batch (รับทราบรายงาน / ปิดการผลิตทั้งที่ WIP ค้าง = stock_manager_actions)
  production_close: [EXECUTIVE, FACTORY_MANAGER, PRODUCTION],
  // ชุด 11 แพ็ค/ส่ง/การเงิน (อนุมัติปล่อยใบส่งของ = stock_manager_actions)
  packing: [EXECUTIVE, FACTORY_MANAGER, PACKING],
  delivery_notes: [EXECUTIVE, FACTORY_MANAGER, PACKING, WAREHOUSE, PLANNER],
  delivery_transport: [EXECUTIVE, FACTORY_MANAGER, PACKING, WAREHOUSE],
  billing: [EXECUTIVE, FINANCE, CHIEF_ACCOUNTANT],
  company_profile: [EXECUTIVE],
  // ชุด 12 ตัดสต็อค BOM+FIFO (เมนูแยก · อนุมัติ = stock_manager_actions)
  // ชุด 13 บัญชีโรงงาน: ส่งออก FlowAccount · หมวดค่าใช้จ่าย
  accounting_export: [EXECUTIVE, FINANCE, CHIEF_ACCOUNTANT],
  // ชุด 14 ค่าใช้จ่าย/เจ้าหนี้: บันทึก (จ่าย/ส่งออก = billing · อนุมัติเกินวงเงิน = stock_manager_actions)
  expenses_record: [EXECUTIVE, FINANCE, CHIEF_ACCOUNTANT, FACTORY_MANAGER],
  // ชุด 16 LINE แจ้งเตือน: กลุ่ม (Group ID) · เหตุการณ์ → กลุ่ม — ผู้บริหารเท่านั้น
  line_groups: [EXECUTIVE],
  // ชุด 17: ผู้จัดการโรงงานดูประวัติ LINE ได้ (อ่านอย่างเดียว)
  line_history: [EXECUTIVE, FACTORY_MANAGER],
  // ชุด 18: หน้ารายงาน (ข้อมูลตามสิทธิ์ของแต่ละคน · แพ็ค/ผู้ช่วย/การเงิน ใช้หน้าของตัวเอง)
  reports_view: [EXECUTIVE, FACTORY_MANAGER, PLANNER, PURCHASING, WAREHOUSE, QC, PRODUCTION, RD],
  notification_rule_groups: [EXECUTIVE],
  // ชุด 27 บัญชี 3 ระดับ: พนักงานบัญชี = บันทึก/ออกเอกสาร/ส่งออก · หัวหน้าบัญชี = อนุมัติจ่ายในวงเงิน ปิดเดือน ตั้งค่าบัญชี
  //   (อนุมัติจ่ายเกินวงเงิน = ผู้บริหารเท่านั้น → ดู canApprovePayment ใน expense-helpers.js)
  payment_approval: [EXECUTIVE, CHIEF_ACCOUNTANT],
  month_close: [EXECUTIVE, CHIEF_ACCOUNTANT],
  accounting_settings: [EXECUTIVE, CHIEF_ACCOUNTANT],
  stock_deductions_request: [EXECUTIVE, FACTORY_MANAGER, RD, PLANNER, PRODUCTION, WAREHOUSE],
});

/** ตัวอย่าง: canWrite('planner', 'customers') → true · canWrite('production', 'customers') → false */
export function canWrite(positionCode, resource) {
  const allowed = WRITE_PERMISSIONS[resource];
  if (!allowed) throw new Error(`ไม่รู้จักข้อมูล "${resource}" ใน WRITE_PERMISSIONS`);
  return positionCode === POSITIONS.DEVELOPER || allowed.includes(positionCode);
}
