/**
 * หน้าใบสั่งผลิต (แกนของระบบ) — ตาม mockup 02-production-order
 * route: #/production-orders/:id
 * ลำดับบนหน้า: หัว (MO · สินค้า) → สรุป (ลูกค้า/PO สถานะ จำนวน Batch กำหนดส่ง แถบสถานะ) → กำหนดการ (ตารางงานรวม)
 *              → วัตถุดิบ (BOM × Batch เป็น Code) → ไทม์ไลน์ → ปุ่มล่าง (ดูในตารางงาน / ปุ่มสถานะถัดไป)
 * ตารางที่ใช้: v_production_orders, boms, v_master_schedule, v_bom_item_quantities, v_materials,
 *              production_order_events, profiles, change_production_order_status(), shift_production_order_activities()
 * กติกาสำคัญ:
 *  - วัตถุดิบแสดงเป็น Code (ชื่อจริงเฉพาะตำแหน่งที่ฐานข้อมูลส่งชื่อมา) · "พอ/ขาด" ต้องใช้สต็อก (เฟส 2)
 *  - ปุ่ม "เริ่มผลิต" ตอนนี้เปลี่ยนสถานะอย่างเดียว · ส่วน "ใบเบิกวัตถุดิบ" (เฟส 2 ชุด B) แสดงสถานะเบิก + สร้างใบเบิก
 */
import { depositHoldCallout } from '../finance/customer-po-billing-section.js';
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { formatMaterialLabel } from '../../shared/constants/formula-visibility.js';
import {
  PLAN_ACTIVITY_STATUSES,
  PLAN_ACTIVITY_TYPES,
} from '../../shared/constants/plan-activity-types.js';
import {
  availableStatusActions,
  primaryStatusAction,
  PRODUCTION_ORDER_STATUSES,
  STATUS_STEPPER,
  statusLabel,
} from '../../shared/constants/production-order-status.js';
import { reopenForm } from '../../shared/ui/reopen-form.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
  formatThaiTime,
} from '../../shared/utils/thai-format.js';
import { describeQuantity } from '../customers/customer-po-helpers.js';
import { describeMissingSteps, missingPlanSteps, PLAN_STEPS_HELP } from './plan-steps.js';
import { renderRescheduleSection } from './reschedule-requests.js';
import {
  changeStatus,
  renderNoteForm,
  renderOtherActions,
  renderShiftControl,
} from './production-order-actions.js';
import { groupPackagingBySku } from '../customers/customer-po-item-rows.js';
import { renderRequisitionSection } from '../warehouse/requisition-section.js';
import { renderBatchSection } from '../production/batch-section.js';

const TIMELINE_LIMIT = 10;

/** ข้อความไทม์ไลน์ ตัวอย่าง: status_changed ready→in_production → "เปลี่ยนสถานะ: พร้อมผลิต → กำลังผลิต" */
export function describeTimelineEvent(event) {
  if (event.event_type === 'created') return 'สร้างใบสั่งผลิต';
  if (event.event_type === 'cancelled') return `ยกเลิก${event.note ? `: ${event.note}` : ''}`;
  if (event.event_type === 'note') return event.note;
  return `เปลี่ยนสถานะ: ${statusLabel(event.from_status)} → ${statusLabel(event.to_status)}${event.note ? ` (${event.note})` : ''}`;
}

