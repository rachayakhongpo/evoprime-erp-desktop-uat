/**
 * ใบเสนอราคา (QT) — รายการ · ผู้บริหาร/การเงิน (มีราคาขาย — ฐานข้อมูลบังคับ)
 * route: #/quotations · #/quotations/tab/:tab
 * แท็บ: ร่าง · ส่งแล้ว · ยืนยันแล้ว · หมดอายุ · ทั้งหมด · ปุ่ม "+ ใบเสนอราคา"
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { PRICE_APPROVAL_LABELS, QUOTATION_STATUSES, QUOTATION_TABS } from './quotation-helpers.js';

export function quotationCard(quotation) {
  const status = QUOTATION_STATUSES[quotation.effective_status] ?? QUOTATION_STATUSES.draft;
  const approval = PRICE_APPROVAL_LABELS[quotation.price_approval_status];
  return element(
    'a',
    { className: 'card list-item', attributes: { href: `#/quotations/${quotation.id}` } },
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
        statusChip(status.label, status.tone),
      ]),
      approval && quotation.status === 'draft' ? statusChip(approval.label, approval.tone) : null,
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
  const render = () => {
    buttons.forEach((button, index) => {
      const item = QUOTATION_TABS[index];
      const count =
        item.key === 'all'
          ? quotations.length
          : quotations.filter((quotation) => quotation.effective_status === item.key).length;
      button.textContent = `${item.label} ${count}`;
      button.setAttribute('aria-pressed', String(item.key === tab));
    });
    const visible =
      tab === 'all'
        ? quotations
        : quotations.filter((quotation) => quotation.effective_status === tab);
    replaceChildren(
      list,
      visible.length
        ? visible.map(quotationCard)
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
      title: 'ใบเสนอราคา / Pro Forma Invoice',
      eyebrow: 'บัญชีโรงงาน',
      backHref: '#/settings',
      // พนักงานบัญชี (ชุด 27) ดูได้อย่างเดียว → ไม่มีปุ่มทำใบใหม่
      actions: canWrite(context.sessionStore.getState().profile.positionCode, 'quotations')
        ? [
            element('a', {
              className: 'button is-primary is-compact',
              text: '+ สร้าง QT / PI',
              attributes: { href: '#/quotations/new' },
            }),
          ]
        : [],
      below: [element('div', { className: 'chip-scroll segmented' }, buttons)],
    }),
    pageBody([
      list,
      element('div', {
        className: 'muted',
        text: 'ร่าง → ส่ง (ราคาต่ำกว่าราคาตกลงต้องให้ผู้บริหารอนุมัติ) → ลูกค้ายืนยัน = สร้าง PO ลูกค้าให้อัตโนมัติ · เลยวันยืนราคา = หมดอายุ',
      }),
    ])
  );
  render();
}
