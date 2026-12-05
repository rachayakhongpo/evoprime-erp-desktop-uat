/**
 * รายการใบเบิก (คลัง: "จ่ายของตามใบเบิก" · ผลิต: ใบที่ส่งมอบแล้วรอรับ)
 * route: #/requisitions
 * ตารางที่ใช้: v_material_requisitions + create_due_requisitions() (สร้างใบเบิกอัตโนมัติของกิจกรรม "เบิก-ชั่ง" ที่ถึงกำหนดก่อนแสดง)
 * แท็บ: รอจ่าย · ส่งมอบแล้ว (รอผลิตรับ / รับไม่ตรง) · ทั้งหมด
 */
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { REQUISITION_STATUSES } from './requisition-helpers.js';

const TABS = [
  { key: 'open', label: 'รอจ่าย', statuses: ['requested', 'partially_delivered'] },
  { key: 'delivered', label: 'ส่งมอบแล้ว', statuses: ['delivered', 'disputed'] },
  { key: 'all', label: 'ทั้งหมด', statuses: null },
];

export function requisitionCard(requisition) {
  const status = REQUISITION_STATUSES[requisition.status];
  return element(
    'a',
    { className: 'card', attributes: { href: `#/requisitions/${requisition.id}` } },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${requisition.document_number}${requisition.requisition_type === 'supplementary' ? ' (เสริม)' : ''}`,
        }),
        statusChip(status.label, status.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          requisition.production_order_number,
          requisition.customer_name,
          requisition.sku_name,
          `${requisition.planned_batch_count} Batch`,
          `ส่งมอบแล้ว ${requisition.delivered_line_count ?? 0}/${requisition.line_count} รายการ`,
          formatThaiShortDate(requisition.created_at),
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

export async function renderRequisitionListPage(container, _params, context) {
  const { dataService } = context;
  // ทำซ้ำได้ ไม่สร้างซ้ำ — ล้มเงียบ ๆ ถ้ายังไม่ได้รันชุด 6
  await dataService.rpc('create_due_requisitions');
  const result = await dataService.list('v_material_requisitions', {
    order: [['created_at', false]],
    limit: 200,
  });
  const requisitions = result.data ?? [];
  let tab = 'open';
  const tabButtons = TABS.map((item) =>
    element('button', { text: item.label, attributes: { type: 'button' } })
  );
  const list = element('div', { className: 'list' });
  const render = () => {
    tabButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(TABS[index].key === tab))
    );
    const statuses = TABS.find((item) => item.key === tab).statuses;
    const visible = requisitions.filter((row) => !statuses || statuses.includes(row.status));
    replaceChildren(
      list,
      visible.length
        ? visible.map(requisitionCard)
        : [emptyState(result.ok ? 'ไม่มีใบเบิกในกลุ่มนี้' : result.errorMessage)]
    );
  };
  tabButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      tab = TABS[index].key;
      render();
    })
  );
  const waiting = requisitions.filter((row) =>
    ['requested', 'partially_delivered'].includes(row.status)
  ).length;
  container.append(
    subHeader({
      title: 'จ่ายของตามใบเบิก',
      eyebrow: `${waiting} ใบรอจ่าย`,
      backHref: '#/',
      below: [element('div', { className: 'segmented' }, tabButtons)],
    }),
    pageBody([list])
  );
  render();
}
