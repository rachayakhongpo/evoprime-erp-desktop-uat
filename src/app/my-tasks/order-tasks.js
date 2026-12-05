/**
 * งานของฉัน — กลุ่ม PO ลูกค้า / ใบสั่งผลิต / ตารางงาน (ตาม mockup 01)
 * ทำอะไร: ฟังก์ชันล้วน รับข้อมูลที่โหลดแล้ว → การ์ดงาน + ตัวเลขสรุป ตามตำแหน่ง
 *  - วางแผน/ผู้บริหาร: PO ลูกค้าใหม่ที่ยังไม่มีใบสั่งผลิตครบ ("แตะเพื่อสร้างใบสั่งผลิต") · ใบสั่งผลิตยังไม่ลงตาราง · คิวชนห้อง
 *  - ฝ่ายหน้างาน (ผลิต แพ็ค คลัง ผู้จัดการ): กิจกรรมของวันนี้ตามชนิดงานของฝ่าย
 *  - ตัวเลขสรุป: รอวางแผน (PO ที่ยังไม่มีใบสั่ง + ใบสั่งร่าง) · รอสาร · กำลังผลิต
 */
import { PLAN_ACTIVITY_TYPES } from '../../shared/constants/plan-activity-types.js';
import { POSITIONS } from '../../shared/constants/positions.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import {
  formatNumber,
  formatThaiShortDate,
  formatThaiTime,
} from '../../shared/utils/thai-format.js';

// ชนิดกิจกรรมที่แต่ละฝ่ายต้องเห็นในงานวันนี้
export const TODAY_ACTIVITY_TYPES_BY_POSITION = {
  [POSITIONS.PRODUCTION]: ['dispense_weigh', 'mixing', 'filling'],
  [POSITIONS.WAREHOUSE]: ['dispense_weigh'],
  [POSITIONS.PACKING]: ['packing', 'shipping'],
  [POSITIONS.ASSISTANT]: ['packing', 'shipping'],
  [POSITIONS.FACTORY_MANAGER]: ['dispense_weigh', 'mixing', 'filling', 'packing', 'shipping'],
};

/**
 * @param {string} positionCode
 * @param {{ openPoItems: object[], ordersWithoutPlan: object[], conflicts: object[], todayActivities: object[] }} data
 */
