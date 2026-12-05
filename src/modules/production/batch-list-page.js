/**
 * งานผลิต — Batch ที่ยังไม่ปิด (ฝ่ายผลิต ผู้จัดการ วางแผน QC)
 * route: #/production
 * ตารางที่ใช้: v_production_batches
 * แท็บ: กำลังทำ (ชั่ง/ผสม/บรรจุ) · รอเริ่ม · รอปิด Batch
 */
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber } from '../../shared/utils/thai-format.js';
import {
  BATCH_STATUSES,
  batchTitle,
  STEP_LABELS,
  STEP_ORDER,
  stepStatusOf,
} from './production-helpers.js';

const TABS = [
  { key: 'active', label: 'กำลังทำ', statuses: ['weighing', 'mixing', 'filling'] },
  { key: 'waiting', label: 'รอเริ่ม', statuses: ['waiting'] },
  { key: 'close', label: 'รอปิด', statuses: ['awaiting_close'] },
];

/** การ์ด Batch ตัวอย่าง: "B-2026-0004-2 / 3 · ห้อง L1" · "ชั่ง QC ผ่าน · ผสม กำลังทำ · บรรจุ รอ" */
export function batchCard(batch) {
  const status = BATCH_STATUSES[batch.status];
  return element(
    'a',
    {
      className: 'card is-accent',
      style: { '--card-accent': 'var(--color-purple)' },
      attributes: { href: `#/batches/${batch.id}` },
    },
    [
      element('div', { className: 'card-row' }, [
        element('div', { className: 'card-title', text: batchTitle(batch) }),
        statusChip(status.label, status.tone),
      ]),
      element('div', {
        className: 'card-subtitle',
        text: [
          batch.production_order_number,
          batch.sku_name,
          STEP_ORDER.map(
            (type) =>
              `${STEP_LABELS[type]} ${stepStatusOf({ step_type: type, status: batch[`${type}_status`] })?.label ?? '-'}`
          ).join(' · '),
          batch.filled_units ? `บรรจุแล้ว ${formatNumber(batch.filled_units, 0)}` : null,
          batch.open_issue_count ? `ปัญหาค้าง ${batch.open_issue_count}` : null,
        ]
          .filter(Boolean)
          .join(' · '),
      }),
    ]
  );
}

export async function renderBatchListPage(container, _params, context) {
  const result = await context.dataService.list('v_production_batches', {
    filters: [['status', 'not.in', '(closed,cancelled)']],
    order: [['created_at', true]],
  });
  const batches = result.data ?? [];
  let tab = 'active';
  const buttons = TABS.map((item) =>
    element('button', { text: item.label, attributes: { type: 'button' } })
  );
  const list = element('div', { className: 'list' });
  const render = () => {
    buttons.forEach((button, index) => {
      const count = batches.filter((batch) => TABS[index].statuses.includes(batch.status)).length;
      button.textContent = `${TABS[index].label} ${count}`;
      button.setAttribute('aria-pressed', String(TABS[index].key === tab));
    });
    const visible = batches.filter((batch) =>
      TABS.find((item) => item.key === tab).statuses.includes(batch.status)
    );
    replaceChildren(
      list,
      visible.length
        ? visible.map(batchCard)
        : [emptyState(result.ok ? 'ไม่มี Batch ในกลุ่มนี้' : result.errorMessage)]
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
      title: 'งานผลิต',
      eyebrow: 'ชั่ง → ผสม → บรรจุ',
      backHref: '#/',
      below: [element('div', { className: 'segmented' }, buttons)],
    }),
    pageBody([
      list,
      element('div', {
        className: 'muted',
        text: 'สร้าง Batch ได้จากหน้าใบสั่งผลิต (ส่วน "Batch การผลิต")',
      }),
    ])
  );
  render();
}
