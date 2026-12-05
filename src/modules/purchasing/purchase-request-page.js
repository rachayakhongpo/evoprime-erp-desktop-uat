/**
 * รายละเอียดใบขอซื้อ
 * route: #/purchasing/requests/:id
 * ตารางที่ใช้: purchase_requests, purchase_request_items, v_materials, v_purchase_orders (PO ที่ทำจากใบนี้)
 * ทำอะไร: จัดซื้อกด "ทำใบสั่งซื้อ" → ฟอร์ม PO ที่ใส่สาร/จำนวนให้แล้ว · ยกเลิกต้องมีเหตุผล
 */
import { formatMaterialLabel } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { PURCHASE_ORDER_STATUSES, PURCHASE_REQUEST_STATUSES } from './purchasing-helpers.js';

export async function renderPurchaseRequestPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const requestResult = await dataService.getById('purchase_requests', id);
  const request = requestResult.data;
  if (!request) {
    container.append(
      subHeader({ title: 'ใบขอซื้อ', backHref: '#/purchasing' }),
      pageBody([emptyState(requestResult.errorMessage ?? 'ไม่พบใบขอซื้อ')])
    );
    return;
  }
  const [itemResult, materialResult, orderResult] = await Promise.all([
    dataService.list('purchase_request_items', {
      filters: [['purchase_request_id', 'eq', id]],
      order: [['sort_order', true]],
    }),
    dataService.list('v_materials'),
    dataService.list('v_purchase_orders', {
      filters: [['purchase_request_id', 'eq', id]],
      order: [['created_at', true]],
    }),
  ]);
  const materialById = Object.fromEntries(
    (materialResult.data ?? []).map((material) => [material.id, material])
  );
  const status = PURCHASE_REQUEST_STATUSES[request.status];

  const message = createMessage();
  const reasonInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เหตุผลการยกเลิก (บังคับ)',
      'aria-label': 'เหตุผลการยกเลิก',
    },
  });
  const cancelButton = element('button', {
    className: 'button is-danger is-compact',
    text: 'ยกเลิกใบขอซื้อ',
    attributes: { type: 'button' },
  });
  cancelButton.addEventListener('click', async () => {
    if (!reasonInput.value.trim()) return message.showError('กรอกเหตุผลการยกเลิก');
    setBusy(cancelButton, true);
    const result = await dataService.rpc('cancel_purchase_request', {
      target_request_id: id,
      reason: reasonInput.value.trim(),
    });
    setBusy(cancelButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    container.replaceChildren();
    renderPurchaseRequestPage(container, { id }, context);
  });

  container.append(
    subHeader({
      title: `ใบขอซื้อ ${request.document_number}`,
      eyebrow: request.source === 'reservation_shortage' ? 'จากสารที่ขาด (แผนจอง)' : 'กรอกเอง',
      backHref: '#/purchasing',
      actions: [statusChip(status.label, status.tone)],
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', {
          className: 'card-subtitle',
          text: request.needed_by
            ? `ต้องการของภายใน ${formatThaiShortDate(request.needed_by)}`
            : 'ไม่ระบุวันที่ต้องการ',
        }),
        request.notes ? element('div', { text: request.notes }) : null,
        request.cancel_reason
          ? element('div', {
              className: 'callout tone-red',
              text: `ยกเลิก: ${request.cancel_reason}`,
            })
          : null,
      ]),
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'รายการสาร' }),
        ...(itemResult.data ?? []).map((item) => {
          const material = materialById[item.material_id] ?? {};
          return element('div', { className: 'card-row' }, [
            element('span', {
              text: formatMaterialLabel(position, material.code, material.material_name),
            }),
            element('span', {
              text: `${formatNumber(item.quantity, 4)} ${material.stock_unit ?? ''}`,
              style: { 'font-weight': '700' },
            }),
          ]);
        }),
      ]),
      (orderResult.data ?? []).length
        ? element('section', { className: 'card' }, [
            element('h2', { className: 'card-section-title', text: 'ใบสั่งซื้อจากใบนี้' }),
            ...orderResult.data.map((order) =>
              element(
                'a',
                { className: 'card-row', attributes: { href: `#/purchasing/orders/${order.id}` } },
                [
                  element('span', {
                    text: `${order.document_number} · ${order.supplier_name ?? 'Supplier'}`,
                  }),
                  statusChip(
                    PURCHASE_ORDER_STATUSES[order.status].label,
                    PURCHASE_ORDER_STATUSES[order.status].tone
                  ),
                ]
              )
            ),
          ])
        : null,
      canWrite(position, 'purchase_requests') && request.status === 'open'
        ? element('details', { className: 'card' }, [
            element('summary', { className: 'button is-compact', text: 'ยกเลิกใบขอซื้อ' }),
            element('div', { className: 'form' }, [reasonInput, cancelButton]),
          ])
        : null,
      message.element,
    ]),
    canWrite(position, 'purchase_orders') && request.status === 'open'
      ? element('div', { className: 'action-bar' }, [
          element('a', {
            className: 'button is-primary',
            text: 'ทำใบสั่งซื้อ',
            attributes: { href: `#/purchasing/orders/new/${id}` },
          }),
        ])
      : ''
  );
}
