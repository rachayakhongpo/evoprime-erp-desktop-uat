/**
 * ส่วน "เงื่อนไขชำระ · ยอดค้าง · ใบแจ้งหนี้" ในหน้า PO ลูกค้า (ชุด 26)
 * ใช้ที่: #/customer-pos/:id
 * ตารางที่ใช้: v_customer_po_balances, v_invoices, v_deposit_holds
 *              + set_customer_po_payment_terms() · create_advance_invoice()
 * กติกาสำคัญ:
 *  - ผู้บริหาร/การเงิน: เห็นยอดเงิน แก้เงื่อนไข (ค่าเริ่มต้นดึงจากลูกค้าตอนสร้าง PO) ออกใบแจ้งหนี้มัดจำ/งวดก่อนส่ง
 *    ตัวอย่าง: PO 100,000 มัดจำ 30% → ใบแจ้งหนี้มัดจำ 30,000 + VAT 2,100 = 32,100
 *  - ตำแหน่งอื่น: เห็นแค่แถบ "มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต" (ไม่มีตัวเลขเงิน)
 *  - แก้ % ได้เมื่อยังไม่ออกใบแจ้งหนี้งวดนั้น (ฐานข้อมูลตรวจ)
 */
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { formatMoney } from '../../shared/utils/thai-format.js';
import { invoiceCard } from './billing-list-page.js';
import {
  DEPOSIT_STATES,
  depositHoldBanner,
  installmentAmounts,
  paymentTermsText,
  validatePaymentTerms,
} from './invoice-helpers.js';

const numberInput = (label, value, step = '1') => {
  const input = element('input', {
    attributes: { type: 'number', inputmode: 'decimal', min: '0', step, 'aria-label': label },
  });
  input.value = value ?? '';
  return element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    input,
  ]);
};

const row = (label, value, tone) =>
  element('div', { className: 'card-row' }, [
    element('span', { className: 'muted', text: label }),
    element('strong', { text: value, style: tone ? { color: tone } : {} }),
  ]);

/** แถบเตือนมัดจำ (ทุกตำแหน่งที่เห็น PO) — คืน null เมื่อไม่ติดมัดจำ */
export async function depositHoldCallout(dataService, filter) {
  const result = await dataService.list('v_deposit_holds', { filters: [filter], limit: 1 });
  const hold = (result.data ?? [])[0];
  return hold
    ? element('div', { className: 'callout tone-red', text: depositHoldBanner(hold) })
    : null;
}

