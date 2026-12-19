import { element } from './dom.js';
import { ICONS } from './icons.js';

export function editIcon(href, label = 'แก้ไขข้อมูล') {
  return element('a', {
    className: 'quiet-icon-action',
    iconHtml: ICONS.pencil,
    attributes: { href, title: label, 'aria-label': label },
  });
}

export function closeIcon(onClose) {
  return element('button', {
    className: 'quiet-icon-action dialog-close-icon',
    iconHtml: ICONS.cross,
    attributes: { type: 'button', title: 'ปิด', 'aria-label': 'ปิด' },
    on: { click: onClose },
  });
}

export function viewIcon(href, label = 'ดูข้อมูล') {
  return element('a', {
    className: 'quiet-icon-action',
    iconHtml: ICONS.eye,
    attributes: { href, title: label, 'aria-label': label },
  });
}

export function disabledEditIcon(label = 'แก้ไขไม่ได้') {
  return element(
    'button',
    {
      className: 'quiet-icon-action disabled-edit-icon',
      attributes: { type: 'button', disabled: true, title: label, 'aria-label': label },
    },
    [
      element('span', { className: 'disabled-edit-pencil', iconHtml: ICONS.pencil }),
      element('span', { className: 'disabled-edit-cross', iconHtml: ICONS.cross }),
    ]
  );
}
