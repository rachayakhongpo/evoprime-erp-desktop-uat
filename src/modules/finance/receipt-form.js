/**
 * ฟอร์ม "รับเงิน → ออกใบเสร็จ RC" (ใช้ที่หน้าใบแจ้งหนี้ และหน้าใบวางบิลที่รวมใบแจ้งหนี้)
 * ตารางที่ใช้: record_receipt()
 * กติกาสำคัญ:
 *  - ใบเสร็จ 1 ใบตัดได้หลายใบแจ้งหนี้ของลูกค้าเดียวกัน · กรอก "ยอดรับรวม" → ระบบตัดใบเก่าสุดก่อน (แก้รายใบได้)
 *  - ยอดต่อใบ (เงิน + หัก ณ ที่จ่าย) ไม่เกินคงเหลือ · มีหัก ณ ที่จ่ายต้องใส่หมายเหตุ
 *  - บันทึกวันที่ วิธีรับ ผู้ทำ เวลา อุปกรณ์ · ใบเสร็จไม่ใช่ใบกำกับภาษี
 */
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { formatMoney } from '../../shared/utils/thai-format.js';
import { PAYMENT_METHODS } from './billing-helpers.js';
import { allocateOldestFirst, readReceiptRows } from './invoice-helpers.js';

const moneyInput = (label, value = '') => {
  const input = element('input', {
    attributes: {
      type: 'number',
      inputmode: 'decimal',
      step: '0.01',
      min: '0',
      'aria-label': label,
      placeholder: label,
    },
  });
  input.value = value === '' ? '' : String(value);
  return input;
};

/**
 * @param {{ customerId: string, invoices: object[], dataService: object, title?: string }} options
 *   invoices = แถว v_invoices ที่ยังค้างรับ (มี outstanding_amount)
 */
export function receiptForm({ customerId, invoices, dataService, title = 'รับเงิน → ออกใบเสร็จ' }) {
  const message = createMessage();
  const receivedOn = element('input', {
    attributes: { type: 'date', 'aria-label': 'วันที่รับเงิน' },
  });
  receivedOn.value = new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
  const totalOutstanding = invoices.reduce(
    (sum, invoice) => sum + Number(invoice.outstanding_amount),
    0
  );
  const totalInput = moneyInput('ยอดรับรวม (บาท)', totalOutstanding.toFixed(2));
  const rows = invoices.map((invoice) => ({
    invoice,
    amountInput: moneyInput(
      `รับ ${invoice.document_number}`,
      Number(invoice.outstanding_amount).toFixed(2)
    ),
    withholdingInput: moneyInput(`หัก ณ ที่จ่าย ${invoice.document_number}`),
  }));
  // กรอกยอดรวม → ตัดใบเก่าสุดก่อน
  totalInput.addEventListener('input', () => {
    const allocations = allocateOldestFirst(Number(totalInput.value || 0), invoices);
    for (const row of rows) {
      const found = allocations.find((item) => item.invoice_id === row.invoice.id);
      row.amountInput.value = found ? found.amount.toFixed(2) : '';
    }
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
  const saveButton = element('button', {
    className: 'button is-teal is-large',
    text: 'บันทึกรับเงิน + ออกใบเสร็จ',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    message.clear();
    const parsed = readReceiptRows(
      rows.map((row) => ({
        invoice: row.invoice,
        amount: row.amountInput.value,
        withholding: row.withholdingInput.value,
      })),
      note.value
    );
    if (parsed.errorMessage) return message.showError(parsed.errorMessage);
    setBusy(saveButton, true);
    const result = await dataService.rpc('record_receipt', {
      target_customer_id: customerId,
      received_on: receivedOn.value,
      payment_method: method,
      allocations: parsed.allocations,
      note: note.value || null,
      device: navigator.userAgent,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.hash = `#/receipts/${result.data.id}`;
  });
  return element('section', { className: 'card form' }, [
    element('h2', { className: 'card-section-title', text: title }),
    element('div', { className: 'field-grid' }, [receivedOn, rows.length > 1 ? totalInput : null]),
    ...rows.map((row) =>
      element('div', { className: 'card-row', style: { gap: '8px', 'flex-wrap': 'wrap' } }, [
        element('div', { className: 'list-item-main' }, [
          element('span', { className: 'list-item-title', text: row.invoice.document_number }),
          element('span', {
            className: 'list-item-meta',
            text: `คงเหลือ ${formatMoney(row.invoice.outstanding_amount)} บาท`,
          }),
        ]),
        element('div', { className: 'field-grid' }, [row.amountInput, row.withholdingInput]),
      ])
    ),
    element('div', { className: 'chip-choices' }, methodButtons),
    note,
    saveButton,
    message.element,
  ]);
}
