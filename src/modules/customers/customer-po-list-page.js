import { disabledEditIcon, editIcon, viewIcon } from '../../shared/ui/icon-actions.js';
import { createListPagination, listAllRows } from '../../shared/ui/list-pagination.js';
import { searchTerms } from '../../shared/ui/page-search.js';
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
import { formatDocumentDate } from '../../shared/utils/thai-format.js';
import { CUSTOMER_PO_STATUSES, summarizePoItems } from './customer-po-helpers.js';

export async function renderCustomerPoListPage(container, _params, context) {
  const { profile, session } = context.sessionStore.getState();
  const position = profile.positionCode;
  const result = await listAllRows(context.dataService, 'customer_purchase_orders', {
    select:
      '*, customers(name), customer_po_items(id, ordered_base_units, skus(code, name)), sales_document_followups(customer_po_path,signed_so_path,quotation_created_by,assigned_sales_id)',
    order: [
      ['received_on', false],
      ['document_number', false],
    ],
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

  const search = element('input', {
    attributes: {
      type: 'search',
      placeholder: 'ค้นหาเลข PO ชื่อลูกค้า หรือเลขอ้างอิง',
      'aria-label': 'ค้นหา PO / SO ลูกค้า',
    },
  });
  const list = element('div', { className: 'list' });
  const pagination = createListPagination(render);
  function render() {
    const queries = searchTerms(search.value);
    const rows = (result.data ?? [])
      .map((po) => {
        const relation = po.sales_document_followups;
        const followup = Array.isArray(relation) ? relation[0] : relation;
        const status =
          (po.status === 'open' && customerPoDocumentStatus(followup)) ||
          CUSTOMER_PO_STATUSES[po.status];
        const text = searchTerms(
          [
            po.document_number,
            po.customers?.name,
            po.customer_reference,
            status.label,
            summarizePoItems(po.customer_po_items ?? []),
          ]
            .filter(Boolean)
            .join(' ')
        ).join(' ');
        return { po, status, text, followup };
      })
      .filter(({ text }) => queries.every((term) => text.includes(term)));
    const page = pagination.slice(rows);
    list.replaceChildren(
      ...(page.length
        ? page.map(({ po, status, followup }) => {
            return element(
              'article',
              {
                className: 'card sales-list-record document-list-record',
                attributes: { 'data-record-id': po.id },
                dataset: {
                  pageSearchText: [
                    po.document_number,
                    po.customers?.name,
                    po.customer_reference,
                    status.label,
                    summarizePoItems(po.customer_po_items ?? []),
                    po.requested_delivery_date
                      ? formatDocumentDate(po.requested_delivery_date)
                      : '',
                  ]
                    .filter(Boolean)
                    .join(' '),
                },
              },
              [
                element('div', { className: 'list-item-main' }, [
                  element('div', {
                    className: 'card-title',
                    text: po.document_number,
                  }),
                  element('strong', {
                    className: 'po-customer-name',
                    text: po.customers?.name ?? '—',
                  }),
                  element('div', {
                    className: 'card-subtitle',
                    text: [
                      `${po.customer_po_items?.length ?? 0} รายการสินค้า`,
                      po.customer_reference ? `อ้างอิง ${po.customer_reference}` : null,
                      po.requested_delivery_date
                        ? `กำหนดส่ง ${formatDocumentDate(po.requested_delivery_date)}`
                        : null,
                    ]
                      .filter(Boolean)
                      .join(' · '),
                  }),
                ]),
                element('div', { className: 'document-list-status' }, [
                  statusChip(status.label, status.tone),
                ]),
                element('div', { className: 'record-list-actions' }, [
                  viewIcon(`#/customer-pos/${po.id}/view`, `ดู PO ${po.document_number}`),
                  po.status === 'open' &&
                  (canWrite(position, 'customer_purchase_orders') ||
                    ['chief_accountant'].includes(position) ||
                    (session?.user?.id &&
                      [
                        po.created_by,
                        followup?.assigned_sales_id,
                        followup?.quotation_created_by,
                      ].includes(session.user.id)))
                    ? editIcon(`#/customer-pos/${po.id}/edit`, `แก้ไข PO ${po.document_number}`)
                    : disabledEditIcon(`แก้ไข PO ${po.document_number} ไม่ได้`),
                ]),
              ]
            );
          })
        : [emptyState(result.ok ? 'ไม่พบ PO / SO ลูกค้า' : result.errorMessage)])
    );
  }
  search.addEventListener('input', () => {
    pagination.reset();
    render();
  });
  container.append(
    subHeader({
      title: 'PO / SO ลูกค้า',
      eyebrow: 'เอกสารการขาย',
      backHref: '#/production-orders',
      actions: [addButton],
      search,
    }),
    pageBody([list, pagination.footer])
  );
  render();
}
