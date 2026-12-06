/**
 * การเงินเบื้องต้น — ใบแจ้งหนี้ IV · ใบวางบิล BN · ใบเสร็จ RC (ชุด 26 แยกเอกสาร)
 * route: #/billing · #/billing/tab/:tab (ผู้บริหาร + การเงิน)
 * แท็บ: รอออกใบแจ้งหนี้ (ใบส่งของที่ปล่อยแล้ว → ใบแจ้งหนี้ IV) · ใบแจ้งหนี้ค้างรับ (เลือกหลายใบ → ใบวางบิล)
 *       · ใบวางบิล · รับเงินแล้ว · ใบเสร็จ · ยกเลิก
 * ตารางที่ใช้: v_unbilled_delivery_notes, v_invoices, v_billing_notes, v_receipts, v_customer_balances
 *              + create_delivery_invoice() · create_billing_note_from_invoices()
 * กติกาสำคัญ:
 *  - ราคา = ราคาต่อหน่วยของรายการ PO ลูกค้า · VAT 7% หรือ 0% ต่อใบ
 *  - ใบแจ้งหนี้ตามใบส่งของ หักมัดจำ/งวดล่วงหน้าของ PO อัตโนมัติตามสัดส่วน
 *    ตัวอย่าง: PO 100,000 งวดล่วงหน้า 50,000 · ส่ง 50,000 → หัก 25,000 เหลือเรียกเก็บ 25,000 + VAT
 *  - ครบกำหนด = วันออกใบ + เครดิต (วัน) ตามเงื่อนไข PO/ลูกค้า · ใบวางบิลรวมหลายใบแจ้งหนี้ของลูกค้าเดียวกัน
 *  - ใบวางบิลเดิม (ก่อนชุด 26 ออกจากใบส่งของตรง) ยังเปิดดู/รับเงินได้ตามเดิม
 *  - ทุกใบไม่ใช่เอกสารภาษี (สำนักงานบัญชีออกใบกำกับภาษี)
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { dueText, PAYMENT_METHODS, PAYMENT_STATES, VAT_CHOICES } from './billing-helpers.js';
import { INVOICE_STATES, INVOICE_TYPES, invoiceActions } from './invoice-helpers.js';

const OPEN_STATES = ['billed', 'issued', 'partially_paid', 'due_soon', 'overdue'];
const TABS = [
  { key: 'unbilled', label: 'รอออกใบแจ้งหนี้' },
  { key: 'invoices', label: 'ใบแจ้งหนี้ค้างรับ' },
  { key: 'bills', label: 'ใบวางบิล' },
  { key: 'paid', label: 'รับเงินแล้ว' },
  { key: 'receipts', label: 'ใบเสร็จ' },
  { key: 'cancelled', label: 'ยกเลิก' },
];

export function billingCard(bill) {
  const state = PAYMENT_STATES[bill.payment_state];
  return element(
    'a',
    {
      className: 'card is-accent',
      style: {
        '--card-accent':
          bill.payment_state === 'overdue' ? 'var(--color-red)' : 'var(--color-gold)',
      },
      attributes: { href: `#/billing/${bill.id}` },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${bill.document_number} · ${bill.customer_name}`,
        }),
        statusChip(state.label, state.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          `${formatMoney(bill.total_amount)} บาท`,
          bill.payment_state !== 'paid' && Number(bill.received_amount) > 0
            ? `คงเหลือ ${formatMoney(bill.outstanding_amount)}`
            : null,
          `วางบิล ${formatThaiShortDate(bill.billed_on)}`,
          `ครบกำหนด ${formatThaiShortDate(bill.due_date)}`,
          OPEN_STATES.includes(bill.payment_state) ? dueText(bill.days_until_due) : null,
          bill.paid_on ? `รับเงิน ${formatThaiShortDate(bill.paid_on)}` : null,
          bill.invoice_numbers ?? bill.delivery_note_numbers,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

/** การ์ดใบแจ้งหนี้ (ใช้ในรายการ + หน้า PO ลูกค้า) */
export function invoiceCard(invoice, extra = null) {
  const state = INVOICE_STATES[invoice.payment_state] ?? INVOICE_STATES.issued;
  return element(
    'a',
    {
      className: 'card is-accent',
      style: {
        '--card-accent':
          invoice.payment_state === 'overdue' ? 'var(--color-red)' : 'var(--color-purple)',
      },
      attributes: { href: `#/invoices/${invoice.id}` },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${invoice.document_number} · ${invoice.customer_name}`,
        }),
        statusChip(state.label, state.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          INVOICE_TYPES[invoice.invoice_type]?.label,
          `${formatMoney(invoice.total_amount)} บาท`,
          ['issued', 'partially_paid'].includes(invoice.status) &&
          Number(invoice.received_amount) > 0
            ? `คงเหลือ ${formatMoney(invoice.outstanding_amount)}`
            : null,
          `ออก ${formatThaiShortDate(invoice.invoiced_on)}`,
          ['issued', 'partially_paid'].includes(invoice.status)
            ? `ครบกำหนด ${formatThaiShortDate(invoice.due_date)} (${dueText(invoice.days_until_due)})`
            : null,
          invoice.customer_reference ?? invoice.customer_po_number,
          invoice.billing_note_number ? `ใบวางบิล ${invoice.billing_note_number}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
      extra,
    ]
  );
}

