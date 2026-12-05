/**
 * งานของฉัน — กลุ่มคลัง/QC (เฟส 2 ชุด A)
 * ทำอะไร: ฟังก์ชันล้วน รับข้อมูลที่โหลดแล้ว → การ์ดงานตามตำแหน่ง
 *  - QC/ผู้บริหาร: "รอตรวจ QC — 3 Lot" → หน้าคิว QC
 *  - ผู้จัดการ/ผู้บริหาร: "ขอปรับยอดรออนุมัติ" ต่อคำขอ (ไม่แสดงคำขอของตัวเอง)
 *  - จัดซื้อ/คลัง/ผู้บริหาร: "QC ไม่ผ่าน — ส่งคืน Supplier" ต่อ Lot ที่ค้างกักกัน
 *  - จัดซื้อ/คลัง/ผู้จัดการ/ผู้บริหาร: "ต่ำกว่าจุดสั่ง N สาร"
 *  - คลัง/ผู้จัดการ/ผู้บริหาร: "สรุป FG วันนี้" ต่อ SKU: ยกมา · +เข้า · −ออก · คงเหลือ (ลัง + ซอง)
 *  ชุด 6: คลัง "รอจ่ายของ N ใบ" · ผลิต "ของมาถึงแล้ว รอรับ" · ผู้จัดการ/ผู้บริหาร "รับของไม่ตรง" "รับเข้าไม่มี PO รออนุมัติ"
 *         "ขอส่งออก FG รออนุมัติ" (ไม่แสดงคำขอของตัวเอง)
 */
import { POSITIONS } from '../../shared/constants/positions.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import {
  FG_DISPATCH_REASONS,
  formatFgQuantity,
  quantityText,
} from '../../modules/warehouse/inventory-helpers.js';
import { NON_PO_REASONS } from '../../modules/warehouse/requisition-helpers.js';

export const REORDER_WATCHER_POSITIONS = [
  POSITIONS.EXECUTIVE,
  POSITIONS.FACTORY_MANAGER,
  POSITIONS.PURCHASING,
  POSITIONS.WAREHOUSE,
];
export const FG_SUMMARY_POSITIONS = [
  POSITIONS.EXECUTIVE,
  POSITIONS.FACTORY_MANAGER,
  POSITIONS.WAREHOUSE,
];

const summarize = (items, limit = 3) =>
  items.length > limit
    ? `${items.slice(0, limit).join(', ')} และอีก ${items.length - limit}`
    : items.join(', ');

/**
 * @param {string} positionCode
 * @param {{ userId?: string, qcQueue?: object[], pendingAdjustments?: object[], rejectedLots?: object[],
 *           belowReorder?: object[], fgSummary?: object[], levelsBySku?: Record<string, object[]> }} data
 */
