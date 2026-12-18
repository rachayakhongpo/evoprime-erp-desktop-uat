import { roleMenuAllows } from '../../app/menu-groups.js';
/**
 * ใบเสนอราคา (QT) — รายการ · ผู้บริหาร/การเงิน (มีราคาขาย — ฐานข้อมูลบังคับ)
 * route: #/quotations · #/quotations/tab/:tab
 * แท็บ: ร่าง · ส่งแล้ว · ยืนยันแล้ว · หมดอายุ · ทั้งหมด · ปุ่ม "+ ใบเสนอราคา"
 */
import { editIcon } from '../../shared/ui/icon-actions.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { PRICE_APPROVAL_LABELS, QUOTATION_STATUSES, QUOTATION_TABS } from './quotation-helpers.js';

export function quotationCard(quotation, editable = false) {
  const status = QUOTATION_STATUSES[quotation.effective_status] ?? QUOTATION_STATUSES.draft;
  const approval = PRICE_APPROVAL_LABELS[quotation.price_approval_status];
  const detail = element(
    'a',
    { className: 'quotation-list-detail', attributes: { href: `#/quotations/${quotation.id}` } },
    [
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
              `ยืนราคาถึง ${formatThaiShortDate(quotation.valid_until)}`,
              quotation.customer_po_number ? `→ ${quotation.customer_po_number}` : null,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
        ]),
        quotation.price_approval_status === 'pending'
          ? statusChip('รอผู้บริหารอนุมัติ', 'gold')
          : statusChip(status.label, status.tone),
      ]),
      approval
        ? element('div', { className: 'quotation-approval-summary' }, [
            quotation.price_approval_status === 'pending'
              ? null
              : statusChip(approval.label, approval.tone),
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
    ]
  );
  return element(
    'article',
    {
      className:
        quotation.price_approval_status === 'pending'
          ? 'card list-item quotation-list-record quotation-list-pending'
          : 'card list-item quotation-list-record',
    },
    [
      detail,
      editable
        ? editIcon(`#/quotations/${quotation.id}/edit`, `แก้ไข ${quotation.document_number}`)
        : null,
    ]
  );
}

export async function renderQuotationListPage(container, { tab: tabParam }, context) {
  const result = await context.dataService.list('v_quotations', {
    order: [['created_at', false]],
    limit: 500,
  });
  const quotations = result.data ?? [];
  let tab = QUOTATION_TABS.some((item) => item.key === tabParam) ? tabParam : 'draft';
  const list = element('div', { className: 'list' });
  const buttons = QUOTATION_TABS.map(() =>
    element('button', { className: 'chip-choice', attributes: { type: 'button' } })
  );
  const forTab = (key) =>
    quotations.filter((quotation) =>
      key === 'pending'
        ? quotation.status === 'draft' && quotation.price_approval_status === 'pending'
        : quotation.effective_status === key
    );
  const profile = context.sessionStore.getState().profile;
  const position = profile.positionCode;
  const render = () => {
    buttons.forEach((button, index) => {
      const item = QUOTATION_TABS[index];
      const count = item.key === 'all' ? quotations.length : forTab(item.key).length;
      button.textContent = `${item.label} ${count}`;
      button.setAttribute('aria-pressed', String(item.key === tab));
    });
    const visible = tab === 'all' ? quotations : forTab(tab);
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
  };
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      tab = QUOTATION_TABS[index].key;
      window.history.replaceState(window.history.state, '', `#/quotations/tab/${tab}`);
      render();
    })
  );
  container.append(
    subHeader({
      title: 'ใบเสนอราคา',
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
    pageBody([
      list,
      element('div', {
        className: 'muted',
        text: 'สร้างลูกค้า → สร้างสินค้า → สร้างร่าง QT / PI → ส่งผู้บริหารอนุมัติ',
      }),
    ])
  );
  render();
}
