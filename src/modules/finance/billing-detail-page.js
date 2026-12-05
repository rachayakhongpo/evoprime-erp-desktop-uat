/**
 * ใบวางบิล — รายละเอียด + รับเงิน + ยกเลิก + พิมพ์ A4
 * route: #/billing/:id (ผู้บริหาร + การเงิน) · #/billing/:id/print
 * ตารางที่ใช้: v_billing_notes, v_billing_note_items, sku_packaging_levels, company_profile
 *              + v_billing_payments · record_billing_payment() · void_billing_payment() · cancel_billing_note()
 * กติกาสำคัญ:
 *  - รับเงินหลายงวด (ชุด 12): วันที่ ยอด หัก ณ ที่จ่าย วิธี หมายเหตุ · รวมไม่เกินคงเหลือ · รับครบ = "รับเงินแล้ว"
 *    ตัวอย่าง: บิล 24,075 · งวด 1 โอน 10,000 → รับบางส่วน (คงเหลือ 14,075) · งวด 2 โอน 13,352.75 + หัก 3% 722.25 → ครบ
 *  - งวดที่บันทึกผิด "ยกเลิกงวด" (เหตุผล ไม่ลบ) · ยกเลิกใบวางบิลได้เฉพาะยังไม่มีงวดรับเงิน → ใบส่งของกลับไปรอวางบิล
 *  - ชุด 26: ใบวางบิลใหม่ "รวมหลายใบแจ้งหนี้ IV" → ตารางแสดงใบแจ้งหนี้ · รับเงินผ่านใบเสร็จ RC (ตัดรายใบแจ้งหนี้)
 *    ตัวอย่าง: BN รวม IV-0001 32,100 + IV-0002 21,400 = 53,500 · รับ 53,500 → ใบเสร็จ RC 1 ใบ ตัดทั้ง 2 ใบ
 *    ใบวางบิลเดิม (ออกจากใบส่งของตรง) ยังรับเงินแบบงวดได้ตามเดิม
 *  - ยังไม่ใช่เอกสารภาษี
 */
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import {
  documentHeader,
  loadCompanyProfile,
  signatureRow,
} from '../../shared/ui/document-header.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatMoney,
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { formatFgQuantity } from '../warehouse/inventory-helpers.js';
import { dueText, PAYMENT_METHODS, PAYMENT_STATES } from './billing-helpers.js';
import { bahtText, INVOICE_STATES, INVOICE_TYPES } from './invoice-helpers.js';
import { receiptForm } from './receipt-form.js';

async function loadBill(dataService, id) {
  const [billResult, itemResult, invoiceResult] = await Promise.all([
    dataService.getById('v_billing_notes', id),
    dataService.list('v_billing_note_items', {
      filters: [['billing_note_id', 'eq', id]],
      order: [['delivery_note_number', true]],
    }),
    dataService.list('v_billing_note_invoices', {
      filters: [['linked_billing_note_id', 'eq', id]],
      order: [['invoiced_on', true]],
    }),
  ]);
  const items = itemResult.data ?? [];
  const skuIds = [...new Set(items.map((item) => item.sku_id))];
  const levelResult = skuIds.length
    ? await dataService.list('sku_packaging_levels', {
        filters: [['sku_id', 'in', `(${skuIds.join(',')})`]],
        order: [['level', true]],
      })
    : { data: [] };
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);
  return {
    bill: billResult.data,
    errorMessage: billResult.errorMessage,
    items,
    levelsBySku,
    invoices: invoiceResult.data ?? [],
  };
}

