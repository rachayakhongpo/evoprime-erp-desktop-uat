import { attachQuotationSubmitters } from './quotation-submitter.js';
import { salesDocumentUpload, salesFileLink } from '../sales/sales-documents.js';
import { createField } from '../../shared/ui/form-helpers.js';
import { salesDocumentTitle } from './quotation-helpers.js';
/**
 * ใบเสนอราคา — รายละเอียด + ปุ่มตามสถานะ + พิมพ์ A4 · ผู้บริหาร/การเงิน (+ วางแผน: ร่างเท่านั้น)
 * route: #/quotations/:id · #/quotations/:id/print
 * ปุ่ม: แก้ (ร่าง) · ส่ง (ราคาต่ำกว่าราคาตกลง → ขออนุมัติ) · อนุมัติ/ไม่อนุมัติราคา (ผู้บริหาร)
 *       · ลูกค้ายืนยัน (→ PO ลูกค้าอัตโนมัติ · ผู้บริหารเลือกอัปเดตราคาตกลง ใช่/ไม่) · ยกเลิก (มีเหตุผล)
 *       · คัดลอกเป็นใบใหม่ (ใบหมดอายุ/ใบเดิม) · พิมพ์ A4
 * กติกาสำคัญ: ทุกปุ่มเรียกฟังก์ชันฐานข้อมูล (ตรวจสิทธิ์/สถานะซ้ำ) · บันทึกชื่อ เวลา อุปกรณ์
 *  - ชุด 26: รายการโหลดผ่าน quotation_item_lines() — วางแผนได้ราคาเป็นค่าว่าง (ฐานข้อมูลตัดให้) → ซ่อนช่องเงิน
 *    รายการที่ยังไม่มีราคา แสดง "รอใส่ราคา" · ส่งลูกค้าได้เมื่อมีราคาครบ (ฐานข้อมูลตรวจ)
 */
import { canSeeQuotationPrices } from './quotation-helpers.js';
import { documentHeader, loadCompanyProfile } from '../../shared/ui/document-header.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { POSITIONS } from '../../shared/constants/positions.js';
import { WRITE_PERMISSIONS } from '../../shared/constants/write-permissions.js';
import {
  formatMoney,
  formatNumber,
  formatThaiDateTime,
  formatDocumentDate,
} from '../../shared/utils/thai-format.js';
import {
  PRICE_APPROVAL_LABELS,
  QUOTATION_STATUSES,
  quotationActions,
} from './quotation-helpers.js';

function paymentDescription(quote) {
  const fields = [
    [quote.deposit_percent, 'มัดจำ', '%'],
    [quote.pre_delivery_percent, 'งวดก่อนส่ง', '%'],
    [quote.credit_days, 'เครดิตส่วนที่เหลือ', ' วัน'],
  ];
  return [
    ...fields
      .filter(([value]) => value !== null && value !== undefined)
      .map(([value, label, unit]) => `${label} ${value}${unit}`),
    quote.payment_terms,
  ]
    .filter(Boolean)
    .join('\n');
}

const approvalTime = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Asia/Bangkok',
  hourCycle: 'h23',
  hour: '2-digit',
  minute: '2-digit',
  second: '2-digit',
});
const deviceText = () => navigator.userAgent;

async function loadQuotation(dataService, id) {
  const [quotationResult, itemResult] = await Promise.all([
    dataService.getById('v_quotations', id),
    dataService.rpc('quotation_item_lines', { target_quotation_id: id }),
  ]);
  const [quotation] = await attachQuotationSubmitters(
    dataService,
    quotationResult.data ? [quotationResult.data] : []
  );
  return {
    quotation,
    items: itemResult.data ?? [],
    errorMessage: quotationResult.errorMessage ?? itemResult.errorMessage,
  };
}

