/**
 * หน้าใบสั่งซื้อ / อนุมัติใบสั่งซื้อ — ตาม mockup 04-approval
 * route: #/purchasing/orders/:id
 * ลำดับบนหน้า: หัว (รออนุมัติ · 2 จาก 4 รายการ / เลข PO / ป้ายสถานะ) → Supplier · ขอโดย · สำหรับงาน · ต้องการของภายใน
 *              → รายการ (ชื่อจริง · Code · จำนวน × ราคา · ราคาซื้อล่าสุด · ยอด) + รวมก่อน VAT/VAT/รวม → นัดของเข้า → ประวัติ
 *              → ผู้บริหาร: หมายเหตุถึงจัดซื้อ + ปุ่ม "ตีกลับ" / "อนุมัติ PO" (สูง 52px)
 *              → จัดซื้อ: แก้ไข / ส่งขออนุมัติ / ยกเลิก · นัด/เลื่อนนัดของเข้า (PO ที่อนุมัติแล้ว)
 * ตารางที่ใช้: v_purchase_orders, purchase_order_items(+prices), v_materials, v_material_latest_prices,
 *              purchase_order_events, purchase_order_deliveries, profiles + ฟังก์ชัน submit/decide/cancel/schedule
 * กติกาสำคัญ: อนุมัติ = ผู้บริหารคนใดคนหนึ่ง (Blueprint 3) บันทึกชื่อ เวลา อุปกรณ์ · ตีกลับต้องมีเหตุผล
 *   เอกสารแนบ (ใบเสนอราคา/COA) รอตาราง attachments (เฟส 2)
 */
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import {
  canSeeMaterialNames,
  formatMaterialLabel,
} from '../../shared/constants/formula-visibility.js';
import { POSITION_NAMES_TH } from '../../shared/constants/positions.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatMoney,
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import {
  describeApprovalQueue,
  describePurchaseLine,
  describeRequester,
  nextPendingId,
  PURCHASE_ORDER_STATUSES,
} from './purchasing-helpers.js';
import { renderDeliverySection } from './purchase-deliveries.js';

const EVENT_LABELS = {
  created: 'สร้างใบสั่งซื้อ',
  submitted: 'จัดซื้อส่งขออนุมัติ',
  approved: 'อนุมัติ',
  returned: 'ตีกลับ',
  cancelled: 'ยกเลิก',
  delivery_scheduled: 'นัดของเข้า',
  delivery_rescheduled: 'เลื่อนนัดของเข้า',
};

const deviceText = () => (typeof navigator === 'undefined' ? null : navigator.userAgent);

