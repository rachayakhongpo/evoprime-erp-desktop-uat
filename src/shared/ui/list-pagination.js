import { element } from './dom.js';
import { ICONS } from './icons.js';

export async function listAllRows(dataService, relation, options) {
  const data = [];
  const limit = 200;
  for (let offset = 0; ; offset += limit) {
    const result = await dataService.list(relation, { ...options, limit, offset });
    if (!result.ok) return result;
    data.push(...result.data);
    if (result.data.length < limit) return { ...result, data };
  }
}

export function createListPagination(render) {
  const size = 10;
  let page = 0;
  const count = element('span', {
    className: 'section-heading-meta',
    attributes: { role: 'status' },
  });
  const button = (label, iconHtml, step) =>
    element('button', {
      className: 'quiet-icon-action pagination-arrow',
      iconHtml,
      attributes: { type: 'button', title: label, 'aria-label': label },
      on: {
        click: () => {
          page += step;
          render();
        },
      },
    });
  const previous = button('ก่อนหน้า', ICONS.chevronLeft, -1);
  const next = button('ถัดไป', ICONS.chevronRight, 1);
  const footer = element(
    'nav',
    {
      className: 'customer-pagination',
      attributes: { 'aria-label': 'เปลี่ยนหน้ารายการ', hidden: true },
    },
    [count, previous, next]
  );
  return {
    footer,
    reset() {
      page = 0;
    },
    slice(rows) {
      const pages = Math.max(1, Math.ceil(rows.length / size));
      page = Math.min(Math.max(page, 0), pages - 1);
      footer.hidden = false;
      previous.disabled = page === 0;
      next.disabled = page + 1 === pages;
      const label = `ทั้งหมด ${rows.length} รายการ · หน้า ${page + 1}/${pages}`;
      if (count.textContent !== label) count.textContent = label;
      return rows.slice(page * size, (page + 1) * size);
    },
  };
}
