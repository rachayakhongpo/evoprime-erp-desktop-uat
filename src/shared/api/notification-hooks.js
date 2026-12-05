/**
 * แจ้งเตือน LINE (เฟส 4 — ส่งจริง)
 * ทำอะไร: หน้าจอเรียก notifyEvent(...) ตรงจุดที่ Blueprint บอกว่าต้องแจ้ง
 *   → enqueue_notification() เพิ่มแถวในตาราง notifications (ฐานข้อมูลปิดชื่อสารจริง · กันส่งซ้ำ)
 *   → เรียก Edge Function line-notify ส่งเข้ากลุ่มตาม "ตั้งค่า → การแจ้งเตือน" (เหตุการณ์ → กลุ่ม เปิด/ปิดได้)
 * กติกาสำคัญ:
 *  - ห้ามทำให้งานหลักล้มเพราะแจ้งเตือนล้ม (จับ error เงียบ ๆ · ส่งไม่สำเร็จขึ้นการ์ดผู้บริหาร)
 *  - ข้อความสั้น มีเลขเอกสาร + ลิงก์ในระบบ · ห้ามใส่ชื่อสารจริง ราคา ต้นทุน (Blueprint 11.2)
 *  - Channel access token อยู่ใน Supabase secrets ของ Edge Function เท่านั้น ไม่อยู่ในหน้าเว็บ
 *  - รายการนี้ต้องตรงกับแถวเริ่มต้นใน migration ชุด 16 (tests/unit/line-notify.test.js ตรวจ)
 */

// กลุ่ม LINE 5 กลุ่ม (Blueprint 5) — Group ID กรอก/เลือกที่ ตั้งค่า → การแจ้งเตือน
export const NOTIFICATION_GROUPS = Object.freeze([
  { code: 'executive', name: 'ERP-ผู้บริหาร' },
  { code: 'planning_purchasing', name: 'ERP-วางแผน-จัดซื้อ' },
  { code: 'warehouse_qc', name: 'ERP-คลัง-QC' },
  { code: 'production_packing', name: 'ERP-ผลิต-แพ็ค' },
  { code: 'shipping', name: 'ERP-จัดส่ง' },
]);

/**
 * เหตุการณ์ → กลุ่มเริ่มต้น (ผู้บริหารแก้ได้)
 * kind: instant = ส่งทันทีเมื่อเกิด · daily = อยู่ในสรุปรายวัน 08:00 เท่านั้น · system = สวิตช์ของระบบ
 */