function receiptCard(receipt) {
  return element(
    'a',
    {
      className: 'card',
      attributes: { href: `#/receipts/${receipt.id}` },
      style: receipt.voided_at ? { opacity: '0.6' } : {},
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${receipt.document_number} · ${receipt.customer_name}`,
        }),
        receipt.voided_at ? statusChip('ยกเลิก', 'red') : statusChip('รับแล้ว', 'teal'),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          `${formatMoney(receipt.amount)} บาท`,
          Number(receipt.withholding_amount)
            ? `หัก ณ ที่จ่าย ${formatMoney(receipt.withholding_amount)}`
            : null,
          formatThaiShortDate(receipt.received_on),
          PAYMENT_METHODS.find((item) => item.value === receipt.payment_method)?.label,
          receipt.invoice_numbers,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

const todayText = () => new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);

/** ปุ่มเลือก VAT 7% / 0% · คืน { element, value() } */
function vatChooser() {
  let vatPercent = 7;
  const buttons = VAT_CHOICES.map((choice) =>
    element('button', {
      className: 'chip-choice',
      text: choice.label,
      attributes: { type: 'button' },
    })
  );
  const refresh = () =>
    buttons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(VAT_CHOICES[index].value === vatPercent))
    );
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      vatPercent = VAT_CHOICES[index].value;
      refresh();
    })
  );
  refresh();
  return {
    element: element('div', { className: 'chip-choices' }, buttons),
    value: () => vatPercent,
  };
}

const groupByCustomer = (rows) => {
  const groups = {};
  for (const row of rows) (groups[row.customer_id] ??= []).push(row);
  return Object.values(groups);
};

const dateField = (label) => {
  const input = element('input', { attributes: { type: 'date', 'aria-label': label } });
  input.value = todayText();
  return {
    input,
    field: element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: label }),
      input,
    ]),
  };
};

export async function renderBillingListPage(container, { tab: initialTab }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const writable = canWrite(position, 'billing');
  const [unbilledResult, invoiceResult, billResult, receiptResult, balanceResult] =
    await Promise.all([
      dataService.list('v_unbilled_delivery_notes', { order: [['shipped_at', true]] }),
      dataService.list('v_invoices', { order: [['due_date', true]], limit: 500 }),
      dataService.list('v_billing_notes', { order: [['due_date', true]], limit: 300 }),
      dataService.list('v_receipts', { order: [['received_on', false]], limit: 200 }),
      dataService.list('v_customer_balances', { order: [['outstanding_amount', false]] }),
    ]);
  const unbilled = unbilledResult.data ?? [];
  const invoices = invoiceResult.data ?? [];
  const bills = billResult.data ?? [];
  const receipts = receiptResult.data ?? [];
  const balances = balanceResult.data ?? [];
  const openInvoices = invoices.filter((invoice) =>
    ['issued', 'partially_paid'].includes(invoice.status)
  );
  let tab = TABS.some((item) => item.key === initialTab) ? initialTab : 'unbilled';
  const sum = (rows, key) => rows.reduce((total, row) => total + Number(row[key] ?? 0), 0);
  const stats = element('div', { className: 'stat-grid' }, [
    statTile('รอออกใบแจ้งหนี้', `${unbilled.length} ใบส่งของ`),
    statTile('ค้างรับทั้งหมด', formatMoney(sum(balances, 'outstanding_amount'))),
    statTile('เกินกำหนด', formatMoney(sum(balances, 'overdue_amount')), 'var(--color-red)'),
  ]);
  const balanceList = balances.length
    ? element('details', { className: 'card' }, [
        element('summary', { text: `ยอดค้างรับรายลูกค้า (${balances.length} ราย)` }),
        ...balances.map((balance) =>
          element('div', { className: 'card-row' }, [
            element('span', {
              text: `${balance.customer_name} · ${balance.open_document_count} ใบ${balance.oldest_due_date ? ` · เก่าสุดครบ ${formatThaiShortDate(balance.oldest_due_date)}` : ''}`,
            }),
            element('strong', {
              text: `${formatMoney(balance.outstanding_amount)}${Number(balance.overdue_amount) ? ` (เกิน ${formatMoney(balance.overdue_amount)})` : ''}`,
              style: Number(balance.overdue_amount) ? { color: 'var(--color-red)' } : {},
            }),
          ])
        ),
      ])
    : null;
  const buttons = TABS.map((item) =>
    element('button', { text: item.label, attributes: { type: 'button' } })
  );
  const list = element('div', { className: 'list' });

  // แท็บ 1: ใบส่งของ → ใบแจ้งหนี้ (ต่อลูกค้า)
  const renderUnbilled = () =>
    groupByCustomer(unbilled).map((rows) => {
      const message = createMessage();
      const checks = rows.map((row) => {
        const checkbox = element('input', {
          attributes: { type: 'checkbox', 'aria-label': `เลือก ${row.document_number}` },
        });
        checkbox.checked = Number(row.missing_price_count) === 0;
        return { row, checkbox };
      });
      const vat = vatChooser();
      const invoicedOn = dateField('วันที่ใบแจ้งหนี้ (ครบกำหนด = + เครดิต)');
      const createButton = element('button', {
        className: 'button is-primary',
        text: 'ออกใบแจ้งหนี้',
        attributes: { type: 'button' },
      });
      createButton.addEventListener('click', async () => {
        const selected = checks
          .filter((item) => item.checkbox.checked)
          .map((item) => item.row.delivery_note_id);
        if (!selected.length) return message.showError('เลือกใบส่งของอย่างน้อย 1 ใบ');
        setBusy(createButton, true);
        const result = await dataService.rpc('create_delivery_invoice', {
          target_customer_id: rows[0].customer_id,
          delivery_note_ids: selected,
          vat_percent: vat.value(),
          invoiced_on: invoicedOn.input.value || null,
        });
        setBusy(createButton, false);
        if (!result.ok) return message.showError(result.errorMessage);
        window.location.hash = `#/invoices/${result.data.id}`;
      });
      return element(
        'section',
        {
          className: 'card',
          dataset: {
            pageSearchText: rows
              .map((row) => [row.customer_name, row.document_number].filter(Boolean).join(' '))
              .join(' '),
          },
        },
        [
          element('div', { className: 'card-title', text: rows[0].customer_name }),
          ...checks.map(({ row, checkbox }) =>
            element(
              'label',
              { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
              [
                writable ? element('span', { className: 'checkbox-target' }, [checkbox]) : null,
                element('div', { className: 'list-item-main' }, [
                  element('a', {
                    className: 'list-item-title',
                    text: row.document_number,
                    attributes: { href: `#/shipping/${row.delivery_note_id}` },
                  }),
                  element('span', {
                    className: 'list-item-meta',
                    text: [
                      `${formatNumber(row.total_base_units, 0)} หน่วย`,
                      row.customer_reference ?? row.customer_po_number,
                      row.shipped_at ? `ส่ง ${formatThaiShortDate(row.shipped_at)}` : null,
                      Number(row.missing_price_count) > 0
                        ? 'ยังไม่มีราคาใน PO'
                        : `ค่าสินค้าประมาณ ${formatMoney(row.estimated_subtotal)} บาท (ก่อนหักมัดจำ/VAT)`,
                    ]
                      .filter(Boolean)
                      .join(' · '),
                  }),
                ]),
              ]
            )
          ),
          writable ? vat.element : null,
          writable ? invoicedOn.field : null,
          writable ? createButton : null,
          writable
            ? element('div', {
                className: 'muted',
                text: 'มัดจำ/งวดก่อนส่งของ PO จะถูกหักในใบแจ้งหนี้อัตโนมัติตามสัดส่วน',
              })
            : null,
          message.element,
        ]
      );
    });

  // แท็บ 2: ใบแจ้งหนี้ค้างรับ → เลือกหลายใบ (ลูกค้าเดียวกัน) → ใบวางบิล
  const renderOpenInvoices = () =>
    groupByCustomer(openInvoices).map((rows) => {
      const message = createMessage();
      const selectable = rows.filter((invoice) => invoiceActions(invoice).addToBillingNote);
      const checks = new Map();
      const cards = rows.map((invoice) => {
        if (!writable || !selectable.includes(invoice)) return invoiceCard(invoice);
        const checkbox = element('input', {
          attributes: {
            type: 'checkbox',
            'aria-label': `เลือก ${invoice.document_number} เข้าใบวางบิล`,
          },
        });
        checkbox.checked = true;
        checkbox.addEventListener('click', (event) => event.stopPropagation());
        checks.set(invoice.id, checkbox);
        return element(
          'div',
          { className: 'card-row', style: { gap: '8px', 'align-items': 'stretch' } },
          [
            element('label', { className: 'checkbox-target' }, [checkbox]),
            element('div', { style: { flex: '1' } }, [invoiceCard(invoice)]),
          ]
        );
      });
      const billedOn = dateField('วันวางบิล');
      const createButton = element('button', {
        className: 'button is-primary',
        text: 'สร้างใบวางบิลจากใบแจ้งหนี้ที่เลือก',
        attributes: { type: 'button' },
      });
      createButton.addEventListener('click', async () => {
        const selected = [...checks].filter(([, checkbox]) => checkbox.checked).map(([id]) => id);
        if (!selected.length) return message.showError('เลือกใบแจ้งหนี้อย่างน้อย 1 ใบ');
        setBusy(createButton, true);
        const result = await dataService.rpc('create_billing_note_from_invoices', {
          target_customer_id: rows[0].customer_id,
          invoice_ids: selected,
          billed_on: billedOn.input.value || null,
        });
        setBusy(createButton, false);
        if (!result.ok) return message.showError(result.errorMessage);
        window.location.hash = `#/billing/${result.data.id}`;
      });
      return element(
        'section',
        {
          className: 'card',
          dataset: {
            pageSearchText: rows
              .map((row) => [row.customer_name, row.document_number].filter(Boolean).join(' '))
              .join(' '),
          },
        },
        [
          element('div', { className: 'card-row' }, [
            element('div', { className: 'card-title', text: rows[0].customer_name }),
            element('strong', { text: `ค้าง ${formatMoney(sum(rows, 'outstanding_amount'))}` }),
          ]),
          ...cards,
          checks.size ? billedOn.field : null,
          checks.size ? createButton : null,
          message.element,
        ]
      );
    });

  const isCancelled = (row) => row.status === 'cancelled';
  const views = {
    unbilled: () => [
      renderUnbilled(),
      unbilled.length,
      'ไม่มีใบส่งของรอออกใบแจ้งหนี้',
      unbilledResult,
    ],
    invoices: () => [
      renderOpenInvoices(),
      openInvoices.length,
      'ไม่มีใบแจ้งหนี้ค้างรับ',
      invoiceResult,
    ],
    bills: () => {
      const rows = bills.filter((bill) => OPEN_STATES.includes(bill.payment_state));
      return [rows.map(billingCard), rows.length, 'ไม่มีใบวางบิลค้างรับ', billResult];
    },
    paid: () => {
      const rows = [
        ...invoices
          .filter((invoice) => invoice.status === 'paid')
          .map((invoice) => invoiceCard(invoice)),
        ...bills
          .filter((bill) => bill.payment_state === 'paid' && !Number(bill.invoice_count))
          .map(billingCard),
      ];
      return [rows, rows.length, 'ยังไม่มีรายการรับเงินครบ', invoiceResult];
    },
    receipts: () => [receipts.map(receiptCard), receipts.length, 'ยังไม่มีใบเสร็จ', receiptResult],
    cancelled: () => {
      const rows = [
        ...invoices.filter(isCancelled).map((invoice) => invoiceCard(invoice)),
        ...bills.filter(isCancelled).map(billingCard),
      ];
      return [rows, rows.length, 'ไม่มีเอกสารยกเลิก', invoiceResult];
    },
  };

  const render = () => {
    buttons.forEach((button, index) => {
      const item = TABS[index];
      button.textContent = `${item.label} ${views[item.key]()[1]}`;
      button.setAttribute('aria-pressed', String(item.key === tab));
    });
    const [nodes, , emptyText, result] = views[tab]();
    replaceChildren(
      list,
      nodes.length ? nodes : [emptyState(result.ok ? emptyText : result.errorMessage)]
    );
  };
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      tab = TABS[index].key;
      render();
    })
  );
  container.append(
    subHeader({
      title: 'ใบแจ้งหนี้ / วางบิล / รับเงิน',
      eyebrow: 'การเงินเบื้องต้น',
      backHref: '#/',
      below: [element('div', { className: 'chip-scroll segmented' }, buttons)],
    }),
    pageBody([
      stats,
      balanceList,
      list,
      element('div', {
        className: 'muted',
        text: 'ใบแจ้งหนี้ / ใบวางบิล / ใบเสร็จ ไม่ใช่เอกสารภาษี — สำนักงานบัญชีออกใบกำกับภาษี · ราคาใส่ที่หน้า PO ลูกค้า',
      }),
    ])
  );
  render();
}

function statTile(label, value, color) {
  return element('div', { className: 'stat-tile' }, [
    element('span', { className: 'stat-label', text: label }),
    element('span', {
      className: 'stat-value',
      text: value,
      style: { 'font-size': '18px', ...(color ? { color } : {}) },
    }),
  ]);
}
