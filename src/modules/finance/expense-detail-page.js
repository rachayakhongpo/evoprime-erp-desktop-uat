/**
 * ค่าใช้จ่าย — รายละเอียด · อนุมัติ · จ่าย Supplier หลายงวด · ยกเลิก
 * route: #/expenses/:id (ผู้บริหาร · การเงิน · ผู้จัดการโรงงาน — RLS: ผู้จัดการเห็นเฉพาะที่บันทึกเอง ไม่เห็นบิลซื้อจาก PO)
 * ตารางที่ใช้: v_expenses · v_expense_lines · v_expense_payments · attachments
 *              + decide_expense() · record_expense_payment() · void_expense_payment() · cancel_expense()
 * กติกาสำคัญ:
 *  - อนุมัติ/ไม่อนุมัติ: ผู้จัดการโรงงาน/ผู้บริหาร ไม่ใช่รายการของตัวเอง (บันทึกชื่อ เวลา อุปกรณ์) · ไม่อนุมัติต้องมีเหตุผล
 *  - จ่ายหลายงวด (ผู้บริหาร/การเงิน) รวมไม่เกินยอดจ่ายจริง · งวดผิด "ยกเลิกงวด" (เหตุผล ไม่ลบ)
 *    ตัวอย่าง: จ่ายจริง 51,895 · งวด 1 โอน 20,000 → จ่ายบางส่วน (ค้าง 31,895) · งวด 2 โอน 31,895 → จ่ายแล้ว
 *  - ยกเลิกได้เฉพาะยังไม่มีงวดจ่าย และยังไม่ส่งออก FlowAccount
 *  - ชุด 27 อนุมัติจ่าย (คนละขั้นกับ "อนุมัติค่าใช้จ่าย"): บันทึกจ่ายได้หลังอนุมัติจ่ายแล้วเท่านั้น
 *    หัวหน้าบัญชี = ไม่เกินวงเงิน (เช่น 50,000) และไม่ใช่บิลที่ตัวเองบันทึก · ผู้บริหาร = ทุกยอด · บันทึกชื่อ เวลา อุปกรณ์
 *    ผู้มีสิทธิ์อนุมัติที่กดบันทึกจ่ายเอง = อนุมัติจ่ายพร้อมกัน (ฐานข้อมูลบันทึกให้)
 */
