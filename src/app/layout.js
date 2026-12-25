/**
 * โครงหน้าจอหลัก (Layout)
 * ทำอะไร: พื้นที่เนื้อหา (แต่ละหน้าวาดหัวของตัวเองตาม mockup) + ปุ่มเปิดเมนูบนมือถือ
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ: เมนูล่างซ่อนในหน้า login/ยังไม่มีสิทธิ์ · ปุ่มเมนูสูง ≥48px · สีเน้นตามตำแหน่ง
 */
import { createDesktopNavigation } from './desktop-navigation.js';
import { element } from '../shared/ui/dom.js';
import { ICONS } from '../shared/ui/icons.js';

/**
 * @returns {{ contentElement: HTMLElement, updateNavigation: (options: { visible: boolean, path: string, accentColor: string, profile?: object }) => void }}
 */
export function renderLayout(
  appElement,
  routes = [],
  visibleEntities = () => [],
  onSignOut = () => {}
) {
  const contentElement = element('main', { className: 'app-content' });
  const menuButton = element(
    'button',
    {
      attributes: { type: 'button', 'aria-expanded': 'false', 'aria-controls': 'mobile-main-menu' },
      iconHtml: ICONS.menu,
    },
    ['เมนู']
  );
  const navigation = element(
    'nav',
    { className: 'bottom-nav', attributes: { 'aria-label': 'เมนูหลัก' } },
    [element('div', { className: 'bottom-nav-inner' }, [menuButton])]
  );
  const shell = element('div', { className: 'app-shell' }, [contentElement, navigation]);
  const desktop = createDesktopNavigation(shell, routes, visibleEntities, onSignOut);
  shell.prepend(desktop.nav, desktop.top);
  desktop.nav.id = 'mobile-main-menu';
  const closeMenu = () => {
    shell.classList.remove('with-mobile-menu');
    menuButton.setAttribute('aria-expanded', 'false');
  };
  menuButton.addEventListener('click', () => {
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

  function updateNavigation({ visible, path, accentColor, profile }) {
    closeMenu();
    desktop.update({ visible, path, profile });
    navigation.hidden = !visible;
    shell.classList.toggle('without-nav', !visible);
    shell.style.setProperty('--accent-color', accentColor);
  }

  return { contentElement, updateNavigation };
}
