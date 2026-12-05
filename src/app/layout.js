/**
 * โครงหน้าจอหลัก (Layout)
 * ทำอะไร: พื้นที่เนื้อหา (แต่ละหน้าวาดหัวของตัวเองตาม mockup) + เมนูล่าง 4 ช่อง
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ: เมนูล่างซ่อนในหน้า login/ยังไม่มีสิทธิ์ · ปุ่มเมนูสูง ≥48px · สีเน้นตามตำแหน่ง
 *   แถบสีเตือนบนสุดเมื่อสลับมุมมอง: "กำลังดูในฐานะ: คลังสินค้า — [กลับเป็นตัวเอง]" (ชุด 20)
 *   ผู้พัฒนาระบบ (ชุด 28): แถบสีเทาตลอด "… (อ่านอย่างเดียว)" · ยังไม่สลับ = ปุ่ม [ดูในฐานะ…] ไปหน้าตั้งค่า
 *   ชุด 29: หน้าการเงิน/R&D ของผู้พัฒนาระบบ มีแถบแจ้ง "ข้อมูล…เป็นความลับ ไม่แสดงสำหรับตำแหน่งนี้" แทนหน้าเปล่า
 *   ช่องที่ 3 เปลี่ยนตามตำแหน่ง (คลัง/QC = สต็อก) — ดู navigation.js
 */
import { createDesktopNavigation } from './desktop-navigation.js';
import { element } from '../shared/ui/dom.js';
import { viewAsBannerText } from './auth/view-as.js';
import { findActiveNavigationItem, NAVIGATION_ITEMS, navigationItemsFor } from './navigation.js';

/**
 * @returns {{ contentElement: HTMLElement, updateNavigation: (options: { visible: boolean, path: string, accentColor: string, positionCode?: string }) => void,
 *            updateViewAsBanner: (profile: object|null, onReturn: (button: HTMLButtonElement) => void) => void,
 *            updateSecretNotice: (message: string|null) => void }}
 */
export function renderLayout(appElement, routes = [], visibleEntities = () => []) {
  const contentElement = element('main', { className: 'app-content' });
  const navigationLinks = NAVIGATION_ITEMS.map((item) =>
    element('a', { attributes: { href: item.href }, iconHtml: item.icon }, [item.label])
  );
  const navigation = element(
    'nav',
    { className: 'bottom-nav', attributes: { 'aria-label': 'เมนูหลัก' } },
    [element('div', { className: 'bottom-nav-inner' }, navigationLinks)]
  );
  const bannerText = element('span');
  const returnButton = element('button', {
    text: 'กลับเป็นตัวเอง',
    attributes: { type: 'button' },
  });
  const chooseViewLink = element('a', {
    text: 'ดูในฐานะ…',
    attributes: { href: '#/settings' },
  });
  const viewAsBanner = element(
    'div',
    { className: 'view-as-banner', attributes: { role: 'status' } },
    [bannerText, returnButton, chooseViewLink]
  );
  viewAsBanner.hidden = true;
  const secretNotice = element('div', {
    className: 'secret-notice',
    attributes: { role: 'note' },
  });
  secretNotice.hidden = true;
  let onReturnToSelf = () => {};
  returnButton.addEventListener('click', () => onReturnToSelf(returnButton));
  const shell = element('div', { className: 'app-shell' }, [
    viewAsBanner,
    secretNotice,
    contentElement,
    navigation,
  ]);
  const desktop = createDesktopNavigation(shell, routes, visibleEntities);
  shell.prepend(desktop.nav, desktop.top);
  appElement.replaceChildren(shell);

  /** แสดง/ซ่อนแถบ "กำลังดูในฐานะ" · onReturn = กด "กลับเป็นตัวเอง" */
  function updateViewAsBanner(profile, onReturn) {
    const text = viewAsBannerText(profile);
    viewAsBanner.hidden = !text;
    viewAsBanner.classList.toggle('read-only', Boolean(profile?.isReadOnly));
    bannerText.textContent = text ? `${text} — ` : '';
    returnButton.hidden = !profile?.viewingAs;
    chooseViewLink.hidden = Boolean(profile?.viewingAs) || !profile?.isReadOnly;
    onReturnToSelf = onReturn;
  }

  /** แถบแจ้งความลับ (ผู้พัฒนาระบบ · หน้าการเงิน/R&D) · null = ซ่อน */
  function updateSecretNotice(message) {
    secretNotice.hidden = !message;
    secretNotice.textContent = message ?? '';
  }

  function updateNavigation({ visible, path, accentColor, positionCode, profile }) {
    desktop.update({ visible, path, profile });
    navigation.hidden = !visible;
    shell.classList.toggle('without-nav', !visible);
    shell.style.setProperty('--accent-color', accentColor);
    const items = navigationItemsFor(positionCode);
    const activeItem = findActiveNavigationItem(path, items);
    items.forEach((item, index) => {
      const link = navigationLinks[index];
      if (link.getAttribute('href') !== item.href) {
        link.setAttribute('href', item.href);
        link.innerHTML = item.icon;
        link.append(item.label);
      }
      if (item === activeItem) link.setAttribute('aria-current', 'page');
      else link.removeAttribute('aria-current');
    });
  }

  return { contentElement, updateNavigation, updateViewAsBanner, updateSecretNotice };
}