export async function renderPurchaseOrderPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderPurchaseOrderPage(container, { id }, context);
  };
  const orderResult = await dataService.getById('v_purchase_orders', id);
  const order = orderResult.data;
  if (!order) {
    container.append(
      subHeader({ title: 'ใบสั่งซื้อ', backHref: '#/purchasing' }),
      pageBody([emptyState(orderResult.errorMessage ?? 'ไม่พบใบสั่งซื้อ')])
    );
    return;
  }
  const isApprover = canWrite(position, 'purchase_order_approval');
  const [
    itemResult,
    materialResult,
    priceResult,
    eventResult,
    profileResult,
    deliveryResult,
    pendingResult,
  ] = await Promise.all([
    dataService.list('purchase_order_items', {
      select: '*, purchase_order_item_prices(unit_price)',
      filters: [['purchase_order_id', 'eq', id]],
      order: [['sort_order', true]],
    }),
    dataService.list('v_materials'),
    dataService.list('v_material_latest_prices', {
      filters: [['price_type', 'eq', 'last_purchase']],
    }),
    dataService.list('purchase_order_events', {
      filters: [['purchase_order_id', 'eq', id]],
      order: [['created_at', false]],
      limit: 15,
    }),
    dataService.list('profiles', { select: 'id, full_name, nickname, position_code' }),
    dataService.list('purchase_order_deliveries', {
      filters: [['purchase_order_id', 'eq', id]],
      order: [['expected_date', true]],
    }),
    isApprover
      ? dataService.list('purchase_orders', {
          select: 'id',
          filters: [['status', 'eq', 'pending_approval']],
          order: [['submitted_at', true]],
        })
      : Promise.resolve({ data: [] }),
  ]);
  const materialById = Object.fromEntries(
    (materialResult.data ?? []).map((material) => [material.id, material])
  );
  const lastPriceByMaterial = Object.fromEntries(
    (priceResult.data ?? []).map((row) => [row.material_id, row.unit_price])
  );
  const profileById = Object.fromEntries(
    (profileResult.data ?? []).map((profile) => [profile.id, profile])
  );
  const pendingIds = (pendingResult.data ?? []).map((row) => row.id);
  const status = PURCHASE_ORDER_STATUSES[order.status];
  const requester = profileById[order.submitted_by ?? order.created_by];

  const summary = element('section', { className: 'card' }, [
    element(
      'div',
      { className: 'key-values', style: { 'grid-template-columns': 'repeat(2, minmax(0, 1fr))' } },
      [
        keyValue('Supplier', order.supplier_name ?? '-'),
        keyValue(
          'ขอโดย',
          describeRequester(
            requester?.nickname || requester?.full_name,
            POSITION_NAMES_TH[requester?.position_code]
          )
        ),
        keyValue(
          'สำหรับงาน',
          order.production_order_number ?? order.purchase_request_number ?? '-'
        ),
        keyValue(
          'ต้องการของภายใน',
          order.required_by ? formatThaiShortDate(order.required_by) : '-',
          { color: 'var(--color-gold)' }
        ),
      ]
    ),
    order.returned_reason && order.status === 'draft'
      ? element('div', {
          className: 'callout tone-red',
          text: `ผู้บริหารตีกลับ: ${order.returned_reason}`,
        })
      : null,
    order.cancel_reason
      ? element('div', { className: 'callout tone-red', text: `ยกเลิก: ${order.cancel_reason}` })
      : null,
  ]);

  const items = itemResult.data ?? [];
  const itemSection = element('section', { className: 'card' }, [
    element('h2', {
      className: 'card-section-title',
      text: canSeeMaterialNames(position) ? 'รายการ (เห็นชื่อสารจริง)' : 'รายการ',
    }),
    ...items.map((item) => {
      const material = materialById[item.material_id] ?? {};
      const unitPrice = item.purchase_order_item_prices?.unit_price ?? null;
      return element(
        'div',
        {
          className: 'card-row',
          style: { 'padding-bottom': '8px', 'border-bottom': '1px solid var(--color-border)' },
        },
        [
          element('div', { className: 'list-item-main' }, [
            element('span', {
              className: 'list-item-title',
              text: material.material_name ?? formatMaterialLabel(position, material.code, null),
            }),
            element('span', {
              className: 'list-item-meta',
              text: describePurchaseLine({
                code: material.code,
                quantity: item.quantity,
                stockUnit: material.stock_unit,
                unitPrice,
                lastPurchasePrice:
                  unitPrice === null ? null : lastPriceByMaterial[item.material_id],
              }),
            }),
          ]),
          unitPrice === null
            ? null
            : element('span', {
                text: formatMoney(item.quantity * unitPrice),
                style: { 'font-weight': '700' },
              }),
        ]
      );
    }),
    order.subtotal === null || order.subtotal === undefined
      ? element('div', { className: 'muted', text: 'ตำแหน่งของคุณไม่เห็นราคา' })
      : element('div', { className: 'list' }, [
          totalRow('รวม (ก่อน VAT)', `${formatMoney(order.subtotal)} บาท`, true),
          totalRow(
            `VAT ${formatNumber(order.vat_percent)}%`,
            `${formatMoney(order.vat_amount)} บาท`
          ),
          totalRow('รวมทั้งสิ้น', `${formatMoney(order.total_amount)} บาท`),
        ]),
  ]);

  const historySection = element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'ประวัติ' }),
    ...(eventResult.data ?? []).map((event) => {
      const actor = profileById[event.created_by];
      return element('div', { style: { display: 'flex', gap: '8px', 'font-size': '13px' } }, [
        element('span', {
          className: 'muted',
          text: formatThaiDateTime(event.created_at),
          style: { width: '92px', flex: '0 0 auto' },
        }),
        element('span', {
          text: `${EVENT_LABELS[event.event_type]}${event.note ? ` · ${event.note}` : ''} — ${actor?.nickname || actor?.full_name || 'ระบบ'}`,
        }),
      ]);
    }),
  ]);

  const message = createMessage();
  const actionBar = [];
  let approvalNote = null;
  if (isApprover && order.status === 'pending_approval') {
    approvalNote = element('input', {
      attributes: {
        type: 'text',
        placeholder: 'เช่น ต่อรองราคาอีกครั้งก่อนสั่ง',
        'aria-label': 'หมายเหตุถึงจัดซื้อ',
      },
    });
    const rejectButton = element('button', {
      className: 'button is-danger is-large',
      text: 'ตีกลับ',
      attributes: { type: 'button' },
    });
    const approveButton = element('button', {
      className: 'button is-teal is-large',
      text: 'อนุมัติ PO',
      attributes: { type: 'button' },
    });
    const decide = async (approve, button) => {
      if (!approve && !approvalNote.value.trim())
        return message.showError('ตีกลับต้องใส่เหตุผลในช่องหมายเหตุ');
      setBusy(button, true);
      const result = await dataService.rpc('decide_purchase_order', {
        target_order_id: id,
        approve,
        note: approvalNote.value.trim() || null,
        device: deviceText(),
      });
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      await notifyEvent(approve ? 'purchase_order_approved' : 'purchase_order_returned', {
        documentNumber: order.document_number,
        link: `#/purchasing/orders/${id}`,
      });
      const next = nextPendingId(pendingIds, id);
      window.location.hash = next ? `#/purchasing/orders/${next}` : '#/';
    };
    rejectButton.addEventListener('click', () => decide(false, rejectButton));
    approveButton.addEventListener('click', () => decide(true, approveButton));
    actionBar.push(rejectButton, approveButton);
  } else if (canWrite(position, 'purchase_orders') && order.status === 'draft') {
    const submitButton = element('button', {
      className: 'button is-primary',
      text: 'ส่งขออนุมัติ',
      attributes: { type: 'button' },
    });
    submitButton.addEventListener('click', async () => {
      setBusy(submitButton, true);
      const result = await dataService.rpc('submit_purchase_order', { target_order_id: id });
      setBusy(submitButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      await notifyEvent('purchase_order_pending_approval', {
        documentNumber: order.document_number,
        link: `#/purchasing/orders/${id}`,
      });
      reload();
    });
    actionBar.push(
      element('a', {
        className: 'button',
        text: 'แก้ไข',
        attributes: { href: `#/purchasing/orders/${id}/edit` },
      }),
      submitButton
    );
  }

  container.append(
    subHeader({
      title: `ใบสั่งซื้อ ${order.document_number}`,
      eyebrow: describeApprovalQueue(pendingIds, id) ?? 'จัดซื้อ',
      backHref: isApprover && order.status === 'pending_approval' ? '#/' : '#/purchasing',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([
      summary,
      itemSection,
      order.status === 'approved'
        ? renderDeliverySection({ order, deliveries: deliveryResult.data ?? [], context, reload })
        : null,
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'เอกสารแนบ' }),
        element('div', {
          className: 'muted',
          text: 'แนบใบเสนอราคา/COA ได้เมื่อเปิดระบบไฟล์แนบ (เฟส 2)',
        }),
      ]),
      historySection,
      canWrite(position, 'purchase_orders') && order.status !== 'cancelled'
        ? renderCancelSection(order, context, reload)
        : null,
      approvalNote
        ? element('label', { className: 'field' }, [
            element('span', {
              className: 'field-label',
              text: 'หมายเหตุถึงจัดซื้อ (ไม่บังคับ · ตีกลับต้องใส่)',
            }),
            approvalNote,
          ])
        : null,
      message.element,
      createTagEditor({
        dataService: context.dataService,
        entityType: 'purchase_order',
        entityId: id,
        profile: context.sessionStore.getState().profile,
      }),
    ]),
    actionBar.length ? element('div', { className: 'action-bar' }, actionBar) : ''
  );
}