function itemTable(items, { showAgreed, showPrices = true }) {
  const headers = showPrices
    ? ['รายการ', 'จำนวน', 'ราคา/หน่วย', 'ราคา/ซอง', 'จำนวนเงิน']
    : ['รายการ', 'จำนวน', 'กำหนดส่ง'];
  const money = (item, value) => (item.price_missing ? 'รอใส่ราคา' : value);
  return element('div', { style: { 'overflow-x': 'auto' } }, [
    element('table', { className: 'a4-table' }, [
      element('thead', {}, [
        element(
          'tr',
          {},
          headers.map((header, index) =>
            element('th', { className: index ? 'num' : '', text: header })
          )
        ),
      ]),
      element(
        'tbody',
        {},
        items.map((item) =>
          element('tr', {}, [
            element('td', {}, [
              element('div', { text: `${item.sku_code} ${item.sku_name}` }),
              item.notes
                ? element('div', { className: 'commercial-multiline', text: item.notes })
                : null,
              showPrices && item.requested_delivery_date
                ? element('div', {
                    className: 'muted',
                    text: `ส่ง ${formatDocumentDate(item.requested_delivery_date)}`,
                  })
                : null,
              showAgreed && item.needs_price_approval && !item.price_missing
                ? element('div', {
                    style: { color: 'var(--color-gold-dark)', 'font-size': '12px' },
                    text:
                      item.agreed_unit_price === null
                        ? 'ยังไม่มีราคาตกลง'
                        : `ต่ำกว่าราคาตกลง ${formatNumber(item.agreed_unit_price, 4)} บาท/ซอง`,
                  })
                : null,
            ]),
            element('td', {
              className: 'num',
              text: `${formatNumber(item.quantity, 0)} ${item.packaging_unit_name ?? ''} (${formatNumber(item.base_units, 0)} ซอง)`,
            }),
            ...(showPrices
              ? [
                  element('td', {
                    className: 'num',
                    text: money(item, formatMoney(item.unit_price_per_level)),
                  }),
                  element('td', {
                    className: 'num',
                    text: money(item, formatNumber(item.unit_price, 4)),
                  }),
                  element('td', {
                    className: 'num',
                    text: money(item, formatMoney(item.line_amount)),
                  }),
                ]
              : [
                  element('td', {
                    className: 'num',
                    text: item.requested_delivery_date
                      ? formatDocumentDate(item.requested_delivery_date)
                      : '-',
                  }),
                ]),
          ])
        )
      ),
    ]),
  ]);
}

function totalsBlock(quotation) {
  const line = (label, value, bold) =>
    element('div', { className: 'card-row' }, [
      element('span', { text: label }),
      element(bold ? 'strong' : 'span', { text: `${formatMoney(value)} บาท` }),
    ]);
  return element('div', { className: 'quotation-totals' }, [
    line('รวมก่อน VAT', quotation.subtotal),
    line(`VAT ${formatNumber(quotation.vat_percent)}%`, quotation.vat_amount),
    line('รวมทั้งสิ้น', quotation.total_amount, true),
  ]);
}

