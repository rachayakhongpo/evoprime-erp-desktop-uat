/**
 * ใบเสร็จรับเงิน RC — รายละเอียด + ยกเลิก (เหตุผล) + พิมพ์ A4
 * route: #/receipts/:id · #/receipts/:id/print (ผู้บริหาร + การเงิน)
 * ตารางที่ใช้: v_receipts, v_receipt_allocations, company_profile + void_receipt()
 * กติกาสำคัญ:
 *  - ใบเสร็จออกเมื่อรับเงินจริง · ไม่ใช่ใบกำกับภาษี
 *  - 1 ใบเสร็จตัดได้หลายใบแจ้งหนี้ เช่น IV-0001 10,700 + IV-0002 5,350 = รับ 16,050
 *  - ยกเลิกไม่ลบ: เก็บเหตุผล ผู้ทำ เวลา · ใบแจ้งหนี้กลับเป็นค้างรับ · เดือนที่ปิดแล้วยกเลิกไม่ได้ (ฐานข้อมูลตรวจ)
 *  - ชุด 27: PO ลูกค้าที่ปิดไปแล้ว (ส่งครบ + รับเงินครบ) เปิดกลับอัตโนมัติ + LINE กลุ่มผู้บริหาร · ติดแท็กได้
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
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { PAYMENT_METHODS } from './billing-helpers.js';
import { bahtText, INVOICE_TYPES } from './invoice-helpers.js';

async function loadReceipt(dataService, id) {
  const [receiptResult, allocationResult] = await Promise.all([
    dataService.getById('v_receipts', id),
    dataService.list('v_receipt_allocations', {
      filters: [['receipt_id', 'eq', id]],
      order: [['invoice_number', true]],
    }),
  ]);
  return {
    receipt: receiptResult.data,
    errorMessage: receiptResult.errorMessage,
    allocations: allocationResult.data ?? [],
  };
}

const methodLabel = (value) => PAYMENT_METHODS.find((item) => item.value === value)?.label ?? value;

function allocationTable(receipt, allocations) {
  const hasWithholding = Number(receipt.withholding_amount) > 0;
  return element('table', { className: 'a4-table' }, [
    element('thead', {}, [
      element('tr', {}, [
        element('th', { text: 'ลำดับ' }),
        element('th', { text: 'ใบแจ้งหนี้' }),
        element('th', { text: 'ลงวันที่' }),
        element('th', { className: 'num', text: 'ยอดใบแจ้งหนี้' }),
        hasWithholding ? element('th', { className: 'num', text: 'หัก ณ ที่จ่าย' }) : null,
        element('th', { className: 'num', text: 'รับชำระ' }),
      ]),
    ]),
    element('tbody', {}, [
      ...allocations.map((allocation, index) =>
        element('tr', {}, [
          element('td', { text: String(index + 1) }),
          element('td', {
            text: `${allocation.invoice_number}${allocation.invoice_type !== 'delivery' ? ` (${INVOICE_TYPES[allocation.invoice_type]?.label ?? ''})` : ''}`,
          }),
          element('td', { text: formatThaiShortDate(allocation.invoiced_on) }),
          element('td', { className: 'num', text: formatMoney(allocation.invoice_total_amount) }),
          hasWithholding
            ? element('td', { className: 'num', text: formatMoney(allocation.withholding_amount) })
            : null,
          element('td', { className: 'num', text: formatMoney(allocation.amount) }),
        ])
      ),
      element('tr', { style: { 'font-weight': '700' } }, [
        element('td', { attributes: { colspan: '4' }, className: 'num', text: 'รวมรับชำระ' }),
        hasWithholding
          ? element('td', { className: 'num', text: formatMoney(receipt.withholding_amount) })
          : null,
        element('td', { className: 'num', text: formatMoney(receipt.amount) }),
      ]),
    ]),
  ]);
}

export async function renderReceiptDetailPage(container, { id }, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const { receipt, errorMessage, allocations } = await loadReceipt(dataService, id);
  if (!receipt) {
    container.append(
      subHeader({ title: 'ใบเสร็จรับเงิน', backHref: '#/billing/tab/receipts' }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบใบเสร็จ (หรือไม่มีสิทธิ์ดู)')])
    );
    return;
  }
  const message = createMessage();
  let voidCard = null;
  if (!receipt.voided_at && canWrite(position, 'billing')) {
    const reason = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'เหตุผลยกเลิก',
        placeholder: 'เหตุผลยกเลิก (บังคับ)',
      },
    });
    const button = element('button', {
      className: 'button is-danger is-compact',
      text: 'ยกเลิกใบเสร็จ',
      attributes: { type: 'button' },
    });
    button.addEventListener('click', async () => {
      if (!reason.value.trim()) return message.showError('ใส่เหตุผลการยกเลิก');
      setBusy(button, true);
      const result = await dataService.rpc('void_receipt', {
        target_receipt_id: id,
        reason: reason.value,
      });
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      container.replaceChildren();
      renderReceiptDetailPage(container, { id }, context);
    });
    voidCard = element('details', { className: 'card' }, [
      element('summary', { text: 'ยกเลิกใบเสร็จ (ใบแจ้งหนี้จะกลับเป็นค้างรับ)' }),
      element('div', {
        className: 'muted',
        text: 'PO ลูกค้าที่ปิดไปแล้วจะเปิดกลับอัตโนมัติ และแจ้ง LINE กลุ่มผู้บริหาร',
      }),
      reason,
      button,
    ]);
  }
  container.append(
    subHeader({
      title: receipt.document_number,
      eyebrow: `ใบเสร็จรับเงิน · ${formatMoney(receipt.amount)} บาท`,
      backHref: '#/billing/tab/receipts',
      actions: [
        receipt.voided_at ? statusChip('ยกเลิก', 'red') : statusChip('รับแล้ว', 'teal'),
        element('a', {
          className: 'button is-compact',
          text: 'พิมพ์',
          attributes: { href: `#/receipts/${id}/print` },
        }),
      ],
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', { className: 'card-title', text: receipt.customer_name }),
        element('div', {
          className: 'card-subtitle',
          text: `รับ ${formatThaiShortDate(receipt.received_on)} · ${methodLabel(receipt.payment_method)}`,
        }),
        receipt.note ? element('div', { text: `หมายเหตุ: ${receipt.note}` }) : null,
        receipt.voided_at
          ? element('div', {
              className: 'callout tone-red',
              text: `ยกเลิกโดย ${receipt.voided_by_name ?? '-'} ${formatThaiDateTime(receipt.voided_at)} · ${receipt.void_reason}`,
            })
          : null,
      ]),
      element('section', { className: 'card', style: { 'overflow-x': 'auto' } }, [
        allocationTable(receipt, allocations),
        ...allocations.map((allocation) =>
          element('a', {
            className: 'muted',
            text: `เปิด ${allocation.invoice_number}`,
            attributes: { href: `#/invoices/${allocation.invoice_id}` },
            style: { 'margin-right': '12px' },
          })
        ),
      ]),
      voidCard,
      message.element,
      element('div', {
        className: 'muted',
        text: `บันทึกโดย ${receipt.recorded_by_name ?? '-'} ${formatThaiDateTime(receipt.created_at)} · ใบเสร็จนี้ไม่ใช่ใบกำกับภาษี`,
      }),
      createTagEditor({
        dataService,
        entityType: 'receipt',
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

export async function renderReceiptPrintPage(container, { id }, context) {
  const { dataService } = context;
  const [{ receipt, errorMessage, allocations }, company] = await Promise.all([
    loadReceipt(dataService, id),
    loadCompanyProfile(dataService),
  ]);
  if (!receipt) {
    container.append(
      subHeader({ title: 'พิมพ์ใบเสร็จ', backHref: '#/billing' }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบใบเสร็จ')])
    );
    return;
  }
  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());
  container.append(
    subHeader({
      title: `พิมพ์ ${receipt.document_number}`,
      backHref: `#/receipts/${id}`,
      actions: [printButton],
    }),
    pageBody([
      element('article', { className: 'a4-document' }, [
        documentHeader(
          company,
          `ใบเสร็จรับเงิน${receipt.voided_at ? ' (ยกเลิก)' : ''}`,
          receipt.document_number
        ),
        element('div', { className: 'a4-meta' }, [
          meta('ได้รับเงินจาก', receipt.customer_legal_name),
          meta('วันที่รับเงิน', formatThaiShortDate(receipt.received_on)),
          meta('ที่อยู่', receipt.customer_address),
          meta('ชำระโดย', methodLabel(receipt.payment_method)),
          meta(
            'เลขผู้เสียภาษี',
            [receipt.customer_tax_id, receipt.customer_branch_name].filter(Boolean).join(' · ') ||
              null
          ),
          meta('อ้างอิงใบแจ้งหนี้', receipt.invoice_numbers),
        ]),
        allocationTable(receipt, allocations),
        element('div', { text: `(${bahtText(receipt.amount)})` }),
        receipt.note ? element('div', { text: `หมายเหตุ: ${receipt.note}` }) : null,
        element('div', { className: 'muted', text: 'เอกสารนี้ไม่ใช่ใบกำกับภาษี' }),
        signatureRow(['ผู้รับเงิน / วันที่', 'ผู้จ่ายเงิน / วันที่']),
        element('div', {
          className: 'muted',
          style: { 'font-size': '11px' },
          text: `เอกสารนี้สร้างจากระบบ ERP 2.0 · พิมพ์เมื่อ ${formatThaiDateTime(new Date())}`,
        }),
      ]),
    ])
  );
}
