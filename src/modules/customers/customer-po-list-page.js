import { customerPoDocumentStatus } from '../sales/sales-documents.js';
/**
 * รายการ PO ลูกค้า
 * route: #/customer-pos
 * ตารางที่ใช้: customer_purchase_orders (+ ลูกค้า + รายการ)
 * เกี่ยวกับใคร: ทุกตำแหน่งดูได้ · เพิ่ม: ผู้บริหาร วางแผน
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { ICONS } from '../../shared/ui/icons.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { CUSTOMER_PO_STATUSES, summarizePoItems } from './customer-po-helpers.js';

export async function renderCustomerPoListPage(container, _params, context) {
  const position = context.sessionStore.getState().profile.positionCode;
  const result = await context.dataService.list('customer_purchase_orders', {
    select:
      '*, customers(name), customer_po_items(id, ordered_base_units, skus(code, name)), sales_document_followups(customer_po_path,signed_so_path)',
    order: [
      ['received_on', false],
      ['document_number', false],
    ],
    limit: 200,
  });
  const addButton = canWrite(position, 'customer_purchase_orders')
    ? element(
        'a',
        {
          className: 'button is-primary is-compact',
          iconHtml: ICONS.plus,
          attributes: { href: '#/customer-pos/new' },
        },
        ['PO ใหม่']
      )
    : null;

  container.append(
    subHeader({
      title: 'PO / SO ลูกค้า',
      eyebrow: 'เอกสารการขาย',
      backHref: '#/production-orders',
      actions: [addButton],
    }),
    pageBody([
      result.ok ? null : emptyState(result.errorMessage),
      result.ok && result.data.length === 0 ? emptyState('ยังไม่มี PO ลูกค้า') : null,
      ...(result.data ?? []).map((po) => {
        const relation = po.sales_document_followups;
        const followup = Array.isArray(relation) ? relation[0] : relation;
        const status =
          (po.status === 'open' && customerPoDocumentStatus(followup)) ||
          CUSTOMER_PO_STATUSES[po.status];
        return element(
          'a',
          {
            className: 'card',
            attributes: { href: `#/customer-pos/${po.id}` },
            dataset: {
              pageSearchText: [
                po.document_number,
                po.customers?.name,
                po.customer_reference,
                status.label,
                summarizePoItems(po.customer_po_items ?? []),
                po.requested_delivery_date ? formatThaiShortDate(po.requested_delivery_date) : '',
              ]
                .filter(Boolean)
                .join(' '),
            },
          },
          [
            element('div', { className: 'card-row' }, [
              element('div', {
                className: 'card-title',
                text: `${po.document_number} — ${po.customers?.name ?? ''}`,
              }),
              statusChip(status.label, status.tone),
            ]),
            element('div', {
              className: 'card-subtitle',
              text: [
                summarizePoItems(po.customer_po_items ?? []),
                po.customer_reference ? `อ้างอิง ${po.customer_reference}` : null,
                po.requested_delivery_date
                  ? `กำหนดส่ง ${formatThaiShortDate(po.requested_delivery_date)}`
                  : null,
              ]
                .filter(Boolean)
                .join(' · '),
            }),
          ]
        );
      }),
    ])
  );
}