export async function renderQuotationDetailPage(container, { id }, context) {
  const { dataService } = context;
  const [{ quotation, items, errorMessage }, followupResult] = await Promise.all([
    loadQuotation(dataService, id),
    dataService.list('sales_document_followups', {
      filters: [['quotation_id', 'eq', id]],
      limit: 1,
    }),
  ]);
  const followup = followupResult.data?.[0];
  const revisions =
    quotation?.revision > 0
      ? ((await dataService.rpc('quotation_revision_index', { target_id: id })).data ?? [])
      : [];
  if (!quotation) {
    container.append(
      subHeader({ title: 'ใบเสนอราคา', backHref: '#/quotations' }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบใบเสนอราคา (หรือไม่มีสิทธิ์ดูราคาขาย)')])
    );
    return;
  }
  const { positionCode, realPositionCode } = context.sessionStore.getState().profile;
  const isExecutive = (realPositionCode ?? positionCode) === POSITIONS.EXECUTIVE;
  const ownExecutiveDraft =
    isExecutive &&
    quotation.created_by === context.sessionStore.getState().session?.user?.id &&
    Boolean(quotation.created_by) &&
    quotation.status === 'draft' &&
    quotation.price_approval_status === 'not_required';
  const showPrices = canSeeQuotationPrices(positionCode);
  const canManage = WRITE_PERMISSIONS.quotations_manage.includes(positionCode);
  const canDraft = WRITE_PERMISSIONS.quotations.includes(positionCode);
  const actions = quotationActions(quotation, { isExecutive, canManage, canDraft });
  const status = QUOTATION_STATUSES[quotation.effective_status] ?? QUOTATION_STATUSES.draft;
  const approval = PRICE_APPROVAL_LABELS[quotation.price_approval_status];
  const message = createMessage();
  const reload = () => {
    container.replaceChildren();
    renderQuotationDetailPage(container, { id }, context);
  };
  const run = async (button, rpcName, args) => {
    message.clear();
    setBusy(button, true);
    const result = await dataService.rpc(rpcName, args);
    setBusy(button, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  };
  const actionButton = (label, primary, handler) =>
    element('button', {
      className: primary ? 'button is-primary' : 'button',
      text: label,
      attributes: { type: 'button' },
      on: { click: (event) => handler(event.currentTarget) },
    });

  const submitForApproval = actions.submit && !ownExecutiveDraft;
  const hasMissingPrices = Number(quotation.missing_price_count) > 0;
  const buttons = [
    (submitForApproval || actions.send || ownExecutiveDraft) && !hasMissingPrices
      ? actionButton(
          submitForApproval ? 'ส่งผู้บริหารอนุมัติ' : 'บันทึกว่าเสนอลูกค้าแล้ว',
          true,
          (button) =>
            run(
              button,
              submitForApproval ? 'submit_quotation_for_approval' : 'send_quotation',
              submitForApproval
                ? { target_quotation_id: id }
                : { target_quotation_id: id, device: deviceText() }
            )
        )
      : null,
    actions.decidePrice
      ? actionButton('อนุมัติ', true, (button) =>
          run(button, 'decide_quotation_price', {
            target_quotation_id: id,
            approve: true,
            device: deviceText(),
          })
        )
      : null,
    actions.decidePrice
      ? actionButton('ไม่อนุมัติ', false, (button) => {
          const field = createField({ label: 'เหตุผลที่ไม่อนุมัติ' });
          const reason = element('textarea', {
            attributes: { required: true, 'aria-label': 'เหตุผลที่ไม่อนุมัติ' },
          });
          field.input.replaceWith(reason);
          const cancel = element('button', {
            className: 'button',
            text: 'ยกเลิก',
            attributes: { type: 'button' },
            on: { click: () => dialog.close() },
          });
          const save = element('button', {
            className: 'button is-primary',
            text: 'ยืนยันไม่อนุมัติ',
            attributes: { type: 'submit' },
          });
          const form = element('form', { className: 'form' }, [
            field.wrapper,
            element('div', { className: 'dashboard-task-alert-actions' }, [cancel, save]),
          ]);
          const dialog = element(
            'dialog',
            {
              className: 'card dashboard-task-alert',
              attributes: { 'aria-label': 'ระบุเหตุผลที่ไม่อนุมัติ' },
            },
            [element('h2', { text: 'ระบุเหตุผลที่ไม่อนุมัติ' }), form]
          );
          dialog.addEventListener(
            'close',
            () => {
              dialog.remove();
              button.focus();
            },
            { once: true }
          );
          form.addEventListener('submit', (event) => {
            event.preventDefault();
            const note = reason.value.trim();
            if (!note) return reason.focus();
            dialog.close();
            void run(button, 'decide_quotation_price', {
              target_quotation_id: id,
              approve: false,
              note,
              device: deviceText(),
            });
          });
          container.append(dialog);
          dialog.showModal();
        })
      : null,
    quotation.effective_status === 'expired' && actions.copy
      ? actionButton('คัดลอกเป็นใบใหม่', false, async (button) => {
          message.clear();
          setBusy(button, true);
          const result = await dataService.rpc('copy_quotation', { target_quotation_id: id });
          setBusy(button, false);
          if (!result.ok) return message.showError(result.errorMessage);
          window.location.hash = `#/quotations/${result.data.id}/edit`;
        })
      : null,
  ].filter(Boolean);

  if (actions.decidePrice) {
    return renderQuotationPrintPage(container, { id }, context, {
      loaded: { quotation, items, errorMessage },
      actions: buttons,
      message: message.element,
    });
  }

  const nextStep = hasMissingPrices
    ? 'ใส่ราคาให้ครบทุกรายการก่อนส่งผู้บริหารอนุมัติ'
    : {
        draft: {
          not_required: ownExecutiveDraft
            ? 'พิมพ์ใบเสนอราคาและส่งลูกค้าได้จากร่างของคุณ'
            : 'ตรวจข้อมูลและส่งผู้บริหารอนุมัติ',
          pending: actions.decidePrice
            ? 'ตรวจรายละเอียดและเลือกผลพิจารณา'
            : 'ส่งให้ผู้บริหารแล้ว ระบบจะแจ้งผลให้ผู้ส่งคำขอ',
          approved: 'ยังไม่เสนอลูกค้า · เปิดพรีวิวเพื่อส่งเอกสาร แล้วบันทึกว่าเสนอลูกค้าแล้ว',
          rejected: 'อ่านเหตุผลด้านล่าง แก้ไขร่าง แล้วส่งผู้บริหารอนุมัติอีกครั้ง',
        }[quotation.price_approval_status],
        sent: followup?.accepted_at
          ? 'ลูกค้าอนุมัติแล้ว · รอใบเสนอราคาที่ลูกค้าเซ็น'
          : 'รอลูกค้าตอบกลับ เมื่อได้รับใบเสนอราคาที่เซ็นแล้วให้แนบไฟล์เพื่อเปิด PO / SO',
        confirmed: followup?.signed_quote_path
          ? 'ได้รับใบเสนอราคาที่เซ็นแล้ว · ติดตามเอกสารที่หน้า PO ลูกค้า'
          : 'เปิด PO ลูกค้าเพื่อทำรายการต่อ',
        expired: 'คัดลอกเป็นใบใหม่เพื่อเสนออีกครั้ง',
        cancelled: 'เอกสารถูกยกเลิกแล้ว',
      }[quotation.effective_status ?? quotation.status];
  const canReply =
    followupResult.ok && actions.confirm && quotation.price_approval_status === 'approved';
  const revisionAction = canReply
    ? element('button', {
        className: 'button is-compact',
        text: 'ลูกค้าขอแก้ไข',
        attributes: { type: 'button' },
        on: {
          click: () => {
            const notes = element('textarea', {
              attributes: { required: true, maxlength: '3000', rows: '4' },
            });
            const submit = element('button', {
              className: 'button is-primary',
              text: 'บันทึกและเปิดร่าง',
              attributes: { type: 'submit' },
            });
            const close = element('button', {
              className: 'button',
              text: 'ปิด',
              attributes: { type: 'button' },
              on: { click: () => dialog.close() },
            });
            const status = createMessage();
            const form = element('form', { className: 'form' }, [
              element('label', { className: 'field' }, ['รายละเอียดที่ลูกค้าขอแก้ไข', notes]),
              status.element,
              element('div', { className: 'record-list-actions' }, [close, submit]),
            ]);
            const dialog = element(
              'dialog',
              {
                className: 'card customer-revision-dialog',
                attributes: { 'aria-label': 'คำขอแก้ไขจากลูกค้า' },
                on: {
                  close: () => {
                    dialog.remove();
                    revisionAction.focus();
                  },
                  cancel: (event) => {
                    if (submit.disabled) event.preventDefault();
                  },
                },
              },
              [element('h2', { text: 'คำขอแก้ไขจากลูกค้า' }), form]
            );
            form.addEventListener('submit', async (event) => {
              event.preventDefault();
              const detail = notes.value.trim();
              if (!detail) return status.showError('กรุณาระบุสิ่งที่ลูกค้าขอแก้ไข');
              setBusy(submit, true);
              close.disabled = true;
              const result = await dataService.rpc('record_quotation_customer_reply', {
                target_id: id,
                decision: 'revise',
                revision_text: detail,
              });
              if (result.ok) {
                dialog.close();
                reload();
                return;
              }
              close.disabled = false;
              setBusy(submit, false);
              status.showError(result.errorMessage);
            });
            container.append(dialog);
            dialog.showModal();
          },
        },
      })
    : null;
  const workflowGroup = (title, controls) =>
    controls.some(Boolean)
      ? element('div', { className: 'quotation-workflow-step' }, [
          element('h3', { text: title }),
          element('div', { className: 'quotation-step-controls' }, controls),
        ])
      : null;
  const nextActions = element('section', { className: 'card quotation-workflow-card' }, [
    element('h2', { className: 'card-section-title', text: 'ขั้นตอนเอกสาร' }),
    nextStep ? element('p', { className: 'muted', text: nextStep }) : null,
    followup?.revision_note
      ? element('p', {
          className: 'commercial-multiline',
          text: `ลูกค้าขอแก้ไข: ${followup.revision_note}`,
        })
      : null,
    message.element,
    !followupResult.ok
      ? element('p', { text: 'โหลดข้อมูลติดตามเอกสารไม่พร้อม กรุณาลองเปิดหน้านี้อีกครั้ง' })
      : null,
    element('div', { className: 'quotation-workflow-steps' }, [
      workflowGroup('ดำเนินการกับใบเสนอราคา', [
        quotation.price_approval_status === 'rejected' && actions.edit
          ? element('a', {
              className: 'button is-primary',
              text: 'แก้ร่างเพื่อส่งอนุมัติใหม่',
              attributes: { href: `#/quotations/${id}/edit` },
            })
          : null,
        ...buttons,
      ]),
      workflowGroup('ผลตอบกลับจากลูกค้า', [
        canReply
          ? salesDocumentUpload({
              context,
              targetId: id,
              kind: 'quotation',
              label: 'แนบใบเสนอราคาที่เซ็นและเปิด PO / SO',
              reload,
            })
          : null,
        revisionAction,
        followup?.signed_quote_path
          ? salesFileLink(context, followup.signed_quote_path, 'เปิดใบเสนอราคาที่ลูกค้าเซ็น')
          : null,
      ]),
      workflowGroup('ติดตาม PO / SO', [
        quotation.customer_po_id
          ? element('a', {
              className: 'button',
              text: `เปิด PO / SO ${quotation.customer_po_number ?? 'ลูกค้า'}`,
              attributes: { href: `#/customer-pos/${quotation.customer_po_id}/view` },
            })
          : null,
      ]),
    ]),
  ]);

  const meta = (label, value) =>
    value
      ? element('div', { className: 'card-row' }, [
          element('span', { className: 'muted', text: label }),
          element('span', { text: value }),
        ])
      : null;

  container.append(
    subHeader({
      title: quotation.document_number,
      eyebrow: salesDocumentTitle(quotation),
      backHref: '#/quotations',
      actions: actions.print
        ? [
            element('a', {
              className: 'button is-compact',
              text: 'พรีวิว / พิมพ์ A4',
              attributes: { href: `#/quotations/${id}/print` },
            }),
          ]
        : [],
    }),
    pageBody([
      quotation.revision > 0
        ? element('details', { className: 'card po-support' }, [
            element('summary', {
              text: `ใช้เลข ${quotation.document_number} อ้างอิง · ฉบับล่าสุด`,
            }),
            ...revisions.map((row) =>
              element('p', {
                text: `ฉบับก่อนหน้า ${row.document_number} · ${formatDocumentDate(row.saved_at)}`,
              })
            ),
          ])
        : null,
      element('div', { className: 'quotation-action-layout' }, [
        element('section', { className: 'card quotation-context-card' }, [
          element('div', { className: 'quotation-context-heading' }, [
            element('h2', { className: 'card-section-title', text: quotation.customer_name }),
            statusChip(
              quotation.effective_status === 'draft' && approval ? approval.label : status.label,
              quotation.effective_status === 'draft' && approval ? approval.tone : status.tone
            ),
          ]),
          element(
            'dl',
            { className: 'quotation-date-grid' },
            [
              ['วันที่เสนอ', formatDocumentDate(quotation.created_at ?? quotation.quoted_on)],
              ['ยืนราคาถึง', formatDocumentDate(quotation.valid_until)],
              [
                'กำหนดส่ง',
                quotation.requested_delivery_date
                  ? formatDocumentDate(quotation.requested_delivery_date)
                  : '—',
              ],
            ].map(([label, value]) =>
              element('div', {}, [element('dt', { text: label }), element('dd', { text: value })])
            )
          ),
          meta('ผู้ยื่นเสนอ', quotation.submitter_name ?? quotation.created_by_name ?? '—'),
          quotation.price_approval_status === 'rejected' && quotation.price_decision_note
            ? element('p', {
                className: 'quotation-rejection-reason',
                text: `เหตุผลที่ไม่อนุมัติ ${quotation.price_decision_note}`,
              })
            : null,
          quotation.price_decided_at
            ? element('div', { className: 'quotation-approval-stamp' }, [
                element('strong', {
                  text:
                    quotation.price_approval_status === 'approved' ? 'ผู้อนุมัติ' : 'ผู้พิจารณา',
                }),
                element('span', { text: quotation.price_decided_by_name ?? '—' }),
                element('time', {
                  text: `${formatDocumentDate(quotation.price_decided_at)} · ${approvalTime.format(new Date(quotation.price_decided_at))}`,
                  attributes: { datetime: quotation.price_decided_at },
                }),
              ])
            : null,
          showPrices ? commercialTerms(paymentDescription(quotation)) : null,
          quotation.notes ? meta('หมายเหตุ', quotation.notes) : null,
          meta('เหตุผลยกเลิก', quotation.cancel_reason),
        ]),
        nextActions,
      ]),
      element('section', { className: 'card' }, [
        itemTable(items, { showAgreed: true, showPrices }),
        showPrices ? totalsBlock(quotation) : null,
        Number(quotation.missing_price_count) > 0
          ? element('div', {
              className: 'callout tone-gold',
              text: showPrices
                ? `ยังไม่มีราคา ${quotation.missing_price_count} รายการ — เปิดรายการใบเสนอราคาแล้วกดดินสอเพื่อใส่ราคา`
                : 'การเงิน/ผู้บริหารจะใส่ราคาแล้วส่งลูกค้า',
            })
          : null,
      ]),
    ])
  );
}

/** พิมพ์ A4 (บันทึก PDF ส่งลูกค้า) — ไม่แสดงราคาตกลง/ป้ายอนุมัติภายใน */
export async function renderQuotationPrintPage(container, { id }, context, approvalView) {
  const { dataService } = context;
  const showPrices = canSeeQuotationPrices(context.sessionStore.getState().profile.positionCode);
  const [{ quotation, items, errorMessage }, company] = await Promise.all([
    approvalView?.loaded ?? loadQuotation(dataService, id),
    loadCompanyProfile(dataService),
  ]);
  if (!quotation) {
    container.append(
      subHeader({ title: 'พิมพ์ใบเสนอราคา', backHref: '#/quotations' }),
      pageBody([emptyState(errorMessage ?? 'ไม่พบใบเสนอราคา')])
    );
    return;
  }
  let signatureUrl;
  if (quotation.created_by) {
    const signature = await dataService.list('employee_quote_signatures', {
      filters: [['employee_id', 'eq', quotation.created_by]],
      limit: 1,
    });
    const path = signature.data?.[0]?.object_path;
    if (path) {
      const urls = await dataService.signedUrls('quote-signatures', [path], 300);
      signatureUrl = urls.data?.[0]?.signedUrl;
    }
  }
  const meta = (label, value) =>
    element('div', {}, [
      element('span', { className: 'muted', text: `${label}: ` }),
      element('strong', { className: 'commercial-multiline', text: value ?? '-' }),
    ]);
  const printButton = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์ / บันทึก PDF',
    attributes: { type: 'button' },
    on: { click: () => window.print() },
  });
  const draftMark =
    quotation.status === 'draft'
      ? ' (ร่าง)'
      : quotation.effective_status === 'expired'
        ? ' (หมดอายุ)'
        : '';
  container.append(
    subHeader({
      title: `พรีวิว ${quotation.document_number}`,
      backHref: approvalView ? '#/quotations/tab/pending' : `#/quotations/${id}`,
      actions: approvalView?.actions ?? [printButton],
    }),
    pageBody([
      approvalView
        ? element('div', { className: 'quotation-review-banner no-print' }, [
            statusChip('รอผู้บริหารอนุมัติ', 'gold'),
            element('span', { text: 'ตรวจรายละเอียดในพรีวิวก่อนเลือกผลอนุมัติ' }),
          ])
        : null,
      approvalView?.message ?? null,
      element('article', { className: 'a4-document quotation-paper' }, [
        documentHeader(
          { ...company, logoUrl: company.logoUrl ?? '/evo-prime-logo-v45.webp' },
          `${salesDocumentTitle(quotation)}${draftMark}`,
          quotation.document_number
        ),
        element('div', { className: 'a4-meta quotation-paper-meta' }, [
          element('div', { className: 'quotation-paper-column' }, [
            meta('ลูกค้า', quotation.customer_legal_name ?? quotation.customer_name),
            meta('ผู้ยื่นเสนอ', quotation.submitter_name ?? quotation.created_by_name ?? '—'),
            meta('ที่อยู่', quotation.customer_address),
            meta(
              'เลขผู้เสียภาษี',
              [
                quotation.customer_tax_id,
                quotation.customer_branch_name ? `(${quotation.customer_branch_name})` : null,
              ]
                .filter(Boolean)
                .join(' ') || null
            ),
            meta(
              'ผู้ติดต่อ',
              [quotation.customer_contact_name, quotation.customer_phone]
                .filter(Boolean)
                .join(' · ') || null
            ),
          ]),
          element('div', { className: 'quotation-paper-column' }, [
            meta('วันที่เสนอ', formatDocumentDate(quotation.created_at ?? quotation.quoted_on)),
            meta('ยืนราคาถึง', formatDocumentDate(quotation.valid_until)),
            meta(
              'กำหนดส่ง',
              quotation.requested_delivery_date
                ? formatDocumentDate(quotation.requested_delivery_date)
                : null
            ),
            showPrices ? meta('เงื่อนไขชำระ', paymentDescription(quotation)) : null,
          ]),
        ]),
        itemTable(items, { showAgreed: false, showPrices }),
        showPrices ? totalsBlock(quotation) : null,
        quotation.notes
          ? element('div', {
              className: 'commercial-multiline',
              text: `หมายเหตุ: ${quotation.notes}`,
            })
          : null,
        element('div', {
          className: 'muted',
          text: 'ราคาต่อซองก่อน VAT · เอกสารนี้ไม่ใช่ใบกำกับภาษี',
        }),
        element('div', { className: 'a4-sign' }, [
          signatureBlock('ผู้เสนอราคา', signatureUrl, quotation.created_at ?? quotation.quoted_on),
          signatureBlock('ลูกค้ายืนยันสั่งซื้อ'),
        ]),
        element('div', {
          className: 'muted',
          style: { 'font-size': '11px' },
          text: `เอกสารนี้สร้างจากระบบ ERP 2.0 · พิมพ์เมื่อ ${formatThaiDateTime(new Date())}`,
        }),
      ]),
    ])
  );
}

function commercialTerms(terms) {
  if (!terms) return null;
  return element('section', { className: 'commercial-terms' }, [
    element('strong', { text: 'เงื่อนไขการชำระเงิน' }),
    element('div', { className: 'commercial-multiline', text: terms }),
  ]);
}

function signatureBlock(label, imageUrl, createdAt) {
  return element('div', { className: 'a4-sign-box' }, [
    element('div', { className: 'a4-sign-image' }, [
      imageUrl
        ? element('img', { attributes: { src: imageUrl, alt: 'ลายเซ็นผู้เสนอราคา' } })
        : null,
    ]),
    element('div', { className: 'a4-sign-line' }),
    element('span', { text: label }),
    element('span', {
      className: 'signature-date',
      text: createdAt ? `วันที่ ${formatDocumentDate(createdAt)}` : 'วันที่ ____________________',
    }),
  ]);
}
