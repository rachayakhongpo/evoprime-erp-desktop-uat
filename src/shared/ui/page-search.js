import { createListPagination } from './list-pagination.js';
import { element } from './dom.js';
import { ICONS } from './icons.js';

const rowSelector = '.list-item, .list > a.card, .records-row, tbody > tr, [data-page-search-text]';

export function searchTerms(value) {
  return value.normalize('NFKC').toLocaleLowerCase('th').trim().split(/\s+/).filter(Boolean);
}

export function pageSearch(input) {
  input.classList.add('search-input');
  const button = element('button', {
    className: 'icon-button',
    iconHtml: ICONS.search,
    attributes: { type: 'button', 'aria-label': 'ค้นหาในหน้านี้' },
    on: {
      click: () => {
        input.focus({ preventScroll: true });
        input.dispatchEvent(new Event('input', { bubbles: true }));
      },
    },
  });
  return element('div', { className: 'page-search' }, [input, button]);
}

// Only filter records already rendered by the current page and its active filters.
export function observePageSearch(container) {
  const pagers = new WeakMap();
  const update = (event) => {
    const slot = container.querySelector(
      '.sub-header:not(dialog .sub-header) [data-page-search-auto]'
    );
    if (!slot) return;
    const rows = [...container.querySelectorAll('.page-body :is(' + rowSelector + ')')].filter(
      (row) => !row.parentElement.closest(rowSelector) && !row.closest('form, dialog, [hidden]')
    );
    let input = slot.querySelector('input');
    if (!rows.length && !input) return;
    if (!input) {
      input = element('input', {
        attributes: {
          type: 'search',
          placeholder: 'ค้นหาในหน้านี้',
          'aria-label': 'ค้นหาในหน้านี้',
        },
      });
      input.addEventListener('input', update);
      slot.append(
        pageSearch(input),
        element('span', {
          className: 'page-search-status',
          attributes: { role: 'status', hidden: true },
        })
      );
    }
    const terms = searchTerms(input.value);
    const matched = [];
    for (const row of rows) {
      const text = (row.dataset.pageSearchText ?? row.textContent)
        .normalize('NFKC')
        .toLocaleLowerCase('th');
      const visible = terms.every((term) => text.includes(term));
      row.classList.toggle('page-search-excluded', !visible);
      if (visible) matched.push(row);
    }
    const body = rows[0]?.closest('.page-body');
    // Only paginate one primary list. Grouped summaries and detail cards stay together.
    const parent = rows[0]?.parentElement;
    if (
      body &&
      parent &&
      rows.every((row) => row.parentElement === parent) &&
      (parent === body || parent.parentElement === body || parent.tagName === 'TBODY') &&
      !body.querySelector('nav.customer-pagination:not(.auto-list-pagination)')
    ) {
      let pagination = pagers.get(body);
      if (rows.length > 10 || pagination) {
        if (!pagination) {
          pagination = createListPagination(update);
          pagination.footer.classList.add('auto-list-pagination');
          body.append(pagination.footer);
          pagers.set(body, pagination);
        }
        if (event?.type === 'input') pagination.reset();
        const page = new Set(pagination.slice(matched));
        for (const row of rows) row.classList.toggle('page-search-excluded', !page.has(row));
      }
    } else if (body && pagers.has(body)) {
      pagers.get(body).footer.remove();
      pagers.delete(body);
    }
    const status = slot.querySelector('[role="status"]');
    const message = terms.length && !matched.length ? 'ไม่พบข้อมูลในหน้านี้' : '';
    status.hidden = !message;
    if (status.textContent !== message) status.textContent = message;
  };
  const observer = new MutationObserver(update);
  observer.observe(container, { childList: true, subtree: true });
  update();
}