import { createTagEditor } from '../../shared/ui/tag-editor.js';
import { loadAttachmentUrls } from '../../shared/api/attachments.js';
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { photoGallery } from '../../shared/ui/photo-input.js';
import {
  formatMoney,
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { dueText, PAYMENT_METHODS } from './billing-helpers.js';
import {
  canApprovePayment,
  isPaymentRejected,
  paymentPurposeText,
  needsPaymentApproval,
  PAYABLE_STATES,
  paymentApprovalText,
} from './expense-helpers.js';

const totalRow = (label, value, strong = false) =>
  element('tr', { style: strong ? { 'font-weight': '700' } : {} }, [
    element('td', { attributes: { colspan: '4' }, className: 'num', text: label }),
    element('td', { className: 'num', text: formatMoney(value) }),
  ]);

function lineTable(expense, lines) {
  return element('table', { className: 'a4-table' }, [
    element('thead', {}, [
      element('tr', {}, [
        element('th', { text: 'รายการ' }),
        element('th', { className: 'num', text: 'จำนวน' }),
        element('th', { className: 'num', text: 'ราคา/หน่วย' }),
        element('th', { text: 'ภาษี' }),
        element('th', { className: 'num', text: 'จำนวนเงิน' }),
      ]),
    ]),
    element('tbody', {}, [
      ...lines.map((line) =>
        element('tr', {}, [
          element('td', {
            text: [
              line.description,
              `${line.category_name} · ${line.account_code} ${line.account_name}`,
              line.withholding_form
                ? `หัก ${formatNumber(line.withholding_rate)}% ${line.withholding_form} · ${line.income_type}${line.income_type_description ? ` (${line.income_type_description})` : ''}`
                : null,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
          element('td', {
            className: 'num',
            text: `${formatNumber(line.quantity, 4)} ${line.unit ?? ''}`.trim(),
          }),
          element('td', {
            className: 'num',
            text: `${formatMoney(line.unit_price)}${Number(line.discount) ? ` (ลด ${formatMoney(line.discount)})` : ''}`,
          }),
          element('td', { text: line.vat_type }),
          element('td', { className: 'num', text: formatMoney(line.amount) }),
        ])
      ),
      totalRow('รวมก่อน VAT', expense.subtotal),
      totalRow('VAT', expense.vat_amount),
      totalRow('รวมทั้งสิ้น', expense.total_amount, true),
      Number(expense.withholding_amount)
        ? totalRow('หัก ณ ที่จ่าย', -expense.withholding_amount)
        : null,
      totalRow('ยอดจ่ายจริง', expense.net_payable, true),
    ]),
  ]);
}

export async function renderExpenseDetailPage(container, { id }, context) {
  const { dataService } = context;
  const { profile } = context.sessionStore.getState();
  const position = profile.positionCode;
  const reload = () => {
    container.replaceChildren();
    renderExpenseDetailPage(container, { id }, context);
  };
  const [expenseResult, lineResult, paymentResult, photos] = await Promise.all([
    dataService.getById('v_expenses', id),
    dataService.list('v_expense_lines', {
      filters: [['expense_id', 'eq', id]],
      order: [['line_number', true]],
    }),
    dataService.list('v_expense_payments', {
      filters: [['expense_id', 'eq', id]],
      order: [
        ['paid_on', true],
        ['created_at', true],
      ],
    }),
    loadAttachmentUrls(dataService, 'expense', [id]),
  ]);
  const expense = expenseResult.data;
  if (!expense) {
    container.append(
      subHeader({ title: 'ค่าใช้จ่าย', backHref: '#/expenses' }),
      pageBody([emptyState(expenseResult.errorMessage ?? 'ไม่พบรายการ (หรือไม่มีสิทธิ์ดู)')])
    );
    return;
  }
  const lines = lineResult.data ?? [];
  const payments = paymentResult.data ?? [];
  const activePayments = payments.filter((payment) => !payment.voided_at);
  const payer = canSeeBilling(position);
  const message = createMessage();
  const state =
    expense.status === 'partially_paid' && expense.payable_state === 'open'
      ? PAYABLE_STATES.partially_paid
      : PAYABLE_STATES[expense.payable_state];
  const unpaid = ['approved', 'partially_paid'].includes(expense.status);
  const waitingPaymentApproval = needsPaymentApproval(expense);
  const paymentRejected = isPaymentRejected(expense);
  const approver = canApprovePayment(position, expense, profile.id);
  const approvalText = payer ? paymentApprovalText(expense, formatThaiDateTime) : null;

  const info = element('section', { className: 'card' }, [
    element('div', {
      className: 'card-title',
      text: `${expense.supplier_name}${expense.flowaccount_contact_code ? ` (${expense.flowaccount_contact_code})` : ''}`,
    }),
    element('div', {
      className: 'card-subtitle',
      text: [
        `วันที่ ${formatThaiShortDate(expense.expense_date)}`,
        `เครดิต ${expense.credit_days} วัน`,
        `ครบกำหนด ${formatThaiShortDate(expense.due_date)}`,
        unpaid ? dueText(expense.days_until_due) : null,
      ]
        .filter(Boolean)
        .join(' · '),
    }),
    expense.source === 'purchase_order'
      ? element('a', {
          className: 'muted',
          text: `บิลซื้ออัตโนมัติจาก ${expense.purchase_order_number} · ใบรับของ ${expense.goods_receipt_number} →`,
          attributes: { href: `#/purchasing/orders/${expense.purchase_order_id}` },
        })
      : null,
    expense.description ? element('div', { text: expense.description }) : null,
    ['approved', 'partially_paid', 'paid'].includes(expense.status)
      ? element('div', {
          className: `callout ${expense.status === 'paid' ? 'tone-teal' : 'tone-gold'}`,
          text: `จ่ายแล้ว ${formatMoney(expense.paid_amount)} · ค้างจ่าย ${formatMoney(expense.outstanding_amount)} บาท`,
        })
      : null,
    expense.status === 'pending_approval'
      ? element('div', {
          className: 'callout tone-gold',
          text: 'ยอดเกินวงเงิน — รอผู้จัดการโรงงาน/ผู้บริหารอนุมัติก่อนจ่าย',
        })
      : null,
    approvalText
      ? element('div', {
          className: paymentRejected
            ? 'callout tone-red'
            : waitingPaymentApproval
              ? 'callout tone-gold'
              : 'muted',
          text: approvalText,
        })
      : null,
    expense.decided_at && expense.status !== 'cancelled'
      ? element('div', {
          className: 'muted',
          text: `${expense.status === 'rejected' ? 'ไม่อนุมัติ' : 'อนุมัติ'}โดย ${expense.decided_by_name ?? '-'} ${formatThaiDateTime(expense.decided_at)}${expense.decision_note ? ` · ${expense.decision_note}` : ''}`,
        })
      : null,
    expense.status === 'cancelled'
      ? element('div', { className: 'callout tone-red', text: `ยกเลิก: ${expense.cancel_reason}` })
      : null,
    expense.notes ? element('div', { text: `หมายเหตุ: ${expense.notes}` }) : null,
    expense.internal_note
      ? element('div', { className: 'muted', text: `โน้ตภายใน: ${expense.internal_note}` })
      : null,
    element('div', {
      className: 'muted',
      text: [
        `บันทึกโดย ${expense.created_by_name ?? 'ระบบ'} ${formatThaiDateTime(expense.created_at)}`,
        expense.exported_at
          ? `ส่ง FlowAccount แล้ว ${formatThaiDateTime(expense.exported_at)}`
          : null,
      ]
        .filter(Boolean)
        .join(' · '),
    }),
  ]);

  const tableCard = element('section', { className: 'card', style: { 'overflow-x': 'auto' } }, [
    lineTable(expense, lines),
  ]);
  const photoCard = element('section', { className: 'card' }, [
    element('h2', {
      className: 'card-section-title',
      text: `รูปใบเสร็จ/ใบกำกับ (${photos.length})`,
    }),
    photoGallery(photos) ??
      element('div', {
        className: 'muted',
        text: expense.source === 'purchase_order' ? 'บิลซื้อจาก PO — ดูรูปที่ใบรับของ' : 'ไม่มีรูป',
      }),
  ]);

  // ---------------- อนุมัติ ----------------
  let decisionCard = null;
  if (
    expense.status === 'pending_approval' &&
    canWrite(position, 'stock_manager_actions') &&
    expense.created_by !== profile.id
  ) {
    const note = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'เหตุผล',
        placeholder: 'หมายเหตุ (ไม่อนุมัติต้องใส่เหตุผล)',
      },
    });
    const decide = (approve) => async (event) => {
      if (!approve && !note.value.trim()) return message.showError('ไม่อนุมัติต้องใส่เหตุผล');
      setBusy(event.currentTarget, true);
      const result = await dataService.rpc('decide_expense', {
        target_expense_id: id,
        approve,
        note: note.value || null,
        device: navigator.userAgent,
      });
      if (!result.ok) {
        setBusy(event.currentTarget, false);
        return message.showError(result.errorMessage);
      }
      reload();
    };
    const approveButton = element('button', {
      className: 'button is-teal is-large',
      text: `อนุมัติ ${formatMoney(expense.total_amount)} บาท`,
      attributes: { type: 'button' },
    });
    approveButton.addEventListener('click', decide(true));
    const rejectButton = element('button', {
      className: 'button is-danger',
      text: 'ไม่อนุมัติ',
      attributes: { type: 'button' },
    });
    rejectButton.addEventListener('click', decide(false));
    decisionCard = element('section', { className: 'card' }, [
      element('h2', { className: 'card-section-title', text: 'อนุมัติค่าใช้จ่าย' }),
      note,
      approveButton,
      rejectButton,
    ]);
  }

  // ---------------- อนุมัติจ่าย (ชุด 27) ----------------
  let paymentApprovalCard = null;
  if (waitingPaymentApproval && approver) {
    const note = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'หมายเหตุอนุมัติจ่าย',
        placeholder: 'หมายเหตุ (ถ้ามี)',
      },
    });
    const approveButton = element('button', {
      className: 'button is-teal is-large',
      text: `อนุมัติจ่าย ${formatMoney(expense.net_payable)} บาท`,
      attributes: { type: 'button' },
    });
    approveButton.addEventListener('click', async () => {
      setBusy(approveButton, true);
      const result = await dataService.rpc('approve_expense_payment', {
        target_expense_id: id,
        note: note.value || null,
        device: navigator.userAgent,
      });
      setBusy(approveButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    // ไม่อนุมัติจ่าย: ใช้ช่องเดียวกันเป็นเหตุผล (บังคับ)
    const rejectButton = element('button', {
      className: 'button is-danger',
      text: 'ไม่อนุมัติจ่าย (ใส่เหตุผลในช่องด้านบน)',
      attributes: { type: 'button' },
    });
    rejectButton.addEventListener('click', async () => {
      message.clear();
      if (!note.value.trim()) {
        note.focus();
        return message.showError('ใส่เหตุผลที่ไม่อนุมัติจ่ายก่อน');
      }
      setBusy(rejectButton, true);
      const result = await dataService.rpc('reject_expense_payment', {
        target_expense_id: id,
        reason: note.value.trim(),
        device: navigator.userAgent,
      });
      setBusy(rejectButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    paymentApprovalCard = element('section', { className: 'card' }, [
      element('h2', { className: 'card-section-title', text: 'อนุมัติจ่าย' }),
      element('div', {
        className: 'card-subtitle',
        text: `จ่าย ${expense.supplier_name} · ${paymentPurposeText(expense)} · ${formatMoney(expense.net_payable)} บาท · ครบกำหนด ${formatThaiShortDate(expense.due_date)}`,
      }),
      element('div', {
        className: 'muted',
        text: 'ตรวจรูปใบกำกับ/ยอดก่อนอนุมัติ · ระบบบันทึกชื่อ เวลา และอุปกรณ์ของผู้อนุมัติ',
      }),
      note,
      approveButton,
      rejectButton,
    ]);
  }
  // ไม่อนุมัติจ่ายแล้ว → คนในบัญชีแก้บิล (แก้รายการ/แนบรูป) แล้วส่งใหม่ · ไม่จ่ายแล้ว = ยกเลิกบิลด้านล่าง
  if (paymentRejected && payer) {
    const resubmitNote = element('input', {
      attributes: {
        type: 'text',
        'aria-label': 'แก้อะไรไปบ้าง',
        placeholder: 'แก้อะไรไปบ้าง (ถ้ามี)',
      },
    });
    const resubmitButton = element('button', {
      className: 'button is-primary is-large',
      text: 'ส่งขออนุมัติจ่ายใหม่',
      attributes: { type: 'button' },
    });
    resubmitButton.addEventListener('click', async () => {
      setBusy(resubmitButton, true);
      const result = await dataService.rpc('resubmit_expense_payment', {
        target_expense_id: id,
        note: resubmitNote.value || null,
      });
      setBusy(resubmitButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    paymentApprovalCard = element('section', { className: 'card' }, [
      element('h2', { className: 'card-section-title', text: 'ไม่อนุมัติจ่าย — แก้แล้วส่งใหม่' }),
      element('div', {
        className: 'callout tone-red',
        text: `เหตุผล: ${expense.payment_rejection_reason ?? '-'}`,
      }),
      resubmitNote,
      resubmitButton,
    ]);
  }

  // ---------------- จ่ายเงิน ----------------
  // ยังไม่อนุมัติจ่าย → เฉพาะผู้มีสิทธิ์อนุมัติยอดนี้เห็นฟอร์มจ่าย (กดจ่าย = อนุมัติพร้อมกัน)
  let payCard = null;
  if (unpaid && payer && !paymentRejected && (!waitingPaymentApproval || approver)) {
    const paidOn = element('input', { attributes: { type: 'date', 'aria-label': 'วันที่จ่าย' } });
    paidOn.value = new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
    const amount = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: '0.01',
        min: '0',
        'aria-label': 'ยอดจ่าย',
      },
    });
    amount.value = String(expense.outstanding_amount);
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
        placeholder: 'หมายเหตุ เช่น เลขเช็ค/อ้างอิงโอน',
      },
    });
    const payButton = element('button', {
      className: 'button is-teal is-large',
      text: activePayments.length ? 'บันทึกจ่ายงวดถัดไป' : 'บันทึกจ่ายเงิน',
      attributes: { type: 'button' },
    });
    payButton.addEventListener('click', async () => {
      setBusy(payButton, true);
      const result = await dataService.rpc('record_expense_payment', {
        target_expense_id: id,
        paid_on: paidOn.value,
        amount: Number(amount.value),
        payment_method: method,
        note: note.value || null,
        device: navigator.userAgent,
      });
      setBusy(payButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    payCard = element('section', { className: 'card' }, [
      element('h2', { className: 'card-section-title', text: 'จ่าย Supplier (งวดนี้)' }),
      element('div', { className: 'field-grid' }, [paidOn, amount]),
      element('div', { className: 'chip-choices' }, methodButtons),
      note,
      payButton,
    ]);
  }

  // ---------------- ยกเลิก ----------------
  let cancelCard = null;
  if (
    ['pending_approval', 'approved'].includes(expense.status) &&
    !activePayments.length &&
    !expense.exported_at &&
    (payer || expense.created_by === profile.id)
  ) {
    const reason = element('input', {
      attributes: { type: 'text', 'aria-label': 'เหตุผลยกเลิก', placeholder: 'เหตุผลยกเลิก' },
    });
    const cancelButton = element('button', {
      className: 'button is-danger is-compact',
      text: 'ยกเลิกรายการนี้',
      attributes: { type: 'button' },
    });
    cancelButton.addEventListener('click', async () => {
      if (!reason.value.trim()) return message.showError('ใส่เหตุผลการยกเลิก');
      setBusy(cancelButton, true);
      const result = await dataService.rpc('cancel_expense', {
        target_expense_id: id,
        reason: reason.value,
      });
      setBusy(cancelButton, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    cancelCard = element('details', { className: 'card' }, [
      element('summary', { text: 'ยกเลิกรายการ (บันทึกผิด)' }),
      reason,
      cancelButton,
    ]);
  }

  container.append(
    subHeader({
      title: expense.document_number,
      eyebrow: `ค่าใช้จ่าย · ${formatMoney(expense.net_payable)} บาท`,
      backHref: '#/expenses',
      actions: [statusChip(state.label, state.tone)],
    }),
    pageBody([
      info,
      tableCard,
      paymentList(payments, expense, { dataService, message, reload, writable: payer }),
      decisionCard,
      paymentApprovalCard,
      payCard,
      photoCard,
      cancelCard,
      message.element,
      createTagEditor({
        dataService: context.dataService,
        entityType: 'expense',
        entityId: id,
        profile: context.sessionStore.getState().profile,
      }),
    ])
  );
}

/** รายการงวดจ่าย + ยกเลิกงวด (เหตุผล) */
function paymentList(payments, expense, { dataService, message, reload, writable }) {
  if (!payments.length) return null;
  return element('section', { className: 'card' }, [
    element('h2', {
      className: 'card-section-title',
      text: `งวดจ่าย (${payments.filter((payment) => !payment.voided_at).length})`,
    }),
    ...payments.map((payment, index) => {
      const voidButton =
        writable && !payment.voided_at && !['cancelled', 'rejected'].includes(expense.status)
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
        const result = await dataService.rpc('void_expense_payment', {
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
              text: `งวด ${index + 1} · ${formatThaiShortDate(payment.paid_on)} · ${formatMoney(payment.amount)} บาท`,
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
