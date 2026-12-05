/**
 * สถานะใบสั่งผลิต — ชื่อไทย สีป้าย ลำดับ และปุ่มเปลี่ยนสถานะ (Blueprint 4.2 + ยกเลิก DECISIONS 2569-11-24)
 * กติกาสำคัญ:
 *  - ลำดับที่เปลี่ยนได้ต้องตรงกับ allowed_next_production_statuses() ใน migration 202611241010
 *    (มีเทสต์ใน tests/unit/production-order-status.test.js)
 *  - ปุ่มแสดงตามสิทธิ์ แต่ฐานข้อมูลตรวจซ้ำเสมอผ่าน change_production_order_status()
 */
export const PRODUCTION_ORDER_STATUSES = Object.freeze({
  draft: { label: 'ร่าง', tone: 'purple' },
  waiting_materials: { label: 'รอสาร', tone: 'gold' },
  ready_to_produce: { label: 'พร้อมผลิต', tone: 'teal' },
  in_production: { label: 'กำลังผลิต', tone: 'neutral' },
  awaiting_packing: { label: 'รอแพ็ค', tone: 'gold' },
  packed: { label: 'แพ็คแล้ว/FG', tone: 'gold' },
  shipped_closed: { label: 'ส่งแล้ว/ปิดงาน', tone: 'teal' },
  cancelled: { label: 'ยกเลิก', tone: 'red' },
});

// แถบลำดับบนหน้าใบสั่งผลิต (ตาม mockup 02: รอสาร พร้อมผลิต กำลังผลิต รอแพ็ค ส่งแล้ว)
export const STATUS_STEPPER = [
  'draft',
  'waiting_materials',
  'ready_to_produce',
  'in_production',
  'awaiting_packing',
  'packed',
  'shipped_closed',
];

// ต้องตรงกับ migration
export const ALLOWED_NEXT_STATUSES = Object.freeze({
  draft: ['waiting_materials', 'ready_to_produce', 'cancelled'],
  waiting_materials: ['ready_to_produce', 'cancelled'],
  ready_to_produce: ['waiting_materials', 'in_production', 'cancelled'],
  in_production: ['awaiting_packing'],
  awaiting_packing: ['packed'],
  packed: ['shipped_closed'],
  shipped_closed: [],
  cancelled: [],
});

// ข้อความบนปุ่ม (ไปสถานะนี้)
const ACTION_LABELS = {
  waiting_materials: 'ตั้งเป็น "รอสาร"',
  ready_to_produce: 'พร้อมผลิต',
  in_production: 'เริ่มผลิต',
  awaiting_packing: 'ผลิตเสร็จ → รอแพ็ค',
  packed: 'แพ็คแล้ว → FG',
  shipped_closed: 'ส่งแล้ว/ปิดงาน',
  cancelled: 'ยกเลิกใบสั่งผลิต',
};

/**
 * ปุ่มเปลี่ยนสถานะที่ผู้ใช้กดได้
 * ตัวอย่าง: ร่าง + วางแผน → [รอสาร, พร้อมผลิต] (ยกเลิกไม่ได้) · ร่าง + ผู้จัดการ → [รอสาร, พร้อมผลิต, ยกเลิก]
 * @param {string} status
 * @param {{ canChangeStatus: boolean, canCancel: boolean }} permissions
 */
export function availableStatusActions(status, { canChangeStatus, canCancel }) {
  return (ALLOWED_NEXT_STATUSES[status] ?? [])
    .filter((nextStatus) => (nextStatus === 'cancelled' ? canCancel : canChangeStatus))
    .map((nextStatus) => ({
      status: nextStatus,
      label: ACTION_LABELS[nextStatus],
      isCancel: nextStatus === 'cancelled',
    }));
}

export function statusLabel(status) {
  return PRODUCTION_ORDER_STATUSES[status]?.label ?? status;
}

/**
 * ปุ่มหลัก (ปุ่มใหญ่ล่างจอ) = ก้าวไปข้างหน้าไกลสุดในลำดับ ไม่ใช่การถอย/ยกเลิก
 * ตัวอย่าง: ร่าง → "พร้อมผลิต" (รอสารเป็นปุ่มรอง) · พร้อมผลิต → "เริ่มผลิต" (ตาม mockup 02)
 */
export function primaryStatusAction(actions) {
  const forwardActions = actions.filter((action) => !action.isCancel);
  if (forwardActions.length === 0) return null;
  return forwardActions.reduce((best, action) =>
    STATUS_STEPPER.indexOf(action.status) > STATUS_STEPPER.indexOf(best.status) ? action : best
  );
}