export function buildInventoryTasks(positionCode, data) {
  const tasks = [...buildRequisitionTasks(positionCode, data)];
  const qcQueue = data.qcQueue ?? [];
  if (canWrite(positionCode, 'qc_inspections') && qcQueue.length) {
    const fgCount = qcQueue.filter((lot) => lot.lot_kind === 'fg').length;
    tasks.push({
      key: 'qc-queue',
      title: `รอตรวจ QC — ${qcQueue.length} Lot`,
      description: [
        summarize(qcQueue.map((lot) => lot.lot_number)),
        fgCount ? `FG ${fgCount} Lot` : null,
      ]
        .filter(Boolean)
        .join(' · '),
      chip: { text: 'รอตรวจ', tone: 'gold' },
      href: '#/qc',
      actionText: 'แตะเพื่อตรวจ →',
    });
  }
  if (canWrite(positionCode, 'stock_manager_actions')) {
    for (const adjustment of (data.pendingAdjustments ?? []).filter(
      (row) => row.created_by !== data.userId
    )) {
      const sign = adjustment.difference_quantity > 0 ? '+' : '-';
      tasks.push({
        key: `adjustment-${adjustment.id}`,
        title: `ขอปรับยอดรออนุมัติ — ${adjustment.lot_number}`,
        description: `ระบบ ${formatNumber(adjustment.system_quantity, 4)} นับ ${formatNumber(adjustment.counted_quantity, 4)} ${adjustment.stock_unit ?? ''} (${sign}${formatNumber(adjustment.difference_percent)}%) · โดย ${adjustment.requested_by_name ?? '-'}`,
        chip: { text: 'รออนุมัติ', tone: 'gold' },
        href: `#/stock/adjustments/${adjustment.id}`,
        actionText: 'แตะเพื่ออนุมัติ →',
      });
    }
  }
  if (canWrite(positionCode, 'supplier_returns')) {
    for (const lot of data.rejectedLots ?? []) {
      tasks.push({
        key: `rejected-${lot.lot_id}`,
        title: `QC ไม่ผ่าน — ${lot.lot_number}`,
        description: [
          quantityText(lot.quantity, lot.stock_unit),
          lot.supplier_name,
          'ค้างกักกัน รอส่งคืน Supplier',
        ]
          .filter(Boolean)
          .join(' · '),
        chip: { text: 'ไม่ผ่าน', tone: 'red' },
        href: `#/stock/lots/${lot.lot_id}`,
        actionText: 'บันทึกส่งคืน →',
      });
    }
  }
  const belowReorder = data.belowReorder ?? [];
  if (REORDER_WATCHER_POSITIONS.includes(positionCode) && belowReorder.length) {
    tasks.push({
      key: 'below-reorder',
      title: `ต่ำกว่าจุดสั่ง — ${belowReorder.length} สาร`,
      description: summarize(
        belowReorder.map(
          (material) =>
            `${material.material_code} เหลือ ${quantityText(material.available_quantity, material.stock_unit)}`
        )
      ),
      chip: { text: 'ต่ำกว่าจุดสั่ง', tone: 'red' },
      href: '#/stock',
      actionText: 'ดูสต็อก →',
    });
  }
  const fgSummary = data.fgSummary ?? [];
  if (FG_SUMMARY_POSITIONS.includes(positionCode) && fgSummary.length) {
    tasks.push({
      key: 'fg-summary',
      title: 'สรุป FG วันนี้',
      descriptionLines: fgSummary.map((row) => {
        const levels = data.levelsBySku?.[row.sku_id];
        return `${row.sku_code} · ยกมา ${formatFgQuantity(levels, row.opening_quantity)} · เข้า +${formatFgQuantity(levels, row.in_today)} · ออก −${formatFgQuantity(levels, row.out_today)} · คงเหลือ ${formatFgQuantity(levels, row.current_quantity)}`;
      }),
      chip: { text: 'คลัง FG', tone: 'gold' },
      href: '#/stock/fg',
      actionText: 'ดูแท็บ FG →',
    });
  }
  return tasks;
}

/**
 * การ์ดชุด 6 (ใบเบิก · รับเข้าไม่มี PO · ขอส่งออก FG)
 * ตัวอย่าง: คลัง มีใบเบิกรอจ่าย 2 ใบ → "รอจ่ายของ 2 ใบ" · ผลิต มี RQ-2026-0004 ส่งมอบแล้ว → "ของมาถึงแล้ว รอรับ — RQ-2026-0004"
 */
