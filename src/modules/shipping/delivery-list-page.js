/**
 * ใบส่งของ (mockup 09 ส่วนล่าง)
 * route: #/shipping
 * แท็บ: รออนุมัติ · รอออกรถ · กำลังส่ง · ถึงแล้ว · ยกเลิก
 * ตารางที่ใช้: v_delivery_notes
 * กติกาสำคัญ: ไม่มีราคา (ฝ่ายแพ็ค/ส่งเห็นเฉพาะ SKU ลูกค้า จำนวน) · อนุมัติปล่อย = ผู้จัดการ/ผู้บริหาร (ไม่ใช่ใบของตัวเอง)
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import {
  formatNumber,
  formatThaiDateTime,
  formatThaiShortDate,
} from '../../shared/utils/thai-format.js';
import { DELIVERY_STATUSES } from './shipping-helpers.js';

const TABS = [
  { key: 'pending_release', label: 'รออนุมัติ' },
  { key: 'released', label: 'รอออกรถ' },
  { key: 'in_transit', label: 'กำลังส่ง' },
  { key: 'delivered', label: 'ถึงแล้ว' },
  { key: 'cancelled', label: 'ยกเลิก' },
];

/** การ์ดใบส่งของ ตัวอย่าง: "DN-2026-0012 · FitLife" · "45,000 ซอง · Kerry · 20 พ.ย. · ปทุมธานี" */
export function deliveryCard(note) {
  const status = DELIVERY_STATUSES[note.status];
  return element(
    'a',
    {
      className: 'card is-accent',
      style: {
        '--card-accent':
          note.status === 'pending_release' ? 'var(--color-gold)' : 'var(--color-teal)',
      },
      attributes: { href: `#/shipping/${note.id}` },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', {
          className: 'card-title',
          text: `${note.document_number} · ${note.customer_name}`,
        }),
        statusChip(status.label, status.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          `${formatNumber(note.total_base_units, 0)} หน่วย (${note.item_count} Lot)`,
          note.customer_reference ?? note.customer_po_number,
          note.carrier,
          note.planned_ship_date ? `ส่ง ${formatThaiShortDate(note.planned_ship_date)}` : null,
          note.dispatched_at ? `ออกรถ ${formatThaiDateTime(note.dispatched_at)}` : null,
          note.driver_name ? `คนขับ ${note.driver_name}` : null,
          note.destination,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

export async function renderDeliveryListPage(container, { tab: initialTab }, context) {
  const position = context.sessionStore.getState().profile.positionCode;
  const result = await context.dataService.list('v_delivery_notes', {
    order: [['created_at', false]],
    limit: 200,
  });
  const notes = result.data ?? [];
  let tab = TABS.some((item) => item.key === initialTab)
    ? initialTab
    : (TABS.find((item) => notes.some((note) => note.status === item.key))?.key ??
      'pending_release');
  const buttons = TABS.map((item) =>
    element('button', { text: item.label, attributes: { type: 'button' } })
  );
  const list = element('div', { className: 'list' });
  const render = () => {
    buttons.forEach((button, index) => {
      const count = notes.filter((note) => note.status === TABS[index].key).length;
      button.textContent = `${TABS[index].label} ${count}`;
      button.setAttribute('aria-pressed', String(TABS[index].key === tab));
    });
    const visible = notes.filter((note) => note.status === tab);
    replaceChildren(
      list,
      visible.length
        ? visible.map(deliveryCard)
        : [emptyState(result.ok ? 'ไม่มีใบส่งของในกลุ่มนี้' : result.errorMessage)]
    );
  };
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      tab = TABS[index].key;
      render();
    })
  );
  container.append(
    subHeader({
      title: 'ใบส่งของ',
      eyebrow: 'แพ็ค / จัดส่ง',
      backHref: '#/',
      actions: [
        element('a', {
          className: 'button is-compact',
          text: 'แพ็ค',
          attributes: { href: '#/packing' },
        }),
      ],
      below: [element('div', { className: 'chip-scroll segmented' }, buttons)],
    }),
    pageBody([
      canWrite(position, 'delivery_notes')
        ? element('a', {
            className: 'button is-primary',
            text: '+ ทำใบส่งของ',
            attributes: { href: '#/shipping/new' },
          })
        : null,
      list,
    ])
  );
  render();
}
