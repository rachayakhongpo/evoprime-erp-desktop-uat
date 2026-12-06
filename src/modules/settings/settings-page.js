/** การตั้งค่าองค์กร คลัง บัญชี และบริการเชื่อมต่อ */
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { POSITIONS } from '../../shared/constants/positions.js';
import { element } from '../../shared/ui/dom.js';
import { ICONS } from '../../shared/ui/icons.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { isEntityVisibleTo, MASTER_DATA_ENTITIES } from './master-data/entity-registry.js';

// ตำแหน่งที่ฐานข้อมูลไม่ให้เห็น Supplier (ชื่อ Supplier บอกใบ้ชนิดสาร — DECISIONS ค่าเริ่มต้น #1)
const POSITIONS_WITHOUT_SUPPLIERS = [POSITIONS.PRODUCTION, POSITIONS.PACKING, POSITIONS.ASSISTANT];

/** เมนูข้อมูลหลักที่ตำแหน่งนี้เห็น */
export function visibleMasterDataEntities(positionCode) {
  return MASTER_DATA_ENTITIES.filter(
    (entity) =>
      isEntityVisibleTo(entity, positionCode) &&
      !(entity.key === 'suppliers' && POSITIONS_WITHOUT_SUPPLIERS.includes(positionCode))
  );
}

function menuLink(href, label) {
  return element('a', { className: 'card-row menu-link', attributes: { href } }, [
    element('span', { className: 'list-item-title', text: label }),
    element('span', { iconHtml: ICONS.chevronRight, className: 'muted' }),
  ]);
}

export function renderSettingsPage(container, _params, context) {
  const { profile } = context.sessionStore.getState();
  const position = profile.positionCode;
  const isExecutive = position === POSITIONS.EXECUTIVE;
  const billing = canSeeBilling(position);
  const groups = [
    [
      'องค์กรและสิทธิ์',
      [
        ['ข้อมูลบริษัท', '#/settings/company'],
        isExecutive && ['บัญชีพนักงานและสิทธิ์', '#/settings/users'],
      ],
    ],
    [
      'คลังและคุณภาพ',
      [
        ['ตั้งค่าคลัง', '#/settings/inventory'],
        ['แม่แบบ QC', '#/settings/qc-forms'],
      ],
    ],
    [
      'การตั้งค่าบัญชี',
      billing
        ? [
            ['หมวดค่าใช้จ่าย', '#/settings/expense-categories'],
            canWrite(position, 'accounting_settings') && ['ตั้งค่าบัญชี', '#/settings/accounting'],
          ]
        : [],
    ],
    [
      'บริการเชื่อมต่อและข้อมูล',
      isExecutive
        ? [
            ['แจ้งเตือน LINE', '#/settings/notifications'],
            ['เก็บถาวร Google Drive', '#/settings/drive-archive'],
            ['นำเข้าข้อมูลจาก Excel', '#/settings/import'],
          ]
        : [],
    ],
  ]
    .map(([title, links]) => [title, links.filter(Boolean)])
    .filter(([, links]) => links.length);
  container.append(
    subHeader({ title: 'ตั้งค่าระบบ', backHref: '#/', search: false }),
    pageBody([
      element(
        'div',
        { className: 'settings-index' },
        groups.map(([title, links]) =>
          element('section', { className: 'card settings-section' }, [
            element('h2', { className: 'card-section-title', text: title }),
            ...links.map(([label, href]) => menuLink(href, label)),
          ])
        )
      ),
    ])
  );
}
