/**
 * ใบแจ้งหนี้ IV — รายละเอียด + รับเงิน (ออกใบเสร็จ) + ยกเลิก + พิมพ์ A4
 * route: #/invoices/:id · #/invoices/:id/print (ผู้บริหาร + การเงิน)
 * ตารางที่ใช้: v_invoices, v_invoice_items, v_invoice_advance_deductions, v_receipt_allocations, company_profile
 *              + record_receipt() · cancel_invoice()
 * กติกาสำคัญ:
 *  - ชนิด: มัดจำ / งวดก่อนส่ง (1 บรรทัดงวด) · ตามใบส่งของ (รายการสินค้า + หักมัดจำ/งวดล่วงหน้า)
 *    ตัวอย่าง: ค่าสินค้า 50,000 − หักมัดจำ/งวด 25,000 = 25,000 + VAT 1,750 = 26,750
 *  - ยกเลิกได้เมื่อยังไม่รับเงิน · ไม่อยู่ในใบวางบิล · ยังไม่ส่งออก FlowAccount (ฐานข้อมูลตรวจซ้ำ)
 *  - ไม่ใช่ใบกำกับภาษี
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import {
  documentHeader,
  loadCompanyProfile,
  signatureRow,
} from '../../shared/ui/document-header.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatMoney,
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { dueText, PAYMENT_METHODS } from './billing-helpers.js';
import { bahtText, INVOICE_STATES, INVOICE_TYPES, invoiceActions } from './invoice-helpers.js';
import { receiptForm } from './receipt-form.js';

export async function loadInvoice(dataService, id) {
  const [invoiceResult, itemResult, deductionResult, allocationResult] = await Promise.all([
    dataService.getById('v_invoices', id),
    dataService.list('v_invoice_items', {
      filters: [['invoice_id', 'eq', id]],
      order: [['sort_order', true]],
    }),
    dataService.list('v_invoice_advance_deductions', { filters: [['invoice_id', 'eq', id]] }),
    dataService.list('v_receipt_allocations', {
      filters: [['invoice_id', 'eq', id]],
      order: [['received_on', true]],
    }),
  ]);
  return {
    invoice: invoiceResult.data,
    errorMessage: invoiceResult.errorMessage,
    items: itemResult.data ?? [],
    deductions: deductionResult.data ?? [],
    allocations: allocationResult.data ?? [],
  };
}

const totalRow = (label, value, strong = false) =>
  element('tr', { style: strong ? { 'font-weight': '700' } : {} }, [
    element('td', { attributes: { colspan: '4' }, className: 'num', text: label }),
    element('td', { className: 'num', text: formatMoney(value) }),
  ]);

/** ตารางรายการ + หักงวดล่วงหน้า + ยอดรวม (หน้าจอและ A4) */
export function invoiceTable(invoice, items, deductions) {
  return element('table', { className: 'a4-table' }, [
    element('thead', {}, [
      element('tr', {}, [
        element('th', { text: 'ลำดับ' }),
        element('th', { text: 'รายการ' }),
        element('th', { className: 'num', text: 'จำนวน' }),
        element('th', { className: 'num', text: 'ราคา/หน่วย' }),
        element('th', { className: 'num', text: 'จำนวนเงิน' }),
      ]),
    ]),
    element('tbody', {}, [
      ...items.map((item, index) =>
        element('tr', {}, [
          element('td', { text: String(index + 1) }),
          element('td', {
            text:
              item.line_type === 'delivery'
                ? `${item.sku_name} (${item.sku_code}) · Lot ${item.lot_number} · ${item.delivery_note_number}${item.shipped_at ? ` (${formatThaiShortDate(item.shipped_at)})` : ''}`
                : item.description,
          }),
          element('td', {
            className: 'num',
            text: item.base_units
              ? `${formatNumber(item.base_units, 0)} ${item.unit_name ?? ''}`.trim()
              : '1 งวด',
          }),
          element('td', {
            className: 'num',
            text:
              item.unit_price !== null
                ? formatNumber(item.unit_price, 4)
                : formatMoney(item.amount),
          }),
          element('td', { className: 'num', text: formatMoney(item.amount) }),
        ])
      ),
      Number(invoice.advance_deduction) > 0 ? totalRow('รวมค่าสินค้า', invoice.goods_amount) : null,
      ...deductions.map((deduction) =>
        totalRow(
          `หัก เงินมัดจำ/งวดรับล่วงหน้า ${deduction.customer_po_number}${deduction.customer_reference ? ` (${deduction.customer_reference})` : ''}`,
          -Number(deduction.amount)
        )
      ),
      totalRow('รวมก่อน VAT', invoice.subtotal),
      totalRow(`VAT ${formatNumber(invoice.vat_percent, 0)}%`, invoice.vat_amount),
      totalRow('ยอดชำระสุทธิ', invoice.total_amount, true),
    ]),
  ]);
}