export function buildRequisitionTasks(positionCode, data) {
  const tasks = [];
  const requisitions = data.requisitions ?? [];
  const waiting = requisitions.filter((row) =>
    ['requested', 'partially_delivered'].includes(row.status)
  );
  if (canWrite(positionCode, 'requisitions_issue') && waiting.length) {
    tasks.push({
      key: 'requisitions-waiting',
      title: `รอจ่ายของ ${waiting.length} ใบ`,
      description: summarize(
        waiting.map(
          (row) =>
            `${row.document_number} (${row.production_order_number})${row.status === 'partially_delivered' ? ' ค้างจ่าย' : ''}`
        )
      ),
      chip: { text: 'ใบเบิก', tone: 'gold' },
      href: '#/requisitions',
      actionText: 'แตะเพื่อจ่ายของ →',
    });
  }
  if (canWrite(positionCode, 'requisitions_receive')) {
    // รอบที่ส่งมอบแล้วรอรับ (ส่งมอบบางส่วนก็รับรอบนั้นได้เลย)
    for (const row of requisitions.filter(
      (item) =>
        item.pending_receipt_round_count > 0 ||
        (item.pending_receipt_round_count === undefined && item.status === 'delivered')
    )) {
      tasks.push({
        key: `requisition-receive-${row.id}`,
        title: `ของมาถึงแล้ว รอรับ — ${row.document_number}`,
        description: [row.production_order_number, row.sku_name, row.wip_location_code]
          .filter(Boolean)
          .join(' · '),
        chip: { text: 'รอรับ', tone: 'purple' },
        href: `#/requisitions/${row.id}`,
        actionText: 'แตะเพื่อรับของ →',
      });
    }
  }
  if (canWrite(positionCode, 'stock_manager_actions')) {
    for (const row of requisitions.filter((item) => item.status === 'disputed')) {
      tasks.push({
        key: `requisition-dispute-${row.id}`,
        title: `รับของไม่ตรง — ${row.document_number}`,
        description: [row.production_order_number, row.receipt_note].filter(Boolean).join(' · '),
        chip: { text: 'ตรวจสอบ', tone: 'red' },
        href: `#/requisitions/${row.id}`,
        actionText: 'ตรวจสอบแล้วปิดเรื่อง →',
      });
    }
    for (const row of (data.nonPoPending ?? []).filter((item) => item.created_by !== data.userId)) {
      tasks.push({
        key: `non-po-${row.id}`,
        title: `รับเข้าไม่มี PO รออนุมัติ — ${row.document_number}`,
        description: [
          NON_PO_REASONS.find((reason) => reason.value === row.reason_code)?.label,
          `${row.line_count} รายการ`,
          `โดย ${row.requested_by_name ?? '-'}`,
        ].join(' · '),
        chip: { text: 'รออนุมัติ', tone: 'gold' },
        href: `#/warehouse/non-po/${row.id}`,
        actionText: 'แตะเพื่ออนุมัติ →',
      });
    }
    for (const row of (data.fgDispatchPending ?? []).filter(
      (item) => item.created_by !== data.userId
    )) {
      tasks.push({
        key: `fg-dispatch-${row.id}`,
        title: `ขอส่งออก FG รออนุมัติ — ${row.lot_number}`,
        description: [
          row.sku_code,
          FG_DISPATCH_REASONS.find((reason) => reason.value === row.reason)?.label,
          formatFgQuantity(data.levelsBySku?.[row.sku_id], row.base_quantity),
          `โดย ${row.requested_by_name ?? '-'}`,
        ].join(' · '),
        chip: { text: 'รออนุมัติ', tone: 'gold' },
        href: `#/stock/fg-dispatches/${row.id}`,
        actionText: 'แตะเพื่ออนุมัติ →',
      });
    }
  }
  return tasks;
}

/**
 * การ์ดชุด 8 (ผลิต 3 ขั้น)
 *  - ฝ่ายผลิต: "Batch กำลังทำ N" / "Batch พร้อมเริ่ม N" → หน้างานผลิต
 *  - QC/ผู้บริหาร: "QC ระหว่างผลิต — B-… ขั้นผสม" ต่อขั้นที่รอ QC
 *  - ผู้จัดการ/ผู้บริหาร: "QC ไม่ผ่าน — หยุดงาน" ต่อขั้น · "ปัญหาระหว่างผลิต" ต่อเรื่องที่ยังเปิด
 */