export async function customerPoBillingSection(po, context, reload) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  if (!canSeeBilling(position))
    return depositHoldCallout(dataService, ['customer_po_id', 'eq', po.id]);
  const [balanceResult, invoiceResult] = await Promise.all([
    dataService.list('v_customer_po_balances', {
      filters: [['customer_po_id', 'eq', po.id]],
      limit: 1,
    }),
    dataService.list('v_invoices', {
      filters: [['customer_po_id', 'eq', po.id]],
      order: [['invoiced_on', true]],
    }),
  ]);
  const balance = (balanceResult.data ?? [])[0];
  if (!balance) return null;
  const writable = canWrite(position, 'billing') && po.status !== 'cancelled';
  const message = createMessage();
  const depositState = DEPOSIT_STATES[balance.deposit_state];

  // ฟอร์มแก้เงื่อนไขชำระ
  const depositField = numberInput('มัดจำตอนสั่ง (%)', balance.deposit_percent, '0.01');
  const preField = numberInput('งวดก่อนส่ง (%)', balance.pre_delivery_percent, '0.01');
  const creditField = numberInput('ส่วนที่เหลือ เครดิต (วัน)', balance.credit_days);
  const termsNote = element('input', {
    attributes: { type: 'text', 'aria-label': 'หมายเหตุเงื่อนไข', placeholder: 'หมายเหตุเงื่อนไข' },
  });
  termsNote.value = balance.terms_notes ?? '';
  const saveTerms = element('button', {
    className: 'button is-compact',
    text: 'บันทึกเงื่อนไขชำระ',
    attributes: { type: 'button' },
  });
  saveTerms.addEventListener('click', async () => {
    const [deposit, pre, credit] = [depositField, preField, creditField].map(
      (field) => field.querySelector('input').value
    );
    const error = validatePaymentTerms(deposit, pre, credit);
    if (error) return message.showError(error);
    setBusy(saveTerms, true);
    const result = await dataService.rpc('set_customer_po_payment_terms', {
      target_po_id: po.id,
      deposit_percent: Number(deposit),
      pre_delivery_percent: Number(pre),
      credit_days: Number(credit),
      notes: termsNote.value || null,
    });
    setBusy(saveTerms, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });

  // ปุ่มออกใบแจ้งหนี้งวดล่วงหน้า
  const advanceButton = (type, label, percent, existingId) => {
    if (!writable || Number(percent) <= 0 || existingId) return null;
    const preview = installmentAmounts(balance.order_subtotal ?? 0, percent);
    const button = element('button', {
      className: 'button is-primary is-compact',
      text: `ออกใบแจ้งหนี้${label} ${formatMoney(preview.total)} บาท`,
      attributes: { type: 'button' },
    });
    button.addEventListener('click', async () => {
      if (Number(balance.missing_price_count) > 0)
        return message.showError('ยังมีรายการใน PO ที่ไม่มีราคา — ใส่ราคาก่อน');
      if (
        !window.confirm(
          `ออกใบแจ้งหนี้${label} ${percent}% = ${formatMoney(preview.total)} บาท (รวม VAT 7%)?`
        )
      )
        return;
      setBusy(button, true);
      const result = await dataService.rpc('create_advance_invoice', {
        target_po_id: po.id,
        invoice_type: type,
      });
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      window.location.hash = `#/invoices/${result.data.id}`;
    });
    return button;
  };

  const invoices = invoiceResult.data ?? [];
  return element('section', { className: 'card' }, [
    element('div', { className: 'card-row' }, [
      element('h2', { className: 'card-section-title', text: 'เงื่อนไขชำระ / ยอดค้าง' }),
      depositState ? statusChip(depositState.label, depositState.tone) : null,
    ]),
    element('div', { className: 'card-subtitle', text: paymentTermsText(balance) }),
    balance.terms_notes ? element('div', { className: 'muted', text: balance.terms_notes }) : null,
    row(
      'มูลค่า PO (ก่อน VAT)',
      Number(balance.missing_price_count) > 0
        ? `ยังไม่มีราคา ${balance.missing_price_count} รายการ`
        : formatMoney(balance.order_subtotal)
    ),
    Number(balance.deposit_percent) > 0
      ? row(
          `มัดจำ ${Number(balance.deposit_percent)}%`,
          `${formatMoney(balance.deposit_amount)}${balance.deposit_invoice_number ? ` · ${balance.deposit_invoice_number}` : ''}`
        )
      : null,
    Number(balance.pre_delivery_percent) > 0
      ? row(
          `งวดก่อนส่ง ${Number(balance.pre_delivery_percent)}%`,
          `${formatMoney(balance.pre_delivery_amount)}${balance.pre_delivery_invoice_number ? ` · ${balance.pre_delivery_invoice_number}` : ''}`
        )
      : null,
    Number(balance.advance_invoiced) > 0
      ? row(
          'งวดล่วงหน้าหักแล้ว / ออกแล้ว',
          `${formatMoney(balance.advance_deducted)} / ${formatMoney(balance.advance_invoiced)}`
        )
      : null,
    row('ออกใบแจ้งหนี้แล้ว (รวม VAT)', formatMoney(balance.invoiced_total ?? 0)),
    row('รับเงินแล้ว', formatMoney(balance.received_total ?? 0), 'var(--color-teal)'),
    row(
      'ค้างรับ',
      formatMoney(balance.outstanding_total ?? 0),
      Number(balance.outstanding_total) > 0 ? 'var(--color-red)' : null
    ),
    row('ค่าสินค้ายังไม่ออกใบแจ้งหนี้ (ก่อน VAT)', formatMoney(balance.uninvoiced_amount ?? 0)),
    element('div', { className: 'chip-choices' }, [
      advanceButton('deposit', 'มัดจำ', balance.deposit_percent, balance.deposit_invoice_id),
      advanceButton(
        'pre_delivery',
        'งวดก่อนส่ง',
        balance.pre_delivery_percent,
        balance.pre_delivery_invoice_id
      ),
    ]),
    ...invoices.map((invoice) => invoiceCard(invoice)),
    writable
      ? element('details', {}, [
          element('summary', { text: 'แก้เงื่อนไขชำระของ PO นี้' }),
          element('div', { className: 'field-grid' }, [depositField, preField, creditField]),
          termsNote,
          saveTerms,
        ])
      : null,
    message.element,
  ]);
}
