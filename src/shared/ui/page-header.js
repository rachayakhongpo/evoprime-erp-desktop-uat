/**
 * หัวหน้าจอ 2 แบบตาม mockup
 *  1) heroHeader  — พื้นกรมท่า วันที่ + "สวัสดี ..." + ตำแหน่ง + ปุ่มกระดิ่ง (01 งานของฉัน)
 *  2) subHeader   — พื้นขาว ปุ่มย้อนกลับ 44px + หัวเล็ก + ชื่อหน้า + ปุ่มขวา (02, 03, หน้าย่อยทั้งหมด)
 * ทุกหัวมีปุ่มค้นหากลาง (เฟส 4) → #/search (ค้นเลขเอกสาร/ลูกค้า/SKU/Lot/แท็ก + สแกน QR)
 */
import { element } from './dom.js';
import { ICONS } from './icons.js';

/**
 * @param {{ dateText: string, greeting: string, roleText: string, notificationCount?: number, notificationHref?: string }} options
 */
export function heroHeader({
  dateText,
  greeting,
  roleText,
  notificationCount = 0,
  notificationHref = '#/',
}) {
  const bell = element(
    'a',
    {
      className: 'icon-button',
      iconHtml: ICONS.bell,
      attributes: {
        href: notificationHref,
        'aria-label': `การแจ้งเตือน ${notificationCount} รายการ`,
      },
    },
    [
      notificationCount > 0
        ? element('span', { className: 'badge-count', text: notificationCount })
        : null,
    ]
  );
  return element('header', { className: 'hero-header' }, [
    element('div', { className: 'hero-text' }, [
      element('div', { className: 'hero-date', text: dateText }),
      element('h1', { className: 'hero-greeting', text: greeting }),
      element('div', { className: 'hero-role', text: roleText }),
    ]),
    element('div', { className: 'hero-actions' }, [searchButton(), bell]),
  ]);
}

/** ปุ่มค้นหากลาง (ทุกหน้า) */
export function searchButton() {
  return element('a', {
    className: 'icon-button no-print',
    iconHtml: ICONS.search,
    attributes: { href: '#/search', 'aria-label': 'ค้นหา' },
  });
}

/**
 * @param {{ title: string, eyebrow?: string, backHref?: string, actions?: Node[], below?: Node[], search?: boolean }} options
 */
export function subHeader({
  title,
  eyebrow,
  backHref = '#/',
  actions = [],
  below = [],
  search = true,
}) {
  const backButton = element('a', {
    className: 'icon-button',
    iconHtml: ICONS.back,
    attributes: {
      href: backHref === '#/settings' ? '#/' : backHref,
      'aria-label': 'ย้อนกลับ',
      'data-route-back': true,
    },
  });
  return element('header', { className: 'sub-header' }, [
    element('div', { className: 'sub-header-row' }, [
      backButton,
      element('div', { className: 'sub-header-titles' }, [
        eyebrow ? element('div', { className: 'sub-header-eyebrow', text: eyebrow }) : null,
        element('h1', { className: 'sub-header-title', text: title }),
      ]),
      ...actions,
      search ? searchButton() : null,
    ]),
    ...below,
  ]);
}

/** เนื้อหาใต้หัว (ระยะขอบตาม mockup) */
export function pageBody(children = []) {
  return element('div', { className: 'page-body' }, children);
}
