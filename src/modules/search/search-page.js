/**
 * ค้นหากลาง (เฟส 4) — ทุกหน้ามีปุ่มแว่นขยายมาหน้านี้
 * route: #/search · #/search/:query
 * ค้นได้: เลขเอกสารทุกชนิด (PO/MO/RQ/B/GR/DN/BN/EXP ฯลฯ) · ลูกค้า · SKU · Lot (รวมเลข Lot ของ Supplier) · Supplier
 *         · ชื่อสาร (เฉพาะตำแหน่งที่เห็นชื่อสาร) · #แท็ก · สแกน QR ด้วยกล้อง → เปิด Lot/เอกสารนั้นทันที
 * ตารางที่ใช้: global_search() (ใช้สิทธิ์ของผู้ค้นหาเอง) · v_tag_counts
 */
import { scanQrCode } from '../../shared/ui/qr-code.js';
import { element, emptyState, replaceChildren } from '../../shared/ui/dom.js';
import { ICONS } from '../../shared/ui/icons.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { exactSingleMatch, groupResults, parseScannedText } from './search-helpers.js';

export async function renderSearchPage(container, { query: initialQuery }, context) {
  const { dataService } = context;
  const input = element('input', {
    attributes: {
      type: 'search',
      'aria-label': 'ค้นหา',
      placeholder: 'เลขเอกสาร · ลูกค้า · SKU · Lot · #แท็ก',
      autocomplete: 'off',
      enterkeyhint: 'search',
    },
  });
  input.value = initialQuery ?? '';
  const results = element('div', { className: 'list' });
  const status = element('div', { className: 'muted' });
  let sequence = 0;

  const showTags = async () => {
    const result = await dataService.list('v_tag_counts', {
      order: [['document_count', false]],
      limit: 40,
    });
    const tags = result.data ?? [];
    replaceChildren(results, [
      tags.length
        ? element('section', { className: 'card' }, [
            element('div', { className: 'card-section-title', text: 'แท็ก' }),
            element(
              'div',
              { className: 'chip-choices' },
              tags.map((row) => {
                const chip = element('button', {
                  className: 'chip-choice',
                  text: `#${row.tag} (${row.document_count})`,
                  attributes: { type: 'button' },
                });
                chip.addEventListener('click', () => {
                  input.value = `#${row.tag}`;
                  search();
                });
                return chip;
              })
            ),
          ])
        : null,
      element('div', {
        className: 'muted',
        text: 'พิมพ์อย่างน้อย 2 ตัวอักษร เช่น BN-2026 · ชื่อลูกค้า · M-0017 · FG-2611 · หรือ #แท็ก',
      }),
    ]);
  };

  const search = async ({ openSingle = false } = {}) => {
    const query = input.value.trim();
    window.history.replaceState(
      window.history.state,
      '',
      query ? `#/search/${encodeURIComponent(query)}` : '#/search'
    );
    if (query.length < 2) {
      status.textContent = '';
      return showTags();
    }
    const current = ++sequence;
    status.textContent = 'กำลังค้นหา…';
    const result = await dataService.rpc('global_search', { search_text: query });
    if (current !== sequence) return;
    if (!result.ok) {
      status.textContent = '';
      return replaceChildren(results, [emptyState(result.errorMessage)]);
    }
    const rows = result.data ?? [];
    const single = openSingle ? exactSingleMatch(rows) : null;
    if (single) {
      window.location.hash = single.link;
      return;
    }
    status.textContent = rows.length ? `${rows.length} รายการ` : '';
    replaceChildren(
      results,
      rows.length
        ? groupResults(rows).map((group) =>
            element('section', { className: 'card' }, [
              element('div', {
                className: 'card-section-title',
                text: `${group.label} (${group.rows.length})`,
              }),
              ...group.rows.map((row) =>
                element('a', { className: 'list-item', attributes: { href: row.link } }, [
                  element('div', { className: 'list-item-main' }, [
                    element('span', { className: 'list-item-title', text: row.title }),
                    element('span', { className: 'list-item-meta', text: row.subtitle ?? '' }),
                  ]),
                ])
              ),
            ])
          )
        : [emptyState(`ไม่พบ "${query}" (หรือไม่มีสิทธิ์เห็น)`)]
    );
  };

  let timer = null;
  input.addEventListener('input', () => {
    clearTimeout(timer);
    timer = setTimeout(search, 300);
  });
  input.addEventListener('keydown', (event) => {
    if (event.key === 'Enter') {
      clearTimeout(timer);
      search({ openSingle: true });
    }
  });

  const scanButton = element(
    'button',
    { className: 'button is-large', attributes: { type: 'button' } },
    [element('span', { iconHtml: ICONS.scan, attributes: { 'aria-hidden': 'true' } }), ' สแกน QR']
  );
  scanButton.addEventListener('click', async () => {
    const text = await scanQrCode().catch((error) => {
      status.textContent = `เปิดกล้องไม่ได้: ${error.message}`;
      return null;
    });
    if (!text) return;
    const parsed = parseScannedText(text);
    if (parsed.hash) {
      window.location.hash = parsed.hash;
      return;
    }
    input.value = parsed.query;
    search({ openSingle: true });
  });

  container.append(
    subHeader({ title: 'ค้นหา', eyebrow: 'ทุกเอกสาร · Lot · แท็ก', backHref: '#/', search: false }),
    pageBody([
      element('div', { className: 'card', style: { gap: '8px' } }, [input, scanButton]),
      status,
      results,
    ])
  );
  input.focus();
  await search();
}
