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
  const update = () => {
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
    let matches = 0;
    for (const row of rows) {
      const text = (row.dataset.pageSearchText ?? row.textContent)
        .normalize('NFKC')
        .toLocaleLowerCase('th');
      const visible = terms.every((term) => text.includes(term));
      row.classList.toggle('page-search-excluded', !visible);
      if (visible) matches++;
    }
    const status = slot.querySelector('[role="status"]');
    const message = terms.length && !matches ? 'ไม่พบข้อมูลในหน้านี้' : '';
    status.hidden = !message;
    if (status.textContent !== message) status.textContent = message;
  };
  const observer = new MutationObserver(update);
  observer.observe(container, { childList: true, subtree: true });
  update();
}
