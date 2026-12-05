/**
 * รายการใบสั่งผลิต (ช่องที่ 3 ของเมนูล่าง)
 * route: #/production-orders
 * ตารางที่ใช้: v_production_orders
 * ทำอะไร: กรองตามกลุ่มสถานะ · ทางเข้า PO ลูกค้า และจัดซื้อ · ปุ่ม "+ ผลิตเก็บ" (ใบสั่งผลิตไม่ผูกลูกค้า)
 */
import { PRODUCTION_ORDER_STATUSES } from '../../shared/constants/production-order-status.js';
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';

// กลุ่มสถานะสำหรับปุ่มกรอง
export const STATUS_GROUPS = [
  {
    key: 'open',
    label: 'ยังไม่ผลิต',
    statuses: ['draft', 'waiting_materials', 'ready_to_produce'],
  },
  {
    key: 'active',
    label: 'กำลังผลิต/แพ็ค',
    statuses: ['in_production', 'awaiting_packing', 'packed'],
  },
  { key: 'closed', label: 'ปิด/ยกเลิก', statuses: ['shipped_closed', 'cancelled'] },
];

export function filterOrdersByGroup(orders, groupKey) {
  const group = STATUS_GROUPS.find((item) => item.key === groupKey);
  return group ? orders.filter((order) => group.statuses.includes(order.status)) : orders;
}

export function renderProductionOrderCard(order) {
  const status = PRODUCTION_ORDER_STATUSES[order.status];
  return element(
    'a',
    { className: 'card', attributes: { href: `#/production-orders/${order.id}` } },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${order.document_number} · ${order.sku_name}`,
        }),
        statusChip(status.label, status.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          order.is_make_to_stock ? 'ผลิตเก็บ' : order.customer_name,
          `${order.planned_batch_count} Batch · ${formatNumber(order.planned_base_units, 0)} หน่วย`,
          order.due_date ? `กำหนด ${formatThaiShortDate(order.due_date)}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

function renderDesktopOrderTable(orders) {
  const headers = ['เลขที่ใบสั่งผลิต', 'สินค้า', 'ลูกค้า', 'จำนวนผลิต', 'กำหนดเสร็จ', 'สถานะ'];
  return element('table', { className: 'desktop-order-table' }, [
    element('thead', {}, [
      element(
        'tr',
        {},
        headers.map((text) => element('th', { text, attributes: { scope: 'col' } }))
      ),
    ]),
    element(
      'tbody',
      {},
      orders.map((order) => {
        const status = PRODUCTION_ORDER_STATUSES[order.status];
        return element('tr', {}, [
          element('td', {}, [
            element('a', {
              text: order.document_number,
              attributes: { href: `#/production-orders/${order.id}` },
            }),
          ]),
          element('td', { text: order.sku_name }),
          element('td', { text: order.is_make_to_stock ? 'ผลิตเก็บ' : order.customer_name }),
          element('td', { text: `${formatNumber(order.planned_base_units, 0)} หน่วย` }),
          element('td', { text: order.due_date ? formatThaiShortDate(order.due_date) : '—' }),
          element('td', {}, [statusChip(status?.label ?? order.status, status?.tone)]),
        ]);
      })
    ),
  ]);
}

export async function renderProductionOrderListPage(container, _params, context) {
  const position = context.sessionStore.getState().profile.positionCode;
  const result = await context.dataService.list('v_production_orders', {
    order: [['created_at', false]],
    limit: 300,
  });
  const orders = result.data ?? [];
  let selectedGroup = 'open';

  const listElement = element('div', { className: 'list desktop-order-list' });
  const groupButtons = STATUS_GROUPS.map((group) =>
    element('button', {
      text: group.label,
      attributes: { type: 'button', 'aria-pressed': String(group.key === selectedGroup) },
    })
  );
  const renderList = () => {
    groupButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(STATUS_GROUPS[index].key === selectedGroup))
    );
    const visible = filterOrdersByGroup(orders, selectedGroup);
    replaceChildren(
      listElement,
      visible.length
        ? [
            element(
              'div',
              { className: 'list desktop-order-cards has-orders' },
              visible.map(renderProductionOrderCard)
            ),
            renderDesktopOrderTable(visible),
          ]
        : [emptyState(result.ok ? 'ไม่มีใบสั่งผลิตในกลุ่มนี้' : result.errorMessage)]
    );
  };
  groupButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      selectedGroup = STATUS_GROUPS[index].key;
      renderList();
    })
  );

  container.append(
    subHeader({
      title: 'ใบสั่งผลิต',
      backHref: '#/',
      actions: [
        element('a', {
          className: 'button is-compact',
          text: 'PO ลูกค้า',
          attributes: { href: '#/customer-pos' },
        }),
        element('a', {
          className: 'button is-compact',
          text: 'จัดซื้อ',
          attributes: { href: '#/purchasing' },
        }),
        element('a', {
          className: 'button is-compact',
          text: 'แพ็ค/ส่ง',
          attributes: { href: '#/shipping' },
        }),
        canSeeBilling(position)
          ? element('a', {
              className: 'button is-compact',
              text: 'วางบิล',
              attributes: { href: '#/billing' },
            })
          : null,
        canWrite(position, 'expenses_record')
          ? element('a', {
              className: 'button is-compact',
              text: 'ค่าใช้จ่าย',
              attributes: { href: '#/expenses' },
            })
          : null,
        canSeeBilling(position)
          ? element('a', {
              className: 'button is-compact',
              text: 'บัญชี',
              attributes: { href: '#/accounting' },
            })
          : null,
      ],
      below: [element('div', { className: 'segmented' }, groupButtons)],
    }),
    pageBody([
      canWrite(position, 'production_orders')
        ? element('a', {
            className: 'button',
            text: '+ ใบสั่งผลิตแบบผลิตเก็บ (ไม่ผูกลูกค้า)',
            attributes: { href: '#/production-orders/new' },
          })
        : null,
      listElement,
    ])
  );
  renderList();
}