export const NOTIFICATION_EVENTS = Object.freeze({
  customer_po_created: {
    description: 'PO ลูกค้าใหม่',
    groups: ['planning_purchasing', 'executive'],
  },
  production_order_created: { description: 'สร้างใบสั่งผลิต', groups: ['planning_purchasing'] },
  production_order_status_changed: {
    description: 'ใบสั่งผลิตเปลี่ยนสถานะ',
    groups: ['planning_purchasing', 'production_packing'],
  },
  production_order_cancelled: {
    description: 'ยกเลิกใบสั่งผลิต',
    groups: ['executive', 'planning_purchasing'],
  },
  purchase_order_pending_approval: { description: 'PO ซื้อรออนุมัติ', groups: ['executive'] },
  purchase_order_approved: { description: 'PO ซื้ออนุมัติแล้ว', groups: ['planning_purchasing'] },
  purchase_order_returned: { description: 'PO ซื้อถูกตีกลับ', groups: ['planning_purchasing'] },
  delivery_today: { description: 'ของเข้าวันนี้', groups: ['warehouse_qc', 'planning_purchasing'] },
  goods_received_awaiting_qc: { description: 'ของเข้ารับแล้ว รอ QC', groups: ['warehouse_qc'] },
  // Blueprint 3: QC ไม่ผ่าน แจ้งผู้จัดการ จัดซื้อ วางแผน
  qc_failed: {
    description: 'QC ไม่ผ่าน → กักกัน',
    groups: ['warehouse_qc', 'planning_purchasing', 'executive'],
  },
  stock_below_reorder: { description: 'สารต่ำกว่าจุดสั่ง', groups: ['planning_purchasing'] },
  stock_adjustment_pending: {
    description: 'ขอปรับยอดสต็อก รออนุมัติ',
    groups: ['warehouse_qc', 'executive'],
  },
  requisition_created: { description: 'ใบเบิกใหม่รอจ่าย', groups: ['warehouse_qc'] },
  requisition_delivered: {
    description: 'ส่งมอบของตามใบเบิกแล้ว รอผลิตรับ',
    groups: ['production_packing'],
  },
  non_po_receipt_pending: {
    description: 'รับเข้าไม่มี PO รออนุมัติ',
    groups: ['executive', 'warehouse_qc'],
  },
  fg_dispatch_pending: { description: 'ขอส่งออก FG รออนุมัติ', groups: ['executive'] },
  batch_step_started: {
    description: 'Batch เริ่มขั้น (ชั่ง/ผสม/บรรจุ)',
    groups: ['production_packing'],
  },
  batch_step_finished: {
    description: 'Batch เสร็จขั้น รอ QC',
    groups: ['production_packing', 'warehouse_qc'],
  },
  production_qc_failed: {
    description: 'QC ระหว่างผลิตไม่ผ่าน — หยุดงาน',
    groups: ['production_packing', 'executive'],
  },
  production_issue_reported: {
    description: 'รายงานปัญหาระหว่างผลิต',
    groups: ['production_packing', 'executive'],
  },
  batch_closed: {
    description: 'ปิด Batch แล้ว (Yield %)',
    groups: ['production_packing', 'executive'],
  },
  batch_yield_low: {
    description: 'Yield ต่ำกว่าเกณฑ์',
    groups: ['production_packing', 'executive'],
  },
  production_order_completed: {
    description: 'ใบสั่งผลิตผลิตครบ → รอแพ็ค',
    groups: ['production_packing', 'planning_purchasing', 'executive'],
  },
  fg_lot_ready: {
    description: 'Lot FG ผ่าน QC พร้อมส่ง',
    groups: ['production_packing', 'planning_purchasing', 'shipping'],
  },
  delivery_pending_release: {
    description: 'ใบส่งของรออนุมัติปล่อย',
    groups: ['executive', 'shipping'],
  },
  delivery_released: {
    description: 'ใบส่งของอนุมัติปล่อยแล้ว → ออกรถได้',
    groups: ['shipping', 'production_packing'],
  },
  delivery_delivered: { description: 'ส่งของถึงลูกค้าแล้ว', groups: ['shipping', 'executive'] },
  expense_pending_approval: {
    description: 'ค่าใช้จ่ายเกินวงเงิน รออนุมัติ',
    groups: ['executive'],
  },
  accounting_month_ready: {
    description: 'ไฟล์ FlowAccount ของเดือนพร้อมแล้ว',
    groups: ['executive'],
  },
  plan_published: {
    description: 'เผยแพร่แผนผลิต',
    groups: ['production_packing', 'warehouse_qc', 'planning_purchasing'],
  },
  // ---- อยู่ในสรุปรายวัน 08:00 เท่านั้น (ไม่ส่งทันที) ----
  payment_due_soon: {
    description: 'ใบวางบิลครบกำหนดชำระใน 3 วัน',
    groups: ['executive'],
    kind: 'daily',
  },
  payment_overdue: { description: 'ใบวางบิลเกินกำหนดชำระ', groups: ['executive'], kind: 'daily' },
  payable_due: {
    description: 'เจ้าหนี้ครบกำหนดจ่ายใน 7 วัน / เกินกำหนด',
    groups: ['executive'],
    kind: 'daily',
  },
  accounting_month_reminder: {
    description: 'ปิดเดือนบัญชีและเตรียมไฟล์ FlowAccount',
    groups: ['executive'],
    kind: 'daily',
  },
  // ---- สวิตช์ของระบบ ----
  daily_summary: {
    description: 'สรุปงานค้างรายวัน 08:00 (ส่งแต่ละกลุ่มตามเหตุการณ์ที่ผูกไว้)',
    groups: [],
    kind: 'system',
  },
});

let notificationDataService = null;

/** เรียกครั้งเดียวตอนเริ่มแอป (main.js) — ให้ notifyEvent ใช้ dataService ของคนที่ login อยู่ */
export function configureNotifications(dataService) {
  notificationDataService = dataService;
}

/**
 * @param {string} eventType คีย์ใน NOTIFICATION_EVENTS
 * @param {{ documentNumber?: string, link?: string, message?: string }} payload ทุกข้อความต้องมีเลขเอกสาร+ลิงก์ (Blueprint 5)
 * @returns {Promise<{ queued: boolean }>}
 */
export async function notifyEvent(eventType, payload = {}) {
  try {
    if (!NOTIFICATION_EVENTS[eventType])
      throw new Error(`ไม่รู้จักเหตุการณ์แจ้งเตือน ${eventType}`);
    if (!notificationDataService) return { queued: false };
    const result = await notificationDataService.rpc('enqueue_notification', {
      event_type: eventType,
      document_number: payload.documentNumber ?? null,
      link: payload.link ?? null,
      message: payload.message ?? null,
    });
    if (!result.ok) {
      console.warn('[แจ้งเตือน LINE] บันทึกไม่สำเร็จ', eventType, result.errorMessage);
      return { queued: false };
    }
    // ส่งเบื้องหลัง ไม่รอ — ส่งไม่สำเร็จ งานรอบถัดไป (ทุก 15 นาที) ลองใหม่ให้
    if (result.data)
      notificationDataService
        .invokeFunction('line-notify', { action: 'dispatch' })
        .catch((error) => console.warn('[แจ้งเตือน LINE] เรียกส่งไม่สำเร็จ', error));
    return { queued: Boolean(result.data) };
  } catch (error) {
    console.error(error);
    return { queued: false };
  }
}