/** ตารางรายการ + ยอดรวม (ใช้ทั้งหน้าจอและ A4) */
function itemTable(bill, items, levelsBySku) {
  return element('table', { className: 'a4-table' }, [
    element('thead', {}, [
      element('tr', {}, [
        element('th', { text: 'ใบส่งของ' }),
        element('th', { text: 'รายการ' }),
        element('th', { className: 'num', text: 'จำนวน' }),
        element('th', { className: 'num', text: 'ราคา/หน่วย' }),
        element('th', { className: 'num', text: 'จำนวนเงิน' }),
      ]),
    ]),
    element('tbody', {}, [
      ...items.map((item) =>
        element('tr', {}, [
          element('td', {
            text: `${item.delivery_note_number}${item.shipped_at ? ` (${formatThaiShortDate(item.shipped_at)})` : ''}`,
          }),
          element('td', {
            text: `${item.sku_name} (${item.sku_code}) · Lot ${item.lot_number} · ${formatFgQuantity(levelsBySku[item.sku_id], item.base_units).replace(/ \(.*\)$/, '')}`,
          }),
          element('td', { className: 'num', text: formatNumber(item.base_units, 0) }),
          element('td', { className: 'num', text: formatNumber(item.unit_price, 4) }),
          element('td', { className: 'num', text: formatMoney(item.amount) }),
        ])
      ),
      totalRow('รวม', bill.subtotal),
      totalRow(`VAT ${formatNumber(bill.vat_percent, 0)}%`, bill.vat_amount),
      totalRow('ยอดชำระสุทธิ', bill.total_amount, true),
    ]),
  ]);
}
/** ตารางใบแจ้งหนี้ในใบวางบิล (ชุด 26) — หน้าจอแสดงคงเหลือ, A4 แสดงยอดใบ */
function invoiceListTable(bill, invoices, { showOutstanding }) {
  return element('table', { className: 'a4-table' }, [
    element('thead', {}, [
      element('tr', {}, [
        element('th', { text: 'ใบแจ้งหนี้' }),
        element('th', { text: 'รายการ' }),
        element('th', { text: 'ลงวันที่' }),
        element('th', { text: 'ครบกำหนด' }),
        element('th', { className: 'num', text: showOutstanding ? 'คงเหลือ' : 'จำนวนเงิน' }),
      ]),
    ]),
    element('tbody', {}, [
      ...invoices.map((invoice) =>
        element('tr', {}, [
          element('td', {}, [
            showOutstanding
              ? element('a', {
                  text: invoice.document_number,
                  attributes: { href: `#/invoices/${invoice.id}` },
                })
              : document.createTextNode(invoice.document_number),
          ]),
          element('td', {
            text: [
              INVOICE_TYPES[invoice.invoice_type]?.label,
              invoice.customer_reference ?? invoice.customer_po_number,
              invoice.delivery_note_numbers,
              showOutstanding ? INVOICE_STATES[invoice.payment_state]?.label : null,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
          element('td', { text: formatThaiShortDate(invoice.invoiced_on) }),
          element('td', { text: formatThaiShortDate(invoice.due_date) }),
          element('td', {
            className: 'num',
            text: formatMoney(showOutstanding ? invoice.outstanding_amount : invoice.total_amount),
          }),
        ])
      ),
      totalRow('รวมก่อน VAT', bill.subtotal),
      totalRow('VAT', bill.vat_amount),
      totalRow('รวมทั้งสิ้น', bill.total_amount, true),
    ]),
  ]);
}

const totalRow = (label, value, strong = false) =>
  element('tr', { style: strong ? { 'font-weight': '700' } : {} }, [
    element('td', { attributes: { colspan: '4' }, className: 'num', text: label }),
    element('td', { className: 'num', text: formatMoney(value) }),
  ]);

export async function renderBillingDetailPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderBillingDetailPage(container, { id }, context);
  };
  const { bill, errorMessage, items, levelsBySku, invoices } = await loadBill(dataService, id);
  const invoiceBased = invoices.length > 0;
  const paymentResult = await dataService.list('v_billing_payments', {
    filters: [['billing_note_id', 'eq', id]],
    order: [
      ['paid_on', true],
      ['created_at', true],
    ],
  });
  const payments = paymentResult.data ?? [];
  if (!bill) {
    container.append(
      subHeader({ title: 'ใบวางบิล', backHref: '#/billing' }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบใบวางบิล (หรือไม่มีสิทธิ์ดู)')])
    );
    return;
  }
  const state = PAYMENT_STATES[bill.payment_state];
  const message = createMessage();
  const info = element('section', { className: 'card' }, [
    element('div', { className: 'card-title', text: bill.customer_name }),
    element('div', {
      className: 'card-subtitle',
      text: [
        `วางบิล ${formatThaiShortDate(bill.billed_on)}`,
        `เครดิต ${bill.credit_days} วัน`,
        `ครบกำหนด ${formatThaiShortDate(bill.due_date)}`,
        ['billed', 'partially_paid'].includes(bill.status) ? dueText(bill.days_until_due) : null,
      ]
        .filter(Boolean)
        .join(' · '),
    }),
    bill.status !== 'cancelled'
      ? element('div', {
          className: `callout ${bill.status === 'paid' ? 'tone-teal' : 'tone-gold'}`,
          text: `รับแล้ว ${formatMoney(bill.received_amount ?? 0)}${Number(bill.withheld_amount) ? ` + หัก ณ ที่จ่าย ${formatMoney(bill.withheld_amount)}` : ''} · คงเหลือ ${formatMoney(bill.outstanding_amount ?? bill.total_amount)} บาท`,
        })
      : null,
    paymentList(payments, bill, {
      dataService,
      message,
      reload,
      writable: canWrite(position, 'billing'),
    }),
    bill.status === 'cancelled'
      ? element('div', { className: 'callout tone-red', text: `ยกเลิก: ${bill.cancel_reason}` })
      : null,
    bill.notes ? element('div', { text: `หมายเหตุ: ${bill.notes}` }) : null,
  ]);
  const tableCard = element('section', { className: 'card', style: { 'overflow-x': 'auto' } }, [
    invoiceBased
      ? invoiceListTable(bill, invoices, { showOutstanding: true })
      : itemTable(bill, items, levelsBySku),
  ]);

  let actionCard = null;
  if (invoiceBased && canWrite(position, 'billing')) {
    // ใบวางบิลรวมใบแจ้งหนี้: รับเงิน = ออกใบเสร็จตัดใบแจ้งหนี้ที่ค้าง
    const openInvoices = invoices.filter((invoice) =>
      ['issued', 'partially_paid'].includes(invoice.status)
    );
    actionCard = element('div', { className: 'list' }, [
      openInvoices.length
        ? receiptForm({
            customerId: bill.customer_id,
            invoices: openInvoices,
            dataService,
            title: 'รับเงินตามใบวางบิล → ออกใบเสร็จ',
          })
        : null,
      bill.status === 'billed' ? cancelBillDetails(id, dataService, message, reload) : null,
    ]);
  } else if (['billed', 'partially_paid'].includes(bill.status) && canWrite(position, 'billing')) {
    const paidOn = element('input', {
      attributes: { type: 'date', 'aria-label': 'วันที่รับเงิน' },
    });
    paidOn.value = new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
    const amount = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: '0.01',
        min: '0',
        'aria-label': 'ยอดรับเงิน',
      },
    });
    amount.value = String(bill.outstanding_amount ?? bill.total_amount);
    const withholding = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: '0.01',
        min: '0',
        'aria-label': 'หัก ณ ที่จ่าย',
        placeholder: 'หัก ณ ที่จ่าย (บาท)',
      },
    });
    let method = 'transfer';
    const methodButtons = PAYMENT_METHODS.map((item) =>
      element('button', {
        className: 'chip-choice',
        text: item.label,
        attributes: { type: 'button' },
      })
    );
    const refreshMethod = () =>
      methodButtons.forEach((button, index) =>
        button.setAttribute('aria-pressed', String(PAYMENT_METHODS[index].value === method))
      );
    methodButtons.forEach((button, index) =>
      button.addEventListener('click', () => {
        method = PAYMENT_METHODS[index].value;
        refreshMethod();
      })
    );
    refreshMethod();
    const note = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'หมายเหตุ',
        placeholder: 'หมายเหตุ (มีหัก ณ ที่จ่ายต้องใส่ เช่น เลขหนังสือรับรอง)',
      },
    });
    const payButton = element('button', {
      className: 'button is-teal is-large',
      text: payments.some((payment) => !payment.voided_at)
        ? 'บันทึกรับเงินงวดถัดไป'
        : 'บันทึกรับเงิน',
      attributes: { type: 'button' },
    });
    payButton.addEventListener('click', async () => {
      setBusy(payButton, true);
      const result = await dataService.rpc('record_billing_payment', {
        target_note_id: id,
        paid_on: paidOn.value,
        paid_amount: Number(amount.value),
        payment_method: method,
        note: note.value || null,
        withholding_amount: Number(withholding.value || 0),
        device: navigator.userAgent,
      });
      setBusy(payButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    actionCard = element('section', { className: 'card' }, [
      element('h2', { className: 'card-section-title', text: 'รับเงิน (งวดนี้)' }),
      element('div', { className: 'field-grid' }, [paidOn, amount, withholding]),
      element('div', { className: 'chip-choices' }, methodButtons),
      note,
      payButton,
      bill.status === 'billed' ? cancelBillDetails(id, dataService, message, reload) : null,
    ]);
  }

  container.append(
    subHeader({
      title: bill.document_number,
      eyebrow: `ใบวางบิล · ${formatMoney(bill.total_amount)} บาท`,
      backHref: '#/billing',
      actions: [
        statusChip(state.label, state.tone),
        element('a', {
          className: 'button is-compact',
          text: 'พิมพ์',
          attributes: { href: `#/billing/${id}/print` },
        }),
      ],
    }),
    pageBody([
      info,
      tableCard,
      actionCard,
      message.element,
      createTagEditor({
        dataService: context.dataService,
        entityType: 'billing_note',
        entityId: id,
        profile: context.sessionStore.getState().profile,
      }),
    ])
  );
}

/** ยกเลิกใบวางบิล (ยังไม่รับเงิน) → ใบส่งของ/ใบแจ้งหนี้กลับไปรอวางบิล */
function cancelBillDetails(id, dataService, message, reload) {
  const cancelReason = element('input', {
    attributes: { type: 'text', 'aria-label': 'เหตุผลยกเลิก', placeholder: 'เหตุผลยกเลิก' },
  });
  const cancelButton = element('button', {
    className: 'button is-danger is-compact',
    text: 'ยกเลิกใบวางบิล',
    attributes: { type: 'button' },
  });
  cancelButton.addEventListener('click', async () => {
    if (!cancelReason.value.trim()) return message.showError('ใส่เหตุผลการยกเลิก');
    setBusy(cancelButton, true);
    const result = await dataService.rpc('cancel_billing_note', {
      target_note_id: id,
      reason: cancelReason.value,
    });
    setBusy(cancelButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });
  return element('details', {}, [
    element('summary', { text: 'ยกเลิกใบวางบิล' }),
    cancelReason,
    cancelButton,
  ]);
}

/** รายการงวดรับเงิน + ปุ่มยกเลิกงวด (เหตุผล) */
function paymentList(payments, bill, { dataService, message, reload, writable }) {
  if (!payments.length) return null;
  return element('div', { className: 'list' }, [
    element('strong', {
      text: `งวดรับเงิน (${payments.filter((payment) => !payment.voided_at).length})`,
    }),
    ...payments.map((payment, index) => {
      const voidButton =
        writable && !payment.voided_at && bill.status !== 'cancelled'
          ? element('button', {
              className: 'button is-compact',
              text: 'ยกเลิกงวด',
              attributes: { type: 'button' },
            })
          : null;
      voidButton?.addEventListener('click', async () => {
        const reason = window.prompt('เหตุผลที่ยกเลิกงวดนี้');
        if (!reason?.trim()) return;
        setBusy(voidButton, true);
        const result = await dataService.rpc('void_billing_payment', {
          target_payment_id: payment.id,
          reason,
        });
        setBusy(voidButton, false);
        if (!result.ok) return message.showError(result.errorMessage);
        reload();
      });
      return element(
        'div',
        {
          className: 'card-row',
          style: {
            'font-size': '14px',
            ...(payment.voided_at ? { 'text-decoration': 'line-through', opacity: '0.6' } : {}),
          },
        },
        [
          element('div', { className: 'list-item-main' }, [
            element('span', {
              className: 'list-item-title',
              text: `งวด ${index + 1} · ${formatThaiShortDate(payment.paid_on)} · ${formatMoney(payment.amount)} บาท${Number(payment.withholding_amount) ? ` + หัก ${formatMoney(payment.withholding_amount)}` : ''}`,
            }),
            element('span', {
              className: 'list-item-meta',
              text: [
                PAYMENT_METHODS.find((method) => method.value === payment.payment_method)?.label,
                payment.note,
                `${payment.recorded_by_name ?? '-'} ${formatThaiDateTime(payment.created_at)}`,
                payment.voided_at
                  ? `ยกเลิกงวด: ${payment.void_reason} (${payment.voided_by_name ?? '-'})`
                  : null,
              ]
                .filter(Boolean)
                .join(' · '),
            }),
          ]),
          voidButton,
        ]
      );
    }),
  ]);
}

export async function renderBillingPrintPage(container, { id }, context) {
  const { dataService } = context;
  const [{ bill, errorMessage, items, levelsBySku, invoices }, company] = await Promise.all([
    loadBill(dataService, id),
    loadCompanyProfile(dataService),
  ]);
  if (!bill) {
    container.append(
      subHeader({ title: 'พิมพ์ใบวางบิล', backHref: '#/billing' }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบใบวางบิล')])
    );
    return;
  }
  const meta = (label, value) =>
    element('div', {}, [
      element('span', { className: 'muted', text: `${label}: ` }),
      element('strong', { text: value ?? '-' }),
    ]);
  const invoiceBased = invoices.length > 0;
  const poRefs = [
    ...new Set(
      (invoiceBased ? invoices : items)
        .map((item) => item.customer_reference ?? item.customer_po_number)
        .filter(Boolean)
    ),
  ];
  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());
  container.append(
    subHeader({
      title: `พิมพ์ ${bill.document_number}`,
      backHref: `#/billing/${id}`,
      actions: [printButton],
    }),
    pageBody([
      element('article', { className: 'a4-document' }, [
        documentHeader(
          company,
          `${invoiceBased ? 'ใบวางบิล' : 'ใบแจ้งหนี้ / ใบวางบิล'}${bill.status === 'cancelled' ? ' (ยกเลิก)' : ''}`,
          bill.document_number
        ),
        element('div', { className: 'a4-meta' }, [
          meta('ลูกค้า', bill.customer_name),
          meta('วันที่วางบิล', formatThaiShortDate(bill.billed_on)),
          meta('ที่อยู่', bill.customer_address),
          meta('เงื่อนไขชำระ', bill.credit_days ? `เครดิต ${bill.credit_days} วัน` : 'ชำระทันที'),
          meta('เลขผู้เสียภาษี', bill.customer_tax_id),
          meta('ครบกำหนดชำระ', formatThaiShortDate(bill.due_date)),
          meta('อ้างอิง PO ลูกค้า', poRefs.join(', ') || null),
          invoiceBased
            ? meta('ใบแจ้งหนี้', bill.invoice_numbers)
            : meta('ใบส่งของ', bill.delivery_note_numbers),
        ]),
        invoiceBased
          ? invoiceListTable(bill, invoices, { showOutstanding: false })
          : itemTable(bill, items, levelsBySku),
        invoiceBased ? element('div', { text: `(${bahtText(bill.total_amount)})` }) : null,
        bill.status === 'paid'
          ? element('div', { text: `สถานะ: ชำระแล้ว เมื่อ ${formatThaiShortDate(bill.paid_on)}` })
          : Number(bill.received_amount) > 0
            ? element('div', {
                text: `รับแล้ว ${formatMoney(Number(bill.received_amount) + Number(bill.withheld_amount))} · คงเหลือชำระ ${formatMoney(bill.outstanding_amount)} บาท`,
              })
            : null,
        element('div', { className: 'muted', text: 'เอกสารนี้ไม่ใช่ใบกำกับภาษี' }),
        signatureRow(['ผู้วางบิล / วันที่', 'ผู้รับวางบิล / วันที่']),
        element('div', {
          className: 'muted',
          style: { 'font-size': '11px' },
          text: `เอกสารนี้สร้างจากระบบ ERP 2.0 · พิมพ์เมื่อ ${formatThaiDateTime(new Date())}`,
        }),
      ]),
    ])
  );
}
