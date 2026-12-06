/**
 * งานพัฒนาสูตร R&D — รายการ · เห็นเฉพาะ R&D/ผู้บริหาร (ความลับสูงสุด — ฐานข้อมูลบังคับ)
 * route: #/rd · #/rd/tab/:tab
 * แท็บ: กำลังดำเนินการ · ขอพัฒนา · ส่งตัวอย่าง · ลูกค้าอนุมัติ · ปิด · ทั้งหมด · ปุ่ม "+ งาน R&D"
 */
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { projectsForTab, RD_STATUSES, RD_TABS } from './rd-helpers.js';

export function rdProjectCard(project) {
  const status = RD_STATUSES[project.status] ?? RD_STATUSES.requested;
  return element('a', { className: 'card list-item', attributes: { href: `#/rd/${project.id}` } }, [
    element('div', { className: 'card-row' }, [
      element('div', { className: 'list-item-main' }, [
        element('span', {
          className: 'list-item-title',
          text: `${project.document_number} · ${project.project_name}`,
        }),
        element('span', {
          className: 'list-item-meta',
          text: [
            project.customer_name ?? 'ยังไม่ระบุลูกค้า',
            project.trial_count > 0 ? `ทดลอง ${project.trial_count} รอบ` : 'ยังไม่ทดลอง',
            project.due_date ? `กำหนด ${formatThaiShortDate(project.due_date)}` : null,
            project.sku_code ? `→ ${project.sku_code}` : null,
          ]
            .filter(Boolean)
            .join(' · '),
        }),
      ]),
      statusChip(status.label, status.tone),
    ]),
  ]);
}

export async function renderRdListPage(container, { tab: tabParam }, context) {
  const result = await context.dataService.list('v_rd_projects', {
    order: [['created_at', false]],
    limit: 500,
  });
  const projects = result.data ?? [];
  let tab = RD_TABS.some((item) => item.key === tabParam) ? tabParam : 'open';
  const list = element('div', { className: 'list' });
  const buttons = RD_TABS.map(() =>
    element('button', { className: 'chip-choice', attributes: { type: 'button' } })
  );
  const render = () => {
    buttons.forEach((button, index) => {
      const item = RD_TABS[index];
      button.textContent = `${item.label} ${projectsForTab(projects, item.key).length}`;
      button.setAttribute('aria-pressed', String(item.key === tab));
    });
    const visible = projectsForTab(projects, tab);
    replaceChildren(
      list,
      visible.length
        ? visible.map(rdProjectCard)
        : [emptyState(result.ok ? 'ไม่มีงาน R&D ในกลุ่มนี้' : result.errorMessage)]
    );
  };
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      tab = RD_TABS[index].key;
      window.history.replaceState(window.history.state, '', `#/rd/tab/${tab}`);
      render();
    })
  );
  container.append(
    subHeader({
      title: 'งานพัฒนาสูตร R&D',
      eyebrow: 'ความลับสูงสุด · R&D/ผู้บริหาร',
      backHref: '#/settings',
      actions: [
        element('a', {
          className: 'button is-primary is-compact',
          text: '+ งาน R&D',
          attributes: { href: '#/rd/new' },
        }),
      ],
      below: [element('div', { className: 'chip-scroll segmented' }, buttons)],
    }),
    pageBody([
      list,
      element('div', {
        className: 'muted',
        text: 'ขอพัฒนา → กำลังทำ → ทดลอง (หลายรอบ) → ส่งตัวอย่าง → ลูกค้าอนุมัติ = สร้าง BOM ร่าง + ผูก SKU → ปิด',
      }),
    ])
  );
  render();
}
