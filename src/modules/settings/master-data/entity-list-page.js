import { createListPagination, listAllRows } from '../../../shared/ui/list-pagination.js';
import { editIcon } from '../../../shared/ui/icon-actions.js';
import { roleMenuAllows } from '../../../app/menu-groups.js';
/**
 * หน้ารายการข้อมูลหลัก (ใช้ร่วม: สาร Supplier ลูกค้า SKU ห้องผลิต)
 * ทำอะไร: ค้นหา + รายการเป็นการ์ด + ปุ่ม "+ เพิ่ม" (แสดงเฉพาะตำแหน่งที่เพิ่มได้)
 * route: #/settings/data/:entity
 * กติกาสำคัญ: ข้อมูลที่ไม่มีสิทธิ์เห็น ฐานข้อมูลไม่ส่งมาเลย (RLS) หน้านี้แสดงตามที่ได้รับ
 */
import { canWrite } from '../../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../../shared/ui/dom.js';
import { ICONS } from '../../../shared/ui/icons.js';
import { pageBody, subHeader } from '../../../shared/ui/page-header.js';
import { findEntity, isEntityVisibleTo } from './entity-registry.js';

/** ค้นหาแบบไม่สนตัวพิมพ์ ตัวอย่าง: 'm-00' เจอ 'M-0017' */
export function matchesSearch(searchableText, query) {
  const normalizedQuery = query.trim().toLowerCase();
  return normalizedQuery === '' || searchableText.toLowerCase().includes(normalizedQuery);
}

export async function renderEntityListPage(container, { entity: entityKey }, context) {
  const entity = findEntity(entityKey);
  const viewerPosition = context.sessionStore.getState().profile.positionCode;
  if (!entity || !isEntityVisibleTo(entity, viewerPosition)) {
    container.append(emptyState('ไม่พบข้อมูลหลักนี้ หรือตำแหน่งของคุณไม่มีสิทธิ์เห็น'));
    return;
  }
  const { profile } = context.sessionStore.getState();
  const writable = canWrite(profile.positionCode, entity.permissionResource);

  const space = entity.key === 'suppliers' ? ' ' : '';
  const customerList = entity.key === 'customers';
  const skuList = entity.key === 'skus';
  const supplierList = entity.key === 'suppliers';
  const explicitActions = customerList || skuList || entity.key === 'material-groups';
  const paginated = explicitActions || supplierList;
  const entityPath = `/settings/data/${entity.key}`;
  const canEditRecord = writable && roleMenuAllows(profile, entityPath, 'edit');
  const addButton =
    writable && (!explicitActions || roleMenuAllows(profile, entityPath, 'add'))
      ? element(
          'a',
          {
            className: 'button is-primary is-compact',
            iconHtml: ICONS.plus,
            attributes: { href: `#/settings/data/${entity.key}/new` },
          },
          [`เพิ่ม${space}${entity.titleSingular}`]
        )
      : null;
  const searchInput = element('input', {
    attributes: {
      type: 'search',
      placeholder: entity.searchPlaceholder ?? 'ค้นหา',
      'aria-label': 'ค้นหา',
    },
  });
  const listElement = element('div', { className: explicitActions ? 'list' : 'records-list' }, [
    emptyState('กำลังโหลด...'),
  ]);
  const countText = element('span', { className: 'section-heading-meta' });

  const pagination = createListPagination(() => renderRows());

  container.append(
    subHeader({
      title: entity.titlePlural,
      eyebrow: skuList ? 'คลังสินค้าและสต็อก' : 'ข้อมูลหลัก',
      backHref: '#/settings',
      actions: [addButton],
      search: searchInput,
    }),
    pageBody(
      explicitActions
        ? [listElement, pagination.footer]
        : [
            element('section', { className: 'card records-panel' }, [
              supplierList ? null : element('div', { className: 'records-toolbar' }, [countText]),
              listElement,
            ]),
            supplierList ? pagination.footer : null,
          ]
    )
  );

  const result = supplierList
    ? await listAllRows(context.dataService, entity.table, {
        order: [
          ['name', true],
          ['id', true],
        ],
      })
    : await entity.loadList(context);
  if (!result.ok) {
    replaceChildren(listElement, [emptyState(result.errorMessage)]);
    return;
  }
  const rows = result.data;

  const renderRows = () => {
    const visibleRows = rows.filter((row) =>
      matchesSearch(entity.searchText(row), searchInput.value)
    );
    const displayedRows = paginated ? pagination.slice(visibleRows) : visibleRows;
    if (!paginated) countText.textContent = `${visibleRows.length} รายการ`;
    if (visibleRows.length === 0) {
      replaceChildren(listElement, [
        emptyState(
          rows.length === 0 ? `ยังไม่มี${space}${entity.titlePlural}` : 'ไม่พบรายการที่ค้นหา'
        ),
      ]);
      return;
    }
    replaceChildren(
      listElement,
      displayedRows.map((row) => {
        const item = entity.listItem(row);
        const href = entity.itemHref(row);
        const details = element('div', { className: 'list-item-main' }, [
          element('span', { className: 'list-item-title', text: item.title }),
          item.meta ? element('span', { className: 'list-item-meta', text: item.meta }) : null,
        ]);
        const chips = (item.chips ?? []).map((chip) => statusChip(chip.text, chip.tone));
        if (explicitActions) {
          return element(
            'div',
            {
              className: 'card master-contact-record',
            },
            [
              details,
              element('div', { className: 'record-list-actions' }, [
                ...chips,
                element('a', {
                  className: 'quiet-icon-action',
                  iconHtml: ICONS.eye,
                  attributes: {
                    href: `#${entityPath}/${row.id}/view`,
                    title: 'ดูข้อมูล',
                    'aria-label': `ดูข้อมูล ${item.title}`,
                  },
                }),
                canEditRecord ? editIcon(`#${entityPath}/${row.id}`, `แก้ไข ${item.title}`) : null,
              ]),
            ]
          );
        }
        const editable = writable && entity.key !== 'skus';
        return element(
          'a',
          {
            className: 'records-row',
            attributes: {
              href,
              'aria-label': editable ? `แก้ไข ${item.title}` : undefined,
            },
          },
          [
            element('div', { className: 'card-row' }, [
              details,
              ...chips,
              element('span', {
                className: 'records-open',
                text: editable ? undefined : 'เปิด',
                iconHtml: editable ? ICONS.pencil : ICONS.chevronRight,
              }),
            ]),
          ]
        );
      })
    );
  };
  searchInput.addEventListener('input', () => {
    pagination.reset();
    renderRows();
  });
  renderRows();
}