function keyValue(label, value, valueStyle = {}) {
  return element('div', { className: 'key-value' }, [
    element('span', { className: 'key-value-label', text: label }),
    element('span', {
      className: 'key-value-value',
      text: value,
      style: { 'font-size': '14px', ...valueStyle },
    }),
  ]);
}

function totalRow(label, value, emphasize = false) {
  return element('div', { className: 'card-row' }, [
    element('span', { className: 'muted', text: label, style: { 'font-size': '13px' } }),
    element('span', {
      text: value,
      style: {
        'font-weight': '700',
        'font-size': emphasize ? '18px' : '14px',
        color: 'var(--color-navy)',
      },
    }),
  ]);
}

function renderCancelSection(order, context, reload) {
  const reasonInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เหตุผลการยกเลิก (บังคับ)',
      'aria-label': 'เหตุผลการยกเลิก',
    },
  });
  const message = createMessage();
  const button = element('button', {
    className: 'button is-danger is-compact',
    text: 'ยกเลิกใบสั่งซื้อ',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!reasonInput.value.trim()) return message.showError('กรอกเหตุผลการยกเลิก');
    if (!window.confirm(`ยกเลิก ${order.document_number}?`)) return;
    setBusy(button, true);
    const result = await context.dataService.rpc('cancel_purchase_order', {
      target_order_id: order.id,
      reason: reasonInput.value.trim(),
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('details', { className: 'card' }, [
    element('summary', { className: 'button is-compact', text: 'ยกเลิกใบสั่งซื้อ' }),
    element('div', { className: 'form' }, [
      element('label', { className: 'field' }, [reasonInput]),
      button,
      message.element,
    ]),
  ]);
}