export async function renderInvoiceDetailPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const writable = canWrite(position, 'billing');
  const reload = () => {
    container.replaceChildren();
    renderInvoiceDetailPage(container, { id }, context);
  };
  const { invoice, errorMessage, items, deductions, allocations } = await loadInvoice(
    dataService,
    id
  );
  if (!invoice) {
    container.append(
      subHeader({ title: 'ใบแจ้งหนี้', backHref: '#/billing/tab/invoices' }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบใบแจ้งหนี้ (หรือไม่มีสิทธิ์ดู)')])
    );
    return;
  }
  const state = INVOICE_STATES[invoice.payment_state] ?? INVOICE_STATES.issued;
  const type = INVOICE_TYPES[invoice.invoice_type];
  const actions = invoiceActions(invoice);
  const message = createMessage();
  const info = element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('div', { className: 'card-title', text: invoice.customer_name }),
      statusChip(type.label, type.tone),
    ]),
    element('div', {
      className: 'card-subtitle',
      text: [
        `ออก ${formatThaiShortDate(invoice.invoiced_on)}`,
        invoice.credit_days ? `เครดิต ${invoice.credit_days} วัน` : null,
        `ครบกำหนด ${formatThaiShortDate(invoice.due_date)}`,
        ['issued', 'partially_paid'].includes(invoice.status)
          ? dueText(invoice.days_until_due)
          : null,
      ]
        .filter(Boolean)
        .join(' · '),
    }),
    invoice.customer_po_id
      ? element('a', {
          className: 'muted',
          text: `PO ลูกค้า ${invoice.customer_po_number}${invoice.customer_reference ? ` (${invoice.customer_reference})` : ''}`,
          attributes: { href: `#/customer-pos/${invoice.customer_po_id}` },
        })
      : null,
    invoice.billing_note_id
      ? element('a', {
          className: 'muted',
          text: `อยู่ในใบวางบิล ${invoice.billing_note_number}`,
          attributes: { href: `#/billing/${invoice.billing_note_id}` },
        })
      : null,
    invoice.status !== 'cancelled'
      ? element('div', {
          className: `callout ${invoice.status === 'paid' ? 'tone-teal' : 'tone-gold'}`,
          text: `รับแล้ว ${formatMoney(invoice.received_amount)}${Number(invoice.withheld_amount) ? ` + หัก ณ ที่จ่าย ${formatMoney(invoice.withheld_amount)}` : ''} · คงเหลือ ${formatMoney(invoice.outstanding_amount)} บาท`,
        })
      : element('div', { className: 'callout tone-red', text: `ยกเลิก: ${invoice.cancel_reason}` }),
    invoice.notes ? element('div', { text: `หมายเหตุ: ${invoice.notes}` }) : null,
  ]);
  const receiptList = allocations.length
    ? element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'ใบเสร็จรับเงิน' }),
        ...allocations.map((allocation) =>
          element(
            'a',
            {
              className: 'card-row',
              attributes: { href: `#/receipts/${allocation.receipt_id}` },
              style: allocation.voided_at
                ? { 'text-decoration': 'line-through', opacity: '0.6' }
                : {},
            },
            [
              element('span', {
                text: `${allocation.receipt_number} · ${formatThaiShortDate(allocation.received_on)} · ${PAYMENT_METHODS.find((item) => item.value === allocation.payment_method)?.label ?? ''}`,
              }),
              element('strong', {
                text: `${formatMoney(allocation.amount)}${Number(allocation.withholding_amount) ? ` + หัก ${formatMoney(allocation.withholding_amount)}` : ''}`,
              }),
            ]
          )
        ),
      ])
    : null;

  let cancelCard = null;
  if (writable && actions.cancel) {
    const reason = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'เหตุผลยกเลิก',
        placeholder: 'เหตุผลยกเลิก (บังคับ)',
      },
    });
    const button = element('button', {
      className: 'button is-danger is-compact',
      text: 'ยกเลิกใบแจ้งหนี้',
      attributes: { type: 'button' },
    });
    button.addEventListener('click', async () => {
      if (!reason.value.trim()) return message.showError('ใส่เหตุผลการยกเลิก');
      setBusy(button, true);
      const result = await dataService.rpc('cancel_invoice', {
        target_invoice_id: id,
        reason: reason.value,
      });
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    cancelCard = element('details', { className: 'card' }, [
      element('summary', { text: 'ยกเลิกใบแจ้งหนี้' }),
      reason,
      button,
    ]);
  }

  container.append(
    subHeader({
      title: invoice.document_number,
      eyebrow: `ใบแจ้งหนี้${type.label} · ${formatMoney(invoice.total_amount)} บาท`,
      backHref: '#/billing/tab/invoices',
      actions: [
        statusChip(state.label, state.tone),
        element('a', {
          className: 'button is-compact',
          text: 'พิมพ์',
          attributes: { href: `#/invoices/${id}/print` },
        }),
      ],
    }),
    pageBody([
      info,
      element('section', { className: 'card', style: { 'overflow-x': 'auto' } }, [
        invoiceTable(invoice, items, deductions),
      ]),
      writable && actions.receive
        ? receiptForm({ customerId: invoice.customer_id, invoices: [invoice], dataService })
        : null,
      receiptList,
      cancelCard,
      message.element,
      element('div', {
        className: 'muted',
        text: `สร้างโดย ${invoice.created_by_name ?? '-'} ${formatThaiDateTime(invoice.created_at)} · ใบแจ้งหนี้ไม่ใช่ใบกำกับภาษี`,
      }),
      // ชุด 27: แท็ก + ค้นหากลางรู้จักใบแจ้งหนี้
      createTagEditor({
        dataService,
        entityType: 'invoice',
        entityId: id,
        profile: context.sessionStore.getState().profile,
      }),
    ])
  );
}