export function buildOrderTasks(positionCode, data) {
  const tasks = [];
  if (canWrite(positionCode, 'production_orders') && canWrite(positionCode, 'plan_activities')) {
    for (const item of data.openPoItems ?? []) {
      tasks.push({
        key: `po-item-${item.id}`,
        title: `PO ลูกค้าใหม่ — ${item.customerName}`,
        description: [
          item.skuName,
          `${formatNumber(item.remainingBaseUnits, 0)} หน่วยที่ยังไม่มีใบสั่งผลิต`,
          item.deliveryDate ? `กำหนดส่ง ${formatThaiShortDate(item.deliveryDate)}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
        chip: { text: 'รอวางแผน', tone: 'purple' },
        href: `#/production-orders/new/${item.id}`,
        actionText: 'แตะเพื่อสร้างใบสั่งผลิต →',
      });
    }
    for (const conflict of data.conflicts ?? []) {
      tasks.push({
        key: `conflict-${conflict.first_activity_id}-${conflict.second_activity_id}`,
        title: `คิวชน — ห้อง ${conflict.room_code}`,
        description: `${conflict.first_production_order_number} และ ${conflict.second_production_order_number} ${formatThaiShortDate(conflict.second_start)}`,
        chip: { text: 'คิวชน', tone: 'red' },
        href: `#/planning/activities/${conflict.second_activity_id}`,
        actionText: 'ย้ายการ์ด →',
      });
    }
    for (const order of data.ordersWithoutPlan ?? []) {
      tasks.push({
        key: `unplanned-${order.id}`,
        title: `${order.document_number} ${order.sku_name}`,
        description: `${order.planned_batch_count} Batch${order.due_date ? ` · กำหนด ${formatThaiShortDate(order.due_date)}` : ''} · ยังไม่ลงตารางงาน`,
        chip: { text: 'ยังไม่ลงแผน', tone: 'gold' },
        href: `#/planning/activities/new/${order.id}`,
        actionText: 'ลงวันผลิตในตารางงาน →',
      });
    }
  }

  const todayTypes = TODAY_ACTIVITY_TYPES_BY_POSITION[positionCode];
  if (todayTypes) {
    for (const activity of (data.todayActivities ?? []).filter((row) =>
      todayTypes.includes(row.activity_type)
    )) {
      tasks.push({
        key: `today-${activity.id}`,
        title: [
          PLAN_ACTIVITY_TYPES[activity.activity_type].label,
          activity.room_code ? `ห้อง ${activity.room_code}` : null,
          activity.sku_name,
        ]
          .filter(Boolean)
          .join(' · '),
        description: `${activity.production_order_number} · ${formatThaiTime(activity.planned_start)}-${formatThaiTime(activity.planned_end)}`,
        chip: { text: 'วันนี้', tone: 'teal' },
        href: `#/production-orders/${activity.production_order_id}`,
        actionText: 'เปิดใบสั่งผลิต →',
      });
    }
  }
  return tasks;
}

/** ตัวเลขสรุป 3 ช่องตาม mockup 01 */
export function buildOrderStats(orders, openPoItemCount) {
  const countOf = (status) => orders.filter((order) => order.status === status).length;
  return [
    {
      label: 'รอวางแผน',
      value: openPoItemCount + countOf('draft'),
      tone: 'purple',
      href: '#/production-orders',
    },
    {
      label: 'รอสาร',
      value: countOf('waiting_materials'),
      tone: 'gold',
      href: '#/production-orders',
    },
    {
      label: 'กำลังผลิต',
      value: countOf('in_production'),
      tone: 'teal',
      href: '#/production-orders',
    },
  ];
}

/**
 * รวมข้อมูลดิบ → รายการ PO ที่ยังต้องวางแผน และใบสั่งผลิตที่ยังไม่ลงแผน
 * ตัวอย่าง: รายการ PO สั่ง 45,000 มีใบสั่งแล้ว 27,000 → เหลือ 18,000 (ยังขึ้นการ์ด)
 */
export function prepareOrderTaskData({ progressRows, poItems, orders, plannedOrderIds }) {
  const itemById = Object.fromEntries(poItems.map((item) => [item.id, item]));
  const openPoItems = progressRows
    .filter(
      (row) =>
        row.remaining_base_units > 0 &&
        itemById[row.customer_po_item_id]?.customer_purchase_orders?.status === 'open'
    )
    .map((row) => {
      const item = itemById[row.customer_po_item_id];
      return {
        id: row.customer_po_item_id,
        customerName: item.customer_purchase_orders.customers?.name ?? '',
        skuName: item.skus?.name ?? '',
        remainingBaseUnits: row.remaining_base_units,
        deliveryDate:
          item.requested_delivery_date ?? item.customer_purchase_orders.requested_delivery_date,
      };
    });
  const planned = new Set(plannedOrderIds);
  const ordersWithoutPlan = orders.filter(
    (order) =>
      ['draft', 'waiting_materials', 'ready_to_produce'].includes(order.status) &&
      !planned.has(order.id)
  );
  return { openPoItems, ordersWithoutPlan };
}

// ชื่อฝ่ายบนป้าย "จากฝ่าย..." (mockup 01)
const REQUESTER_DEPARTMENT = {
  production: 'ฝ่ายผลิต',
  warehouse: 'ฝ่ายคลัง',
  purchasing: 'ฝ่ายจัดซื้อ',
};

/**
 * การ์ด "ขอเลื่อนผลิต" (mockup 01) สำหรับวางแผน/ผู้บริหาร — มีปุ่ม "เลื่อนทั้งชุด" (อนุมัติ) และ "ดูตารางงาน"
 * ตัวอย่าง: ผลิตขอเลื่อนผสม ห้อง L2 → "ขอเลื่อนผลิต — ห้อง L2" · ป้าย "จากฝ่ายผลิต"
 * @param {(request: object) => string} describe ข้อความคำขอ (ส่งเข้ามาเพื่อไม่ผูกกับไฟล์หน้าจอ)
 */
export function buildRescheduleTasks(positionCode, requests, describe) {
  if (!canWrite(positionCode, 'reschedule_decision')) return [];
  return requests
    .filter((request) => request.status === 'pending')
    .map((request) => ({
      key: `reschedule-${request.id}`,
      title: `ขอเลื่อนผลิต${request.room_code ? ` — ห้อง ${request.room_code}` : ` — ${request.production_order_number}`}`,
      description: describe(request),
      chip: {
        text: `จาก${REQUESTER_DEPARTMENT[request.requester_position_code] ?? 'ฝ่ายอื่น'}`,
        tone: 'teal',
      },
      actions: [
        { type: 'approve-reschedule', label: 'เลื่อนทั้งชุด', requestId: request.id },
        { type: 'link', label: 'ดูตารางงาน', href: '#/planning' },
      ],
    }));
}
