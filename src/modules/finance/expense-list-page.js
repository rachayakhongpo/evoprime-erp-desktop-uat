/**
 * ค่าใช้จ่าย / เจ้าหนี้ (AP) — เฟส 3.5 ชุด B
 * route: #/expenses · #/expenses/tab/:tab (ผู้บริหาร · การเงิน · ผู้จัดการโรงงาน)
 * แท็บ: รออนุมัติ · ค้างจ่าย (ครบกำหนดใน 7 วัน/เกินกำหนด) · จ่ายแล้ว · ไม่อนุมัติ/ยกเลิก · อายุหนี้ Supplier
 *       · คืนของรอปรับบิล (ชุด 15 — ผู้บริหาร/การเงิน: คืนของ Supplier ที่บิลซื้อจาก PO ยังไม่ปรับ)
 * ตารางที่ใช้: v_expenses · v_ap_aging · v_supplier_return_adjustments + acknowledge_supplier_return()
 * กติกาสำคัญ:
 *  - บิลซื้อจาก PO สร้างอัตโนมัติเมื่อปิดใบรับของ — เห็นเฉพาะผู้บริหาร/การเงิน (RLS) · ผู้จัดการโรงงานเห็นเฉพาะที่บันทึกเอง
 *  - ยอดค้างจ่าย = ยอดจ่ายจริง (หลังหัก ณ ที่จ่าย) − งวดที่จ่ายแล้ว
 */
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { dueText } from './billing-helpers.js';
import {
  EXPENSE_TABS,
  isPaymentRejected,
  needsPaymentApproval,
  PAYABLE_STATES,
} from './expense-helpers.js';

export function expenseCard(expense) {
  const state =
    expense.payable_state === 'open' && expense.status === 'partially_paid'
      ? PAYABLE_STATES.partially_paid
      : PAYABLE_STATES[expense.payable_state];
  const unpaid = ['open', 'due_soon', 'overdue'].includes(expense.payable_state);
  return element(
    'a',
    {
      className: 'card is-accent',
      style: {
        '--card-accent':
          expense.payable_state === 'overdue' ? 'var(--color-red)' : 'var(--color-gold)',
      },
      attributes: { href: `#/expenses/${expense.id}` },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${expense.document_number} · ${expense.supplier_name}`,
        }),
        element('div', { className: 'chip-choices' }, [
          // ชุด 27: ค้างจ่ายแต่ยังไม่อนุมัติจ่าย
          needsPaymentApproval(expense) ? statusChip('รออนุมัติจ่าย', 'gold') : null,
          isPaymentRejected(expense) ? statusChip('ไม่อนุมัติจ่าย', 'red') : null,
          statusChip(state.label, state.tone),
        ]),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          `${formatMoney(expense.net_payable)} บาท`,
          unpaid && Number(expense.paid_amount) > 0
            ? `ค้าง ${formatMoney(expense.outstanding_amount)}`
            : null,
          formatThaiShortDate(expense.expense_date),
          unpaid
            ? `ครบกำหนด ${formatThaiShortDate(expense.due_date)} (${dueText(expense.days_until_due)})`
            : null,
          expense.source === 'purchase_order'
            ? `บิลซื้อ ${expense.purchase_order_number} · ${expense.goods_receipt_number}`
            : expense.category_names,
          expense.exported_at ? 'ส่ง FlowAccount แล้ว' : null,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

function agingTable(rows) {
  if (!rows.length) return emptyState('ไม่มียอดค้างจ่าย Supplier');
  const money = (value) => (Number(value) ? formatMoney(value) : '-');
  const total = (key) => rows.reduce((sum, row) => sum + Number(row[key] ?? 0), 0);
  const columns = [
    ['not_due_amount', 'ยังไม่ถึงกำหนด'],
    ['overdue_1_30', 'เกิน 1-30'],
    ['overdue_31_60', '31-60'],
    ['overdue_61_90', '61-90'],
    ['overdue_over_90', 'เกิน 90 วัน'],
    ['outstanding_amount', 'รวมค้างจ่าย'],
  ];
  return element('section', { className: 'card', style: { 'overflow-x': 'auto' } }, [
    element('table', { className: 'a4-table' }, [
      element('thead', {}, [
        element('tr', {}, [
          element('th', { text: 'Supplier' }),
          ...columns.map(([, label]) => element('th', { className: 'num', text: label })),
        ]),
      ]),
      element('tbody', {}, [
        ...rows.map((row) =>
          element('tr', {}, [
            element('td', { text: `${row.supplier_name} (${row.document_count} ใบ)` }),
            ...columns.map(([key]) => element('td', { className: 'num', text: money(row[key]) })),
          ])
        ),
        element('tr', { style: { 'font-weight': '700' } }, [
          element('td', { text: 'รวม' }),
          ...columns.map(([key]) => element('td', { className: 'num', text: money(total(key)) })),
        ]),
      ]),
    ]),
  ]);
}

/** คืนของ Supplier รอปรับบิล: บันทึก "ปรับแล้ว" + หมายเหตุ (หักบิล/รอใบลดหนี้) */
function returnCard(row, { dataService, reload }) {
  const message = createMessage();
  const note = element('input', {
    attributes: {
      type: 'text',
      'aria-label': 'หมายเหตุการปรับบิล',
      placeholder: 'เช่น หักบิลแล้ว / รอใบลดหนี้ CN-…',
    },
  });
  const button = element('button', {
    className: 'button is-teal',
    text: 'ปรับบิลแล้ว',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    if (!note.value.trim()) return message.showError('ใส่หมายเหตุ');
    setBusy(button, true);
    const result = await dataService.rpc('acknowledge_supplier_return', {
      target_movement_id: row.stock_movement_id,
      note: note.value,
      device: navigator.userAgent,
    });
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('a', {
        className: 'card-title',
        text: `${row.expense_number} · ${row.supplier_name}`,
        attributes: { href: `#/expenses/${row.expense_id}` },
      }),
      row.adjusted_at ? statusChip('ปรับแล้ว', 'teal') : statusChip('รอปรับบิล', 'gold'),
    ]),
    element('div', {
      className: 'card-subtitle',
      text: [
        `คืน ${row.material_code} ${formatNumber(row.quantity, 4)} ${row.stock_unit}`,
        row.return_value === null || row.return_value === undefined
          ? null
          : `มูลค่า ${formatMoney(row.return_value)} บาท`,
        `Lot ${row.lot_number}`,
        `${row.purchase_order_number} · ${row.goods_receipt_number}`,
        formatThaiShortDate(row.returned_at),
        row.return_note,
      ]
        .filter(Boolean)
        .join(' · '),
    }),
    row.adjusted_at
      ? element('div', {
          className: 'muted',
          text: `${row.adjustment_note} · ${row.adjusted_by_name ?? '-'} ${formatThaiShortDate(row.adjusted_at)}`,
        })
      : element('div', { className: 'list' }, [note, button, message.element]),
  ]);
}

