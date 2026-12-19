import { attachQuotationSubmitters } from './quotation-submitter.js';
import { createListPagination, listAllRows } from '../../shared/ui/list-pagination.js';
import { searchTerms } from '../../shared/ui/page-search.js';
import { roleMenuAllows } from '../../app/menu-groups.js';
/**
 * ใบเสนอราคา (QT) — รายการ · ผู้บริหาร/การเงิน (มีราคาขาย — ฐานข้อมูลบังคับ)
 * route: #/quotations · #/quotations/tab/:tab
 * แท็บ: ร่าง · ส่งแล้ว · ยืนยันแล้ว · หมดอายุ · ทั้งหมด · ปุ่ม "+ ใบเสนอราคา"
 */
import { disabledEditIcon, editIcon, viewIcon } from '../../shared/ui/icon-actions.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatDocumentDate } from '../../shared/utils/thai-format.js';
import { PRICE_APPROVAL_LABELS, QUOTATION_STATUSES, QUOTATION_TABS } from './quotation-helpers.js';

export function quotationCard(quotation, editable = false) {
  const status = QUOTATION_STATUSES[quotation.effective_status] ?? QUOTATION_STATUSES.draft;
  const approval = PRICE_APPROVAL_LABELS[quotation.price_approval_status];
  const displayStatus = quotation.effective_status === 'draft' && approval ? approval : status;
  const detail = element('div', { className: 'quotation-list-detail' }, [
    element('div', { className: 'card-row' }, [
      element('div', { className: 'list-item-main' }, [
        element('span', {
          className: 'list-item-title',
          text: `${quotation.document_number} · ${quotation.customer_name}`,
        }),
        element('span', {
          className: 'list-item-meta',
          text: [
            // วางแผนได้ยอดเงินเป็นค่าว่าง (ชุด 26) → แสดงจำนวนรายการแทน
            quotation.total_amount === null || quotation.total_amount === undefined
              ? `${quotation.item_count ?? 0} รายการ`
              : `${formatMoney(quotation.total_amount)} บาท (รวม VAT)`,
            Number(quotation.missing_price_count) > 0
              ? `รอใส่ราคา ${quotation.missing_price_count}`
              : null,
            `ผู้ยื่นเสนอ ${quotation.submitter_name ?? quotation.created_by_name ?? '—'}`,
            `ยืนราคาถึง ${formatDocumentDate(quotation.valid_until)}`,
            quotation.customer_po_number ? `→ ${quotation.customer_po_number}` : null,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
      ]),
    ]),
    approval
      ? element('div', { className: 'quotation-approval-summary' }, [
          quotation.price_approval_status === 'approved' && quotation.price_decided_by_name
            ? element('span', { text: `อนุมัติโดย ${quotation.price_decided_by_name}` })
            : null,
          quotation.price_approval_status === 'rejected' && quotation.price_decision_note
            ? element('span', {
                className: 'quotation-rejection-reason',
                text: `เหตุผลที่ไม่อนุมัติ ${quotation.price_decision_note}`,
              })
            : null,
        ])
      : null,
  ]);
  return element(
    'article',
    {
      className:
        quotation.price_approval_status === 'pending'
          ? 'card list-item quotation-list-record document-list-record quotation-list-pending'
          : 'card list-item quotation-list-record document-list-record',
    },
    [
      detail,
      element('div', { className: 'document-list-status' }, [
        statusChip(displayStatus.label, displayStatus.tone),
      ]),
      element('div', { className: 'record-list-actions' }, [
        viewIcon(`#/quotations/${quotation.id}`, `ดูใบเสนอราคา ${quotation.document_number}`),
        editable
          ? editIcon(`#/quotations/${quotation.id}/edit`, `แก้ไข ${quotation.document_number}`)
          : disabledEditIcon(`แก้ไข ${quotation.document_number} ไม่ได้`),
      ]),
    ]
  );
}

export async function renderQuotationListPage(container, { tab: tabParam }, context) {
  const result = await listAllRows(context.dataService, 'v_quotations', {
    order: [
      ['created_at', false],
      ['id', false],
    ],
  });
  const quotations = await attachQuotationSubmitters(context.dataService, result.data ?? []);
  let tab = QUOTATION_TABS.some((item) => item.key === tabParam) ? tabParam : 'all';
  const list = element('div', { className: 'list' });
  const buttons = QUOTATION_TABS.map(() =>
    element('button', { className: 'chip-choice', attributes: { type: 'button' } })
  );
  const search = element('input', {
    attributes: {
      type: 'search',
      placeholder: 'ค้นหาเลข QT ลูกค้า หรือผู้ยื่นเสนอ',
      'aria-label': 'ค้นหาใบเสนอราคา',
    },
  });
  const statusKey = (quote) => {
    if (quote.effective_status === 'draft') {
      return (
        { pending: 'pending', approved: 'ready', rejected: 'rejected' }[
          quote.price_approval_status
        ] ?? 'draft'
      );
    }
    return quote.effective_status;
  };
  const forTab = (key, rows) =>
    key === 'all' ? rows : rows.filter((quote) => statusKey(quote) === key);
  const profile = context.sessionStore.getState().profile;
  const position = profile.positionCode;
  const pagination = createListPagination(render);
  function render() {
    const terms = searchTerms(search.value);
    const matching = quotations.filter((quote) => {
      const text = searchTerms(
        [quote.document_number, quote.customer_name, quote.customer_po_number, quote.submitter_name]
          .filter(Boolean)
          .join(' ')
      ).join(' ');
      return terms.every((term) => text.includes(term));
    });
    buttons.forEach((button, index) => {
      const item = QUOTATION_TABS[index];
      const count = forTab(item.key, matching).length;
      button.textContent = `${item.label} ${count}`;
      button.setAttribute('aria-pressed', String(item.key === tab));
    });
    const visible = pagination.slice(forTab(tab, matching));
    replaceChildren(
      list,
      visible.length
        ? visible.map((row) =>
            quotationCard(
              row,
              canWrite(position, 'quotations') &&
                roleMenuAllows(profile, '/quotations', 'edit') &&
                row.status === 'draft' &&
                row.price_approval_status !== 'pending'
            )
          )
        : [emptyState(result.ok ? 'ไม่มีเอกสารในกลุ่มนี้' : result.errorMessage)]
    );
  }
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      tab = QUOTATION_TABS[index].key;
      pagination.reset();
      window.history.replaceState(window.history.state, '', `#/quotations/tab/${tab}`);
      render();
    })
  );
  search.addEventListener('input', () => {
    pagination.reset();
    render();
  });
  container.append(
    subHeader({
      title: 'ใบเสนอราคา',
      search,
      eyebrow: 'งานขาย',
      backHref: '#/settings',
      // พนักงานบัญชี (ชุด 27) ดูได้อย่างเดียว → ไม่มีปุ่มทำใบใหม่
      actions:
        canWrite(position, 'quotations') && roleMenuAllows(profile, '/quotations', 'add')
          ? [
              element('a', {
                className: 'button is-primary is-compact',
                text: '+ สร้างใบเสนอราคา',
                attributes: { href: '#/quotations/new' },
              }),
            ].filter(Boolean)
          : [],
      below: [element('div', { className: 'chip-scroll segmented' }, buttons)],
    }),
    pageBody([list, pagination.footer])
  );
  render();
}
