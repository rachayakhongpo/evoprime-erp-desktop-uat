import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { editIcon, viewIcon } from '../../shared/ui/icon-actions.js';
import { createListPagination, listAllRows } from '../../shared/ui/list-pagination.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { searchTerms } from '../../shared/ui/page-search.js';

export async function renderWarehouseBomPage(container, _params, context) {
  const result = await listAllRows(context.dataService, 'boms', {
    select: 'id, sku_id, version, status, loss_allowance_percent, skus(code,name,customers(name))',
    order: [
      ['sku_id', true],
      ['version', false],
      ['id', true],
    ],
  });
  const edit = canWrite(context.sessionStore.getState().profile.positionCode, 'bom_formula');
  const search = element('input', {
    attributes: {
      type: 'search',
      placeholder: 'ค้นหารหัส SKU ชื่อสินค้า หรือลูกค้า',
      'aria-label': 'ค้นหา BOM',
    },
  });
  const list = element('div', { className: 'list' });
  const pagination = createListPagination(render);
  const labels = {
    draft: ['ร่าง', 'gold'],
    active: ['ใช้งาน', 'teal'],
    archived: ['เก็บประวัติ', 'purple'],
  };
  function render() {
    if (!result.ok) return list.replaceChildren(emptyState(result.errorMessage));
    const terms = searchTerms(search.value);
    const rows = pagination.slice(
      result.data.filter(({ skus }) => {
        const text = searchTerms(
          [skus?.code, skus?.name, skus?.customers?.name].filter(Boolean).join(' ')
        ).join(' ');
        return terms.every((term) => text.includes(term));
      })
    );
    list.replaceChildren(
      ...(rows.length
        ? rows.map((row) =>
            element('article', { className: 'card document-list-record' }, [
              element('div', { className: 'list-item-main' }, [
                element('strong', {
                  text:
                    [row.skus?.code, row.skus?.name].filter(Boolean).join(' · ') || 'สูตรการผลิต',
                }),
                element('span', {
                  className: 'list-item-meta',
                  text: [
                    row.skus?.customers?.name,
                    `BOM v${row.version}`,
                    `Loss ของสูตร ${row.loss_allowance_percent ?? 0}%`,
                  ]
                    .filter(Boolean)
                    .join(' · '),
                }),
              ]),
              element('div', { className: 'document-list-status' }, [
                statusChip(...(labels[row.status] ?? [row.status, 'neutral'])),
              ]),
              element('div', { className: 'record-list-actions' }, [
                viewIcon(`#/settings/boms/${row.id}`, 'ดูส่วนประกอบ BOM'),
                edit
                  ? editIcon(`#/settings/skus/${row.sku_id}/formula`, 'จัดการสูตรและ Loss')
                  : null,
              ]),
            ])
          )
        : [emptyState('ไม่พบ BOM')])
    );
  }
  search.addEventListener('input', () => {
    pagination.reset();
    render();
  });
  container.append(
    subHeader({
      title: 'BOM และการตั้งค่า Loss',
      eyebrow: 'Warehouse Management',
      backHref: '#/stock',
      search,
      actions: edit
        ? [
            element('a', {
              className: 'button is-compact',
              text: 'เปิดโครงการ R&D',
              attributes: { href: '#/rd' },
            }),
          ]
        : [],
    }),
    pageBody([list, pagination.footer])
  );
  render();
}
