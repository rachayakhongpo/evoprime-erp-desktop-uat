/**
 * หน้ารวมจัดซื้อ — 3 แท็บ: ใบขอซื้อ · ใบสั่งซื้อ · นัดของเข้า
 * route: #/purchasing
 * ตารางที่ใช้: purchase_requests (+items), v_purchase_orders, v_material_arrivals
 * ทำอะไร: ปุ่ม "+ ใบขอซื้อ" (จัดซื้อ/วางแผน/ผู้บริหาร) · "+ ใบสั่งซื้อ" (จัดซื้อ/ผู้บริหาร)
 * ตัวอย่างการ์ด: "PO-2569-0001 · บริษัท สารดี จำกัด" · "2 รายการ · 34,282.80 บาท · ต้องการ 5 ธ.ค." · ป้าย "รออนุมัติ"
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatMoney,
  formatThaiShortDate,
  formatThaiTime,
} from '../../shared/utils/thai-format.js';
import { PURCHASE_ORDER_STATUSES, PURCHASE_REQUEST_STATUSES } from './purchasing-helpers.js';

const TABS = [
  { key: 'orders', label: 'ใบสั่งซื้อ' },
  { key: 'requests', label: 'ใบขอซื้อ' },
  { key: 'arrivals', label: 'นัดของเข้า' },
];

export async function renderPurchasingListPage(container, _params, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const [orderResult, requestResult, arrivalResult] = await Promise.all([
    dataService.list('v_purchase_orders', { order: [['created_at', false]], limit: 200 }),
    dataService.list('purchase_requests', {
      select: '*, purchase_request_items(id)',
      order: [['created_at', false]],
      limit: 200,
    }),
    dataService.list('v_material_arrivals', {
      filters: [['status', 'eq', 'scheduled']],
      order: [['expected_at', true]],
      limit: 200,
    }),
  ]);
  let selectedTab = 'orders';
  const listElement = element('div', { className: 'records-list' });
  const listTitle = element('h2', { className: 'card-section-title' });
  const count = element('span', { className: 'muted', attributes: { role: 'status' } });
  const tabButtons = TABS.map((tab) =>
    element('button', { text: tab.label, attributes: { type: 'button' } })
  );

  const renderList = () => {
    tabButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(TABS[index].key === selectedTab))
    );
    const { rows, result, render, emptyText } = {
      orders: {
        rows: orderResult.data ?? [],
        result: orderResult,
        render: renderOrderCard,
        emptyText: 'ยังไม่มีใบสั่งซื้อ',
      },
      requests: {
        rows: requestResult.data ?? [],
        result: requestResult,
        render: renderRequestCard,
        emptyText: 'ยังไม่มีใบขอซื้อ',
      },
      arrivals: {
        rows: arrivalResult.data ?? [],
        result: arrivalResult,
        render: renderArrivalCard,
        emptyText: 'ยังไม่มีนัดของเข้า',
      },
    }[selectedTab];
    listTitle.textContent = TABS.find((tab) => tab.key === selectedTab).label;
    count.textContent = result.ok ? `${rows.length} รายการ` : '';
    replaceChildren(
      listElement,
      rows.length ? rows.map(render) : [emptyState(result.ok ? emptyText : result.errorMessage)]
    );
  };
  tabButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      selectedTab = TABS[index].key;
      renderList();
    })
  );

  container.append(
    subHeader({
      title: 'จัดซื้อ',
      backHref: '#/',
      actions: [
        element('a', {
          className: 'button is-compact',
          text: 'สารที่ขาด',
          attributes: { href: '#/planning/reservations' },
        }),
      ],
      below: [element('div', { className: 'segmented' }, tabButtons)],
    }),
    pageBody([
      element('div', { className: 'button-row' }, [
        canWrite(position, 'purchase_requests')
          ? element('a', {
              className: 'button',
              text: '+ ใบขอซื้อ',
              attributes: { href: '#/purchasing/requests/new' },
            })
          : null,
        canWrite(position, 'purchase_orders')
          ? element('a', {
              className: 'button is-primary',
              text: '+ ใบสั่งซื้อ',
              attributes: { href: '#/purchasing/orders/new' },
            })
          : null,
      ]),
      element('section', { className: 'card records-panel' }, [
        element('div', { className: 'activity-panel-heading' }, [listTitle, count]),
        listElement,
      ]),
    ])
  );
  renderList();
}

function renderOrderCard(order) {
  const status = PURCHASE_ORDER_STATUSES[order.status];
  return element(
    'a',
    { className: 'records-row', attributes: { href: `#/purchasing/orders/${order.id}` } },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${order.document_number} · ${order.supplier_name ?? 'Supplier'}`,
        }),
        statusChip(status.label, status.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          `${order.item_count} รายการ`,
          order.total_amount === null || order.total_amount === undefined
            ? null
            : `${formatMoney(order.total_amount)} บาท`,
          order.required_by ? `ต้องการ ${formatThaiShortDate(order.required_by)}` : null,
          order.status === 'draft' && order.returned_reason ? 'ถูกตีกลับ' : null,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

function renderRequestCard(request) {
  const status = PURCHASE_REQUEST_STATUSES[request.status];
  return element(
    'a',
    { className: 'records-row', attributes: { href: `#/purchasing/requests/${request.id}` } },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${request.document_number} · ${request.source === 'reservation_shortage' ? 'จากสารที่ขาด' : 'กรอกเอง'}`,
        }),
        statusChip(status.label, status.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          `${request.purchase_request_items?.length ?? 0} รายการ`,
          request.needed_by ? `ต้องการ ${formatThaiShortDate(request.needed_by)}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

function renderArrivalCard(arrival) {
  return element(
    'a',
    {
      className: 'card',
      attributes: { href: `#/purchasing/orders/${arrival.purchase_order_id}` },
      style: { 'border-left': '4px solid var(--color-teal)' },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `ของเข้า · ${arrival.material_codes ?? ''}`,
        }),
        statusChip(formatThaiShortDate(arrival.expected_at), 'teal'),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          arrival.purchase_order_number,
          arrival.supplier_name,
          arrival.expected_time ? `นัด ${formatThaiTime(arrival.expected_at)}` : null,
          arrival.notes,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}
