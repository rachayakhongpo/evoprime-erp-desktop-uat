/**
 * หัวหน้าจอ 2 แบบตาม mockup
 *  1) heroHeader  — พื้นกรมท่า วันที่ + "สวัสดี ..." + ตำแหน่ง + ปุ่มกระดิ่ง (01 งานของฉัน)
 *  2) subHeader   — พื้นขาว ปุ่มย้อนกลับ 44px + หัวเล็ก + ชื่อหน้า + ปุ่มขวา (02, 03, หน้าย่อยทั้งหมด)
 */
import { element } from './dom.js';
import { ICONS } from './icons.js';
import { expandableSearch } from './page-search.js';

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
    element('div', { className: 'hero-actions' }, [bell]),
  ]);
}

/**
 * @param {{ title: string, eyebrow?: string, backHref?: string, actions?: Node[], below?: Node[], search?: boolean|HTMLInputElement }} options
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
      element('div', { className: 'page-header-actions no-print' }, [
        ...actions,
        search === true
          ? element('div', { dataset: { pageSearchAuto: '' } })
          : search
            ? expandableSearch(search)
            : null,
      ]),
    ]),
    ...below,
  ]);
}

/** เนื้อหาใต้หัว (ระยะขอบตาม mockup) */
export function pageBody(children = []) {
  return element('div', { className: 'page-body' }, children);
}

/** Opens an embedded creation form from the same toolbar as page search. */
export function createAction(label, section) {
  return element('button', {
    className: 'button is-primary is-compact',
    text: label,
    attributes: { type: 'button', 'aria-expanded': 'false' },
    on: {
      click: (event) => {
        section.hidden = !section.hidden;
        event.currentTarget.setAttribute('aria-expanded', String(!section.hidden));
        if (!section.hidden) section.querySelector('input, select, textarea')?.focus();
      },
    },
  });
}