export function buildProductionTasks(positionCode, data) {
  const tasks = [];
  const batches = data.batches ?? [];
  if (canWrite(positionCode, 'production_steps')) {
    const active = batches.filter((batch) =>
      ['weighing', 'mixing', 'filling'].includes(batch.status)
    );
    const ready = batches.filter((batch) => batch.status === 'waiting' && batch.materials_received);
    if (active.length)
      tasks.push({
        key: 'batches-active',
        title: `Batch กำลังทำ ${active.length}`,
        description: summarize(active.map((batch) => batch.batch_number)),
        chip: { text: 'ผลิต', tone: 'purple' },
        href: '#/production',
        actionText: 'ไปหน้างานผลิต →',
      });
    const awaitingClose = batches.filter((batch) => batch.status === 'awaiting_close');
    for (const batch of awaitingClose) {
      tasks.push({
        key: `batch-close-${batch.id}`,
        title: `ปิด Batch ${batch.batch_number}`,
        description: `${batch.production_order_number} · บรรจุแล้ว ${formatNumber(batch.filled_units, 0)} — สรุปได้จริง/Yield ของเสีย`,
        chip: { text: 'รอปิด', tone: 'teal' },
        href: `#/batches/${batch.id}/close`,
        actionText: 'ปิด Batch →',
      });
    }
    if (ready.length)
      tasks.push({
        key: 'batches-ready',
        title: `Batch พร้อมเริ่ม ${ready.length}`,
        description: summarize(ready.map((batch) => batch.batch_number)),
        chip: { text: 'รอเริ่ม', tone: 'gold' },
        href: '#/production',
        actionText: 'เริ่มขั้นชั่ง →',
      });
  }
  const labels = { weighing: 'ชั่ง', mixing: 'ผสม', filling: 'บรรจุ' };
  if (canWrite(positionCode, 'qc_inspections')) {
    for (const step of (data.steps ?? []).filter((item) => item.status === 'qc_pending')) {
      tasks.push({
        key: `step-qc-${step.id}`,
        title: `QC ระหว่างผลิต — ${step.batch_number} ขั้น${labels[step.step_type]}`,
        description: 'ฝ่ายผลิตทำเสร็จแล้ว รอ QC ตรวจก่อนขั้นถัดไป',
        chip: { text: 'รอ QC', tone: 'gold' },
        href: `#/batches/${step.batch_id}`,
        actionText: 'แตะเพื่อตรวจ →',
      });
    }
  }
  if (canWrite(positionCode, 'stock_manager_actions')) {
    for (const step of (data.steps ?? []).filter((item) => item.status === 'failed')) {
      tasks.push({
        key: `step-failed-${step.id}`,
        title: `QC ไม่ผ่าน — หยุดงาน ${step.batch_number}`,
        description: `ขั้น${labels[step.step_type]} · ${step.failure_note ?? ''}`,
        chip: { text: 'หยุดงาน', tone: 'red' },
        href: `#/batches/${step.batch_id}`,
        actionText: 'ตรวจสอบ/เปิดทำใหม่ →',
      });
    }
    // ปิด Batch แล้ว รอรับทราบรายงาน (รับทราบรายงานที่ตัวเองปิดไม่ได้) · Yield ต่ำกว่าเกณฑ์ = การ์ดแดง
    for (const closure of (data.closures ?? []).filter(
      (item) => item.closed_by !== data.profileId
    )) {
      tasks.push({
        key: `batch-report-${closure.batch_id}`,
        title: `${closure.yield_below_alert ? 'Yield ต่ำกว่าเกณฑ์' : 'รายงาน Batch รอรับทราบ'} — ${closure.batch_number}`,
        description: `${closure.production_order_number} · Yield ${closure.yield_percent}% · ปิดโดย ${closure.closed_by_name ?? '-'}`,
        chip: closure.yield_below_alert
          ? { text: 'Yield ต่ำ', tone: 'red' }
          : { text: 'รอรับทราบ', tone: 'gold' },
        href: `#/batches/${closure.batch_id}/report`,
        actionText: 'ดูรายงาน/รับทราบ →',
      });
    }
    for (const output of data.wipLeftovers ?? []) {
      tasks.push({
        key: `wip-leftover-${output.production_order_id}`,
        title: 'ปิดครบทุก Batch แต่ WIP ยังมีของค้าง',
        description:
          'คืนคลังให้หมด (ใบสั่งผลิตจะเป็น "รอแพ็ค" อัตโนมัติ) หรือปิดการผลิตพร้อมเหตุผล',
        chip: { text: 'WIP ค้าง', tone: 'gold' },
        href: `#/production-orders/${output.production_order_id}`,
        actionText: 'เปิดใบสั่งผลิต →',
      });
    }
    for (const issue of data.issues ?? []) {
      tasks.push({
        key: `issue-${issue.id}`,
        title: `ปัญหาระหว่างผลิต — ${issue.batch_number ?? issue.production_order_number}`,
        description: `${issue.description} · โดย ${issue.reported_by_name ?? '-'}`,
        chip: { text: 'ปัญหา', tone: 'red' },
        href: issue.batch_id
          ? `#/batches/${issue.batch_id}`
          : `#/production-orders/${issue.production_order_id}`,
        actionText: 'ดู/ปิดเรื่อง →',
      });
    }
  }
  return tasks;
}
