/**
 * กรอบหน้าก่อนเข้าระบบ (login / ตั้งรหัสใหม่ / ยังเข้าใช้งานไม่ได้)
 * หัวกรมท่าแบบหน้า "งานของฉัน" + การ์ดขาวตรงกลาง ให้หน้าตาเป็นชุดเดียวกับ mockup
 */
import { element } from '../../shared/ui/dom.js';

export function authFrame(title, children) {
  return element('div', {}, [
    element('header', { className: 'hero-header' }, [
      element('div', { className: 'hero-text' }, [
        element('div', { className: 'hero-date', text: 'ERP 2.0 · Evoprime' }),
        element('h1', { className: 'hero-greeting', text: title }),
      ]),
    ]),
    element('div', { className: 'page-body' }, [
      element('section', { className: 'card' }, children),
    ]),
  ]);
}