export async function renderProductionOrderDetailPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderProductionOrderDetailPage(container, { id }, context);
  };

  const orderResult = await dataService.getById('v_production_orders', id);
  const order = orderResult.data;
  if (!order) {
    container.append(
      subHeader({ title: 'ใบสั่งผลิต', backHref: '#/production-orders' }),
      pageBody([emptyState(orderResult.errorMessage ?? 'ไม่พบใบสั่งผลิต')])
    );
    return;
  }
  const [
    bomResult,
    activityResult,
    quantityResult,
    eventResult,
    profileResult,
    packagingResult,
    poItemResult,
    rescheduleResult,
  ] = await Promise.all([
    dataService.getById('boms', order.bom_id),
    dataService.list('v_master_schedule', {
      filters: [['production_order_id', 'eq', id]],
      order: [['planned_start', true]],
    }),
    dataService.list('v_bom_item_quantities', {
      filters: [['bom_id', 'eq', order.bom_id]],
      order: [['material_code', true]],
    }),
    dataService.list('production_order_events', {
      filters: [['production_order_id', 'eq', id]],
      order: [['created_at', false]],
      limit: TIMELINE_LIMIT,
    }),
    dataService.list('profiles', { select: 'id, full_name, nickname' }),
    dataService.list('sku_packaging_levels', { filters: [['sku_id', 'eq', order.sku_id]] }),
    order.customer_po_item_id
      ? dataService.getById('customer_po_items', order.customer_po_item_id)
      : Promise.resolve({ data: null }),
    dataService.list('v_reschedule_requests', {
      filters: [['production_order_id', 'eq', id]],
      order: [['created_at', false]],
      limit: 10,
    }),
  ]);
  const bom = bomResult.data;
  const levels = groupPackagingBySku(packagingResult.data ?? [])[order.sku_id] ?? [];
  const quantities = quantityResult.data ?? [];
  const materialNames = await loadVisibleMaterialNames(quantities, context);
  const nameById = Object.fromEntries(
    (profileResult.data ?? []).map((profile) => [profile.id, profile.nickname || profile.full_name])
  );

  const status = PRODUCTION_ORDER_STATUSES[order.status];
  const summaryCard = element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('div', {
        className: 'card-subtitle',
        text: order.is_make_to_stock
          ? 'ผลิตเก็บ (ไม่ผูกลูกค้า)'
          : `ลูกค้า ${order.customer_name}${order.customer_reference ? ` · PO ลูกค้า ${order.customer_reference}` : ''}`,
      }),
      statusChip(status.label, status.tone),
    ]),
    element('div', { className: 'key-values' }, [
      keyValue(
        'จำนวนสั่ง',
        describeQuantity(poItemResult.data?.ordered_base_units ?? order.planned_base_units, levels)
      ),
      keyValue(
        'Batch',
        bom
          ? `${order.planned_batch_count} × ${formatNumber(bom.batch_size)} ${bom.batch_unit}`
          : `${order.planned_batch_count}`
      ),
      keyValue('กำหนดส่ง', order.due_date ? formatThaiShortDate(order.due_date) : '-'),
    ]),
    renderStatusStepper(order.status),
    order.cancel_reason
      ? element('div', { className: 'card-subtitle', text: `เหตุผลยกเลิก: ${order.cancel_reason}` })
      : null,
  ]);

  const writablePlan = canWrite(position, 'plan_activities');
  const scheduleCard = element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('h2', { className: 'card-section-title', text: 'กำหนดการ (ตารางงานรวม)' }),
      writablePlan && order.status !== 'cancelled' && order.status !== 'shipped_closed'
        ? element('a', {
            className: 'button is-compact',
            text: '+ ลงแผน',
            attributes: { href: `#/planning/activities/new/${id}` },
          })
        : null,
    ]),
    ...(activityResult.data ?? []).map((activity) => {
      const type = PLAN_ACTIVITY_TYPES[activity.activity_type];
      return element(
        'a',
        {
          className: 'card-row',
          attributes: {
            href: writablePlan ? `#/planning/activities/${activity.id}` : `#/planning`,
          },
        },
        [
          element('span', {
            text: formatThaiShortDate(activity.planned_start),
            style: { width: '52px', 'font-size': '12px', 'font-weight': '700', color: type.color },
          }),
          element('span', {
            style: {
              width: '8px',
              height: '8px',
              'border-radius': '4px',
              background: type.color,
              flex: '0 0 auto',
            },
          }),
          element('span', {
            text: `${type.label}${activity.room_code ? ` ห้อง ${activity.room_code}` : ''} · ${formatThaiTime(activity.planned_start)}`,
            style: { 'font-size': '13px', flex: '1 1 auto' },
          }),
          element('span', {
            className: 'muted',
            text: PLAN_ACTIVITY_STATUSES[activity.status].label,
          }),
        ]
      );
    }),
    // ข้อความช่วย: ลงแผนครบ 5 ขั้น และบอกขั้นที่ยังไม่ลง (เจ้าของโปรเจกต์ขอ 27 พ.ย. 2569)
    element('div', { className: 'muted', text: PLAN_STEPS_HELP }),
    ['cancelled', 'shipped_closed'].includes(order.status)
      ? null
      : element('div', {
          className: `callout ${missingPlanSteps(activityResult.data ?? []).length ? 'tone-gold' : 'tone-teal'}`,
          text: describeMissingSteps(missingPlanSteps(activityResult.data ?? [])),
        }),
    writablePlan && (activityResult.data ?? []).length > 0
      ? renderShiftControl(id, context, reload)
      : null,
  ]);

  const materialCard = element('section', { className: 'card' }, [
    element('h2', {
      className: 'card-section-title',
      text: `วัตถุดิบ (ตาม BOM × ${order.planned_batch_count} Batch รวม Loss)`,
    }),
    ...quantities.map((quantity) =>
      element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
        element('span', {
          text: formatMaterialLabel(
            position,
            quantity.material_code,
            materialNames[quantity.material_id]
          ),
        }),
        element('span', {
          // ยอดเบิก = สูตร + Loss (บรรจุภัณฑ์ไม่บวก Loss) — ตัวอย่าง 100 kg + 2% = 102 kg
          text: `${formatNumber((quantity.issue_quantity_per_batch ?? quantity.quantity_per_batch) * order.planned_batch_count)} ${quantity.stock_unit}`,
          style: { 'font-weight': '600' },
        }),
        element('span', { className: 'muted', text: '—' }),
      ])
    ),
    element('a', {
      className: 'card-action-hint',
      text: 'เช็คสต็อกพอ/ขาด → หน้าสต็อก (ฟิลเตอร์ตาม BOM) →',
      attributes: { href: '#/stock' },
    }),
  ]);

  const timelineCard = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ไทม์ไลน์ล่าสุด' }),
    ...(eventResult.data ?? []).map((event) =>
      element('div', { style: { display: 'flex', gap: '8px', 'font-size': '13px' } }, [
        element('span', {
          className: 'muted',
          text: formatThaiDateTime(event.created_at),
          style: { width: '92px', flex: '0 0 auto' },
        }),
        element('span', {
          text: `${describeTimelineEvent(event)} — ${nameById[event.created_by] ?? 'ระบบ'}`,
        }),
      ])
    ),
    renderNoteForm(id, context, reload),
    // ระบบปิดเมื่อส่ง FG ครบ (ชุด 12) → ผู้บริหารเปิดกลับเป็น "แพ็คแล้ว" ได้พร้อมเหตุผล
    order.status === 'shipped_closed' && position === 'executive'
      ? reopenForm({
          title: 'เปิดใบสั่งผลิตกลับ (ผู้บริหาร)',
          buttonText: 'เปิดกลับเป็น "แพ็คแล้ว"',
          rpcName: 'reopen_production_order',
          buildArgs: (reason) => ({ target_order_id: id, reason }),
          context,
          reload,
        })
      : null,
  ]);

  const actions = availableStatusActions(order.status, {
    canChangeStatus: canWrite(position, 'production_order_status'),
    canCancel: canWrite(position, 'production_order_cancel'),
  });
  const primaryAction = primaryStatusAction(actions);
  const primaryButton = primaryAction
    ? element('button', {
        className: 'button is-primary',
        text: primaryAction.label,
        attributes: { type: 'button' },
      })
    : null;
  primaryButton?.addEventListener('click', () =>
    changeStatus(order, primaryAction, null, primaryButton, context, reload)
  );

  container.append(
    subHeader({
      title: `${order.document_number} · ${order.sku_name}`,
      eyebrow: 'ใบสั่งผลิต',
      backHref: '#/production-orders',
    }),
    pageBody([
      // มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต (ชุด 26 · เตือนเท่านั้น ไม่บล็อก)
      await depositHoldCallout(dataService, ['production_order_ids', 'cs', `{${order.id}}`]),
      summaryCard,
      scheduleCard,
      renderRescheduleSection({
        order,
        activities: activityResult.data ?? [],
        requests: rescheduleResult.data ?? [],
        context,
        reload,
      }),
      materialCard,
      await renderRequisitionSection(order, context),
      await renderBatchSection(order, context, reload),
      timelineCard,
      actions.length > 1
        ? renderOtherActions(
            order,
            actions.filter((action) => action !== primaryAction),
            context,
            reload
          )
        : null,
      createTagEditor({
        dataService: context.dataService,
        entityType: 'production_order',
        entityId: id,
        profile: context.sessionStore.getState().profile,
      }),
    ]),
    element('div', { className: 'action-bar' }, [
      element('a', {
        className: 'button',
        text: 'ดูในตารางงาน',
        attributes: { href: '#/planning' },
      }),
      primaryButton,
    ])
  );
}

