/**
 * งานของฉัน — กลุ่มจัดซื้อ (ตาม mockup 01/04)
 * ทำอะไร: ฟังก์ชันล้วน รับข้อมูลที่โหลดแล้ว → การ์ดงานตามตำแหน่ง
 *  - ผู้บริหาร: "PO รออนุมัติ — Supplier" แตะแล้วเข้าหน้าอนุมัติ (ใบที่ส่งก่อนขึ้นก่อน)
 *  - จัดซื้อ/ผู้บริหาร: PO ที่ถูกตีกลับ · ใบขอซื้อรอทำ PO · PO อนุมัติแล้วแต่ยังไม่นัดของเข้า
 *  - คลัง QC วางแผน จัดซื้อ ผู้จัดการ ผู้บริหาร: "ของเข้าวันนี้"
 * ตัวอย่าง: PO-2569-0001 รออนุมัติ 34,282.80 บาท → การ์ด "PO รออนุมัติ — บริษัท สารดี" · "PO-2569-0001 · 2 รายการ · 34,282.80 บาท"
 */
import { POSITIONS } from '../../shared/constants/positions.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import {
  formatMoney,
  formatThaiShortDate,
  formatThaiTime,
} from '../../shared/utils/thai-format.js';

export const ARRIVAL_WATCHER_POSITIONS = [
  POSITIONS.EXECUTIVE,
  POSITIONS.FACTORY_MANAGER,
  POSITIONS.PLANNER,
  POSITIONS.PURCHASING,
  POSITIONS.WAREHOUSE,
  POSITIONS.QC,
];

const describeOrder = (order) =>
  [
    order.document_number,
    `${order.item_count} รายการ`,
    order.total_amount === null || order.total_amount === undefined
      ? null
      : `${formatMoney(order.total_amount)} บาท`,
    order.required_by ? `ต้องการ ${formatThaiShortDate(order.required_by)}` : null,
  ]
    .filter(Boolean)
    .join(' · ');

/**
 * @param {string} positionCode
 * @param {{ orders: object[], openRequests: object[], scheduledArrivals: object[], todayKey: string }} data
 *   orders = v_purchase_orders ที่ยังไม่ปิด · scheduledArrivals = v_material_arrivals ที่ยังนัดอยู่
 */
export function buildPurchasingTasks(positionCode, data) {
  const tasks = [];
  const orders = data.orders ?? [];
  const arrivals = data.scheduledArrivals ?? [];
  if (canWrite(positionCode, 'purchase_order_approval')) {
    orders
      .filter((order) => order.status === 'pending_approval')
      .sort((first, second) =>
        String(first.submitted_at).localeCompare(String(second.submitted_at))
      )
      .forEach((order) =>
        tasks.push({
          key: `po-approve-${order.id}`,
          title: `PO รออนุมัติ — ${order.supplier_name ?? 'Supplier'}`,
          description: describeOrder(order),
          chip: { text: 'รออนุมัติ', tone: 'gold' },
          href: `#/purchasing/orders/${order.id}`,
          actionText: 'แตะเพื่ออนุมัติ →',
        })
      );
  }
  if (canWrite(positionCode, 'purchase_orders')) {
    orders
      .filter((order) => order.status === 'draft' && order.returned_reason)
      .forEach((order) =>
        tasks.push({
          key: `po-returned-${order.id}`,
          title: `PO ถูกตีกลับ — ${order.supplier_name ?? 'Supplier'}`,
          description: `${order.document_number} · ${order.returned_reason}`,
          chip: { text: 'ตีกลับ', tone: 'red' },
          href: `#/purchasing/orders/${order.id}`,
          actionText: 'แก้แล้วส่งใหม่ →',
        })
      );
    (data.openRequests ?? []).forEach((request) =>
      tasks.push({
        key: `pr-open-${request.id}`,
        title: `ใบขอซื้อรอทำ PO — ${request.document_number}`,
        description: [
          `${request.purchase_request_items?.length ?? 0} รายการ`,
          request.needed_by ? `ต้องการ ${formatThaiShortDate(request.needed_by)}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
        chip: { text: 'รอทำ PO', tone: 'gold' },
        href: `#/purchasing/requests/${request.id}`,
        actionText: 'ทำใบสั่งซื้อ →',
      })
    );
  }
  if (canWrite(positionCode, 'purchase_deliveries')) {
    const scheduledOrderIds = new Set(arrivals.map((arrival) => arrival.purchase_order_id));
    orders
      .filter((order) => order.status === 'approved' && !scheduledOrderIds.has(order.id))
      .forEach((order) =>
        tasks.push({
          key: `po-schedule-${order.id}`,
          title: `นัดของเข้า — ${order.supplier_name ?? 'Supplier'}`,
          description: describeOrder(order),
          chip: { text: 'อนุมัติแล้ว', tone: 'teal' },
          href: `#/purchasing/orders/${order.id}`,
          actionText: 'นัดวันของเข้า →',
        })
      );
  }
  if (ARRIVAL_WATCHER_POSITIONS.includes(positionCode)) {
    arrivals
      .filter((arrival) => arrival.expected_date === data.todayKey)
      .forEach((arrival) =>
        tasks.push({
          key: `arrival-${arrival.id}`,
          title: `ของเข้าวันนี้ — ${arrival.material_codes ?? ''}`,
          description: [
            arrival.purchase_order_number,
            arrival.supplier_name,
            arrival.expected_time ? `นัด ${formatThaiTime(arrival.expected_at)}` : 'ทั้งวัน',
            arrival.notes,
          ]
            .filter(Boolean)
            .join(' · '),
          chip: { text: 'ของเข้า', tone: 'teal' },
          // คลัง/ผู้จัดการ/ผู้บริหาร แตะแล้วไปหน้ารับของ (mockup 10) · ตำแหน่งอื่นดูใบสั่งซื้อ
          href: canWrite(positionCode, 'goods_receipts')
            ? `#/warehouse/receiving/${arrival.id}`
            : `#/purchasing/orders/${arrival.purchase_order_id}`,
          actionText: canWrite(positionCode, 'goods_receipts')
            ? 'แตะเพื่อรับของ →'
            : 'ดูใบสั่งซื้อ →',
        })
      );
  }
  return tasks;
}