export async function renderExpenseListPage(container, { tab: initialTab }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const billing = canSeeBilling(position);
  const reload = () => {
    container.replaceChildren();
    renderExpenseListPage(container, { tab }, context);
  };
  const [expenseResult, agingResult, returnResult] = await Promise.all([
    dataService.list('v_expenses', { order: [['expense_date', false]], limit: 500 }),
    dataService.list('v_ap_aging', { order: [['oldest_due_date', true]] }),
    billing
      ? dataService.list('v_supplier_return_adjustments', {
          order: [['returned_at', false]],
          limit: 200,
        })
      : Promise.resolve({ ok: true, data: [] }),
  ]);
  const returns = returnResult.data ?? [];
  const tabs = EXPENSE_TABS.filter((item) => item.key !== 'returns' || billing);
  const expenses = expenseResult.data ?? [];
  const aging = agingResult.data ?? [];
  let tab = tabs.some((item) => item.key === initialTab) ? initialTab : 'open';
  const unpaid = expenses.filter((row) =>
    ['open', 'due_soon', 'overdue'].includes(row.payable_state)
  );
  const stat = (label, value, color) =>
    element('div', { className: 'stat-tile' }, [
      element('span', { className: 'stat-label', text: label }),
      element('span', {
        className: 'stat-value',
        text: value,
        style: { 'font-size': '18px', ...(color ? { color } : {}) },
      }),
    ]);
  const stats = element('div', { className: 'stat-grid' }, [
    stat(
      'ค้างจ่าย',
      formatMoney(unpaid.reduce((sum, row) => sum + Number(row.outstanding_amount), 0))
    ),
    stat(
      'ครบใน 7 วัน',
      `${unpaid.filter((row) => row.payable_state === 'due_soon').length} ใบ`,
      'var(--color-gold)'
    ),
    stat(
      'เกินกำหนด',
      `${unpaid.filter((row) => row.payable_state === 'overdue').length} ใบ`,
      'var(--color-red)'
    ),
  ]);
  const buttons = tabs.map((item) =>
    element('button', { text: item.label, attributes: { type: 'button' } })
  );
  const list = element('div', { className: 'list' });
  const render = () => {
    buttons.forEach((button, index) => {
      const item = tabs[index];
      const count = item.states
        ? expenses.filter((row) => item.states.includes(row.payable_state)).length
        : item.key === 'returns'
          ? returns.filter((row) => !row.adjusted_at).length
          : aging.length;
      button.textContent = `${item.label} ${count}`;
      button.setAttribute('aria-pressed', String(item.key === tab));
    });
    const item = tabs.find((entry) => entry.key === tab);
    if (item.key === 'returns')
      return replaceChildren(
        list,
        returns.length
          ? returns.map((row) => returnCard(row, { dataService, reload }))
          : [
              emptyState(
                returnResult.ok
                  ? 'ไม่มีการคืนของ Supplier ที่ต้องปรับบิล'
                  : returnResult.errorMessage
              ),
            ]
      );
    if (!item.states) return replaceChildren(list, [agingTable(aging)]);
    const visible = expenses
      .filter((row) => item.states.includes(row.payable_state))
      // ค้างจ่าย: เรียงครบกำหนดก่อน
      .sort((first, second) =>
        tab === 'open' ? first.due_date.localeCompare(second.due_date) : 0
      );
    replaceChildren(
      list,
      visible.length
        ? visible.map(expenseCard)
        : [emptyState(expenseResult.ok ? 'ไม่มีรายการในกลุ่มนี้' : expenseResult.errorMessage)]
    );
  };
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      tab = tabs[index].key;
      render();
    })
  );
  container.append(
    subHeader({
      title: 'ค่าใช้จ่าย / เจ้าหนี้',
      eyebrow: 'บัญชีโรงงาน',
      backHref: '#/',
      actions: canWrite(position, 'expenses_record')
        ? [
            element('a', {
              className: 'button is-primary is-compact',
              text: '+ บันทึกค่าใช้จ่าย',
              attributes: { href: '#/expenses/new' },
            }),
          ]
        : [],
      below: [element('div', { className: 'chip-scroll segmented' }, buttons)],
    }),
    pageBody([
      stats,
      list,
      element('div', {
        className: 'muted',
        text: 'บิลซื้อวัตถุดิบ/บรรจุภัณฑ์สร้างอัตโนมัติเมื่อปิดใบรับของ (ราคาตาม PO) · ส่งออกให้ FlowAccount ที่หน้า "บัญชี"',
      }),
    ])
  );
  render();
}