const meta = (label, value) =>
  element('div', {}, [
    element('span', { className: 'muted', text: `${label}: ` }),
    element('strong', { text: value ?? '-' }),
  ]);

export async function renderInvoicePrintPage(container, { id }, context) {
  const { dataService } = context;
  const [{ invoice, errorMessage, items, deductions }, company] = await Promise.all([
    loadInvoice(dataService, id),
    loadCompanyProfile(dataService),
  ]);
  if (!invoice) {
    container.append(
      subHeader({ title: 'พิมพ์ใบแจ้งหนี้', backHref: '#/billing' }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบใบแจ้งหนี้')])
    );
    return;
  }
  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());
  const poRefs = [
    ...new Set(
      [invoice.customer_reference ?? invoice.customer_po_number]
        .concat(items.map((item) => item.customer_reference ?? item.customer_po_number))
        .filter(Boolean)
    ),
  ];
  container.append(
    subHeader({
      title: `พิมพ์ ${invoice.document_number}`,
      backHref: `#/invoices/${id}`,
      actions: [printButton],
    }),
    pageBody([
      element('article', { className: 'a4-document' }, [
        documentHeader(
          company,
          `ใบแจ้งหนี้${invoice.invoice_type === 'delivery' ? '' : ` (${INVOICE_TYPES[invoice.invoice_type].label})`}${invoice.status === 'cancelled' ? ' (ยกเลิก)' : ''}`,
          invoice.document_number
        ),
        element('div', { className: 'a4-meta' }, [
          meta('ลูกค้า', invoice.customer_legal_name),
          meta('วันที่', formatThaiShortDate(invoice.invoiced_on)),
          meta('ที่อยู่', invoice.customer_address),
          meta(
            'เงื่อนไขชำระ',
            invoice.credit_days ? `เครดิต ${invoice.credit_days} วัน` : 'ชำระทันที'
          ),
          meta(
            'เลขผู้เสียภาษี',
            [invoice.customer_tax_id, invoice.customer_branch_name].filter(Boolean).join(' · ') ||
              null
          ),
          meta('ครบกำหนดชำระ', formatThaiShortDate(invoice.due_date)),
          meta('อ้างอิง PO ลูกค้า', poRefs.join(', ') || null),
          meta('ใบส่งของ', invoice.delivery_note_numbers),
        ]),
        invoiceTable(invoice, items, deductions),
        element('div', { text: `(${bahtText(invoice.total_amount)})` }),
        invoice.notes ? element('div', { text: `หมายเหตุ: ${invoice.notes}` }) : null,
        element('div', { className: 'muted', text: 'เอกสารนี้ไม่ใช่ใบกำกับภาษี' }),
        signatureRow(['ผู้ออกใบแจ้งหนี้ / วันที่', 'ผู้รับใบแจ้งหนี้ / วันที่']),
        element('div', {
          className: 'muted',
          style: { 'font-size': '11px' },
          text: `เอกสารนี้สร้างจากระบบ ERP 2.0 · พิมพ์เมื่อ ${formatThaiDateTime(new Date())}`,
        }),
      ]),
    ])
  );
}
