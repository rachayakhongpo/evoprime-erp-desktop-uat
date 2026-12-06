/**
 * หน้าตั้งค่า (ช่องที่ 4 ของเมนูล่าง)
 * ทำอะไร: บัญชีของฉัน + ออกจากระบบ · ทางเข้าข้อมูลหลัก (สาร Supplier ลูกค้า SKU ห้องผลิต) · จัดการผู้ใช้ (ผู้บริหาร)
 * เกี่ยวกับใคร: ทุกคน (แต่ละตำแหน่งเห็นเมนูตามสิทธิ์อ่าน · แก้ได้หรือไม่ ดูในหน้านั้น ๆ)
 */
import { canSeeBilling } from '../../shared/constants/formula-visibility.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { dashboardsFor } from '../dashboard/dashboard-definitions.js';
import { POSITIONS } from '../../shared/constants/positions.js';
import { element } from '../../shared/ui/dom.js';
import { ICONS } from '../../shared/ui/icons.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { isEntityVisibleTo, MASTER_DATA_ENTITIES } from './master-data/entity-registry.js';
import { manualLinksFor } from './manual-links.js';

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

/** การ์ด "ดาวน์โหลดคู่มือของฉัน" (PDF) · ผู้บริหารเห็นคู่มือทุกตำแหน่ง */
function renderManualCard(profile) {
  const { mine, all } = manualLinksFor(profile.realPositionCode ?? profile.positionCode);
  if (!mine && !all.length) return null;
  const otherManuals = all.filter((link) => link.code !== mine?.code);
  const download = (link, label) =>
    element(
      'a',
      {
        className: 'card-row menu-link',
        attributes: {
          href: link.href,
          download: `${link.code}.pdf`,
          target: '_blank',
          rel: 'noopener',
        },
      },
      [
        element('span', { className: 'list-item-title', text: label }),
        element('span', { iconHtml: ICONS.chevronRight, className: 'muted' }),
      ]
    );
  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: 'คู่มือการใช้งาน (PDF)' }),
    mine ? download(mine, `${mine.label} (ของฉัน)`) : null,
    ...(otherManuals.length
      ? [
          element('div', {
            className: 'card-subtitle',
            text: 'คู่มือตามตำแหน่ง',
          }),
          ...otherManuals.map((link) => download(link, link.label)),
        ]
      : []),
  ]);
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
      'บัญชีและคู่มือ',
      [
        ['บัญชีของฉัน', '#/settings/account'],
        ['คู่มือการใช้งาน', '#/settings/manuals'],
      ],
    ],
    [
      'ข้อมูลหลัก',
      visibleMasterDataEntities(position).map((entity) => [
        entity.titlePlural,
        `#/settings/data/${entity.key}`,
      ]),
    ],
    [
      'คลังและคุณภาพ',
      [
        ['ตั้งค่าคลัง', '#/settings/inventory'],
        ['แม่แบบ QC', '#/settings/qc-forms'],
        ['พิมพ์ป้าย QR', '#/labels/qr'],
      ],
    ],
    [
      'เอกสารและบัญชี',
      [
        canWrite(position, 'quotations_view') ? ['ใบเสนอราคา / PI', '#/quotations'] : null,
        canWrite(position, 'expenses_record') ? ['ค่าใช้จ่ายและเจ้าหนี้', '#/expenses'] : null,
        ['หมวดค่าใช้จ่าย', '#/settings/expense-categories'],
        ...(billing
          ? [
              ['ใบวางบิลและรับเงิน', '#/billing'],
              ['รายงานรับ–จ่าย', '#/finance/reports'],
              ['แดชบอร์ดการเงิน', '#/finance/dashboard'],
              ['ส่งออก FlowAccount', '#/accounting'],
              ['ปิดเดือน', '#/accounting/close'],
              ['ตั้งค่าบัญชี', '#/settings/accounting'],
            ]
          : []),
      ],
    ],
    [
      'รายงานและเครื่องมือ',
      [
        dashboardsFor(position).length ? ['แดชบอร์ดฝ่าย', '#/dashboard'] : null,
        canWrite(position, 'rd_projects') ? ['โครงการ R&D', '#/rd'] : null,
        canWrite(position, 'reports_view') ? ['รายงานโรงงาน', '#/reports'] : null,
        ['ค้นหาและสแกน QR', '#/search'],
      ],
    ],
    [
      'ดูแลระบบ',
      [
        ['ข้อมูลบริษัท', '#/settings/company'],
        ...(isExecutive
          ? [
              ['บัญชีพนักงานและสิทธิ์', '#/settings/users'],
              ['นำเข้าข้อมูลจาก Excel', '#/settings/import'],
              ['แจ้งเตือน LINE', '#/settings/notifications'],
              ['ประวัติการแก้ไข', '#/settings/audit'],
              ['เก็บถาวร Google Drive', '#/settings/drive-archive'],
            ]
          : position === POSITIONS.FACTORY_MANAGER
            ? [['ประวัติแจ้งเตือน LINE', '#/settings/notifications/history']]
            : []),
      ],
    ],
  ];
  container.append(
    subHeader({ title: 'ตั้งค่าระบบ', backHref: '#/' }),
    pageBody([
      element(
        'div',
        { className: 'settings-index' },
        groups.map(([title, links]) =>
          element('section', { className: 'card settings-section' }, [
            element('h2', { className: 'card-section-title', text: title }),
            ...links.filter(Boolean).map(([label, href]) => menuLink(href, label)),
          ])
        )
      ),
    ])
  );
}

export function renderManualsPage(container, _params, context) {
  const { profile } = context.sessionStore.getState();
  container.append(
    subHeader({ title: 'คู่มือการใช้งาน', backHref: '#/settings' }),
    pageBody([renderManualCard(profile)])
  );
}
