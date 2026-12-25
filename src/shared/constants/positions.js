/**
 * ตำแหน่งงาน (Blueprint หัวข้อ 3)
 * กติกาสำคัญ: code ต้องตรงกับตาราง positions ในฐานข้อมูล (migration 202611110001) ทุกตัว
 */
export const POSITIONS = Object.freeze({
  EXECUTIVE: 'executive',
  SALES: 'sales',
  FACTORY_MANAGER: 'factory_manager',
  PLANNER: 'planner',
  PURCHASING: 'purchasing',
  WAREHOUSE: 'warehouse',
  QC: 'qc',
  PRODUCTION: 'production',
  PACKING: 'packing',
  ASSISTANT: 'assistant',
  RD: 'rd',
  FINANCE: 'finance',
  // ชุด 27: บัญชี 3 ระดับ — finance = พนักงานบัญชี (code เดิม) · chief_accountant = หัวหน้าบัญชี · ผู้บริหาร
  CHIEF_ACCOUNTANT: 'chief_accountant',
  // ชุด 28: ผู้พัฒนาระบบ — บัญชีผู้ดูแลระบบ
  DEVELOPER: 'developer',
  CUSTOMER_SERVICE: 'customer_service',
  TECHNICIAN: 'technician',
  DRIVER: 'driver',
  GRAPHIC_DESIGN: 'graphic_design',
});

export const POSITION_NAMES_TH = Object.freeze({
  [POSITIONS.EXECUTIVE]: 'ผู้บริหาร',
  [POSITIONS.SALES]: 'ฝ่ายขาย',
  [POSITIONS.FACTORY_MANAGER]: 'ผู้จัดการโรงงาน',
  [POSITIONS.PLANNER]: 'วางแผนผลิต',
  [POSITIONS.PURCHASING]: 'จัดซื้อ',
  [POSITIONS.WAREHOUSE]: 'คลังสินค้า',
  [POSITIONS.QC]: 'QC',
  [POSITIONS.PRODUCTION]: 'ผลิต',
  [POSITIONS.PACKING]: 'แพ็ค',
  [POSITIONS.ASSISTANT]: 'ผู้ช่วยทั่วไป',
  [POSITIONS.RD]: 'R&D',
  [POSITIONS.FINANCE]: 'พนักงานบัญชี',
  [POSITIONS.CHIEF_ACCOUNTANT]: 'หัวหน้าบัญชี',
  [POSITIONS.DEVELOPER]: 'ผู้พัฒนาระบบ',
  [POSITIONS.CUSTOMER_SERVICE]: 'บริการลูกค้า',
  [POSITIONS.TECHNICIAN]: 'ช่าง',
  [POSITIONS.DRIVER]: 'พนักงานขับรถ',
  [POSITIONS.GRAPHIC_DESIGN]: 'กราฟิค',
});