function keyValue(label, value) {
  return element('div', { className: 'key-value' }, [
    element('span', { className: 'key-value-label', text: label }),
    element('span', { className: 'key-value-value', text: value }),
  ]);
}

/** แถบสถานะ (mockup 02): สถานะปัจจุบันพื้นเขียวน้ำทะเล ที่เหลือพื้นเทา */
function renderStatusStepper(currentStatus) {
  return element(
    'div',
    { style: { display: 'flex', gap: '6px', 'align-items': 'center', 'flex-wrap': 'wrap' } },
    [
      element('span', { className: 'muted', text: 'สถานะ:' }),
      ...STATUS_STEPPER.map((status) =>
        statusChip(
          PRODUCTION_ORDER_STATUSES[status].label,
          status === currentStatus ? 'solid-teal' : 'neutral'
        )
      ),
    ]
  );
}

/** ชื่อจริงของสาร — เฉพาะเมื่อฐานข้อมูลส่งมา (ตำแหน่งที่ไม่มีสิทธิ์จะได้ null → แสดง Code) */
async function loadVisibleMaterialNames(quantities, context) {
  if (quantities.length === 0) return {};
  const ids = quantities.map((quantity) => quantity.material_id);
  const result = await context.dataService.list('v_materials', {
    filters: [['id', 'in', `(${ids.join(',')})`]],
  });
  return Object.fromEntries(
    (result.data ?? []).map((material) => [material.id, material.material_name])
  );
}
