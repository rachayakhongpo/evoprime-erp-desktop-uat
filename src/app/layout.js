/**
 * โครงหน้าจอหลัก (Layout)
 * ทำอะไร: พื้นที่เนื้อหา (แต่ละหน้าวาดหัวของตัวเองตาม mockup) + เมนูล่าง 4 ช่อง
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ: เมนูล่างซ่อนในหน้า login/ยังไม่มีสิทธิ์ · ปุ่มเมนูสูง ≥48px · สีเน้นตามตำแหน่ง
 *   ช่องที่ 3 เปลี่ยนตามตำแหน่ง (คลัง/QC = สต็อก) — ดู navigation.js
 */
import { profileForRoute } from './assigned-role-access.js';
import { matchRoute } from './router.js';
import { createDesktopNavigation } from './desktop-navigation.js';
import { element } from '../shared/ui/dom.js';
import { findActiveNavigationItem, NAVIGATION_ITEMS, navigationItemsFor } from './navigation.js';

/**
 * @returns {{ contentElement: HTMLElement, updateNavigation: (options: { visible: boolean, path: string, accentColor: string, positionCode?: string }) => void }}
 */
export function renderLayout(
  appElement,
  routes = [],
  visibleEntities = () => [],
  onSignOut = () => {}
) {
  const contentElement = element('main', { className: 'app-content' });
  const navigationLinks = NAVIGATION_ITEMS.map((item) =>
    element('a', { attributes: { href: item.href }, iconHtml: item.icon }, [item.label])
  );
  const navigation = element(
    'nav',
    { className: 'bottom-nav', attributes: { 'aria-label': 'เมนูหลัก' } },
    [element('div', { className: 'bottom-nav-inner' }, navigationLinks)]
  );
  const shell = element('div', { className: 'app-shell' }, [contentElement, navigation]);
  const desktop = createDesktopNavigation(shell, routes, visibleEntities, onSignOut);
  shell.prepend(desktop.nav, desktop.top);
  const menuButton = navigationLinks.at(-1);
  const closeMenu = () => {
    shell.classList.remove('with-mobile-menu');
    menuButton.setAttribute('aria-expanded', 'false');
  };
  menuButton.setAttribute('aria-expanded', 'false');
  menuButton.addEventListener('click', (event) => {
    event.preventDefault();
    const open = shell.classList.toggle('with-mobile-menu');
    menuButton.setAttribute('aria-expanded', String(open));
    if (open) desktop.nav.querySelector('a')?.focus();
  });
  desktop.nav.addEventListener('click', (event) => {
    if (event.target.closest('.desktop-nav-link, .desktop-brand-logo')) closeMenu();
  });
  shell.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && shell.classList.contains('with-mobile-menu')) {
      closeMenu();
      menuButton.focus();
    }
  });
  appElement.replaceChildren(shell);

  function updateNavigation({ visible, path, accentColor, positionCode, profile }) {
    closeMenu();
    desktop.update({ visible, path, profile });
    navigation.hidden = !visible;
    shell.classList.toggle('without-nav', !visible);
    shell.style.setProperty('--accent-color', accentColor);
    const items = navigationItemsFor(positionCode);
    const activeItem = findActiveNavigationItem(path, items);
    items.forEach((item, index) => {
      const link = navigationLinks[index];
      if (item.href === '#/') {
        const home = matchRoute('/', routes);
        link.hidden = Boolean(home && !profileForRoute({ session: {}, profile }, home.route, '/'));
      }
      if (link.getAttribute('href') !== item.href) {
        link.setAttribute('href', item.href);
        link.innerHTML = item.icon;
        link.append(item.label);
      }
      if (item === activeItem) link.setAttribute('aria-current', 'page');
      else link.removeAttribute('aria-current');
    });
  }

  return { contentElement, updateNavigation };
}
