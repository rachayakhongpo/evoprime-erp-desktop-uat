import sidebarLogo from '../shared/assets/evo-prime-sidebar.png';
import { menuGroups } from './menu-groups.js';
import { ICONS } from '../shared/ui/icons.js';
import { element } from '../shared/ui/dom.js';
import { matchRoute } from './router.js';
import { profileForRoute } from './assigned-role-access.js';
import { canSeeBilling } from '../shared/constants/formula-visibility.js';

const svg = (path) =>
  `<svg aria-hidden="true" width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${path}</svg>`;
const icons = {
  ...ICONS,
  users: svg(
    '<circle cx="9" cy="7" r="3"/><path d="M2 21v-3a7 7 0 0 1 14 0v3M16 4a3 3 0 0 1 0 6m3 3a5 5 0 0 1 3 5v3"/>'
  ),
  wallet: svg(
    '<rect x="3" y="5" width="18" height="15" rx="3"/><path d="M21 10h-6v5h6M3 8l14-5"/>'
  ),
  factory: svg('<path d="M3 21V10l6 4V8l6 4V3h5l1 18zM7 18h1m4 0h1m4 0h1"/>'),
  cart: svg(
    '<path d="M2 3h3l3 13h11l3-9H6"/><circle cx="9" cy="21" r="1"/><circle cx="19" cy="21" r="1"/>'
  ),
  flask: svg('<path d="M9 3h6m-5 0v7L4 19a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2l-6-9V3M7 15h10"/>'),
  shield: svg('<path d="M12 2l9 4v6c0 5-9 10-9 10S3 17 3 12V6zM8 12l3 3 5-6"/>'),
  chart: svg('<path d="M3 3v18h18M7 17v-5m5 5V7m5 10V4"/>'),
};
export function desktopGroupsFor(profile, routes, visibleEntities) {
  if (!profile?.isActive || !profile.positionCode) return [];
  return menuGroups
    .filter(([, , , items]) => !items.some(([, path]) => path === '/'))
    .map(([title, subtitle, icon, items]) => ({
      title,
      subtitle,
      icon,
      items: items.filter(([, path]) => {
        const match = matchRoute(path, routes);
        if (!match) return false;
        return Boolean(
          profileForRoute({ session: {}, profile }, match.route, path, (candidate) => {
            if (path.startsWith('/settings/data/'))
              return visibleEntities(candidate.positionCode).some(
                (e) => e.key === path.split('/').at(-1)
              );
            if (path === '/settings/accounting') return canSeeBilling(candidate.positionCode);
            return true;
          })
        );
      }),
    }))
    .filter((g) => g.items.length);
}
export function createDesktopNavigation(shell, routes, visibleEntities, onSignOut) {
  const expanded = new Set();
  const nav = element('nav', {
    className: 'desktop-sidebar no-print',
    attributes: { 'aria-label': 'เมนูหลัก Desktop' },
  });
  const menu = element('div', { className: 'desktop-menu' });
  const profileText = element('span', { className: 'desktop-profile' });
  const logo = element(
    'a',
    {
      className: 'desktop-brand-logo',
      attributes: { href: '#/', 'aria-label': 'EVO Prime หน้าหลัก' },
      on: {
        click: (event) => {
          if (!shell.classList.contains('desktop-collapsed')) return;
          event.preventDefault();
          setSidebarCollapsed(false);
          collapse.focus();
        },
      },
    },
    [
      element('img', {
        attributes: { src: sidebarLogo, alt: 'EVO Prime', width: '50', height: '50' },
      }),
    ]
  );
  const collapse = element('button', {
    className: 'desktop-collapse',
    iconHtml: ICONS.menu,
    attributes: { type: 'button', 'aria-label': 'ย่อแถบด้านข้าง' },
    on: {
      click: () => {
        setSidebarCollapsed(true);
        logo.focus();
      },
    },
  });

  function setSidebarCollapsed(collapsed) {
    shell.classList.toggle('desktop-collapsed', collapsed);
    collapse.hidden = collapsed;
    logo.setAttribute('aria-label', collapsed ? 'ขยายแถบด้านข้าง' : 'EVO Prime หน้าหลัก');
  }

  nav.append(
    element('div', { className: 'desktop-brand' }, [
      logo,
      element('div', { className: 'desktop-brand-copy' }, [
        element('strong', { text: 'EVO PRIME' }),
        element('span', { text: 'ERP 2.0 · OEM Factory' }),
      ]),
      collapse,
    ]),
    menu
  );
  const accountTrigger = element(
    'button',
    {
      className: 'desktop-top-link desktop-account-trigger',
      attributes: {
        type: 'button',
        'aria-expanded': 'false',
        'aria-controls': 'desktop-account-panel',
      },
    },
    [profileText]
  );
  const accountPanel = element(
    'div',
    {
      className: 'desktop-account-panel',
      attributes: { id: 'desktop-account-panel', hidden: true },
    },
    [
      ...[
        ['บัญชีของฉัน', '#/settings/account'],
        ['เปลี่ยนรหัสผ่าน', '#/settings/change-password'],
      ].map(([text, href]) => element('a', { text, attributes: { href } })),
      element('button', {
        text: 'ออกจากระบบ',
        attributes: { type: 'button' },
        on: { click: () => onSignOut() },
      }),
    ]
  );
  const accountMenu = element('div', { className: 'desktop-account' }, [
    accountTrigger,
    accountPanel,
  ]);
  function setAccountOpen(open) {
    accountPanel.hidden = !open;
    accountTrigger.setAttribute('aria-expanded', String(open));
  }
  accountTrigger.addEventListener('click', () => setAccountOpen(accountPanel.hidden));
  accountPanel.addEventListener('click', (event) => {
    if (event.target.closest('a, button')) setAccountOpen(false);
  });
  accountMenu.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && !accountPanel.hidden) {
      setAccountOpen(false);
      accountTrigger.focus({ preventScroll: true });
    }
  });
  document.addEventListener('click', (event) => {
    if (!accountMenu.contains(event.target)) setAccountOpen(false);
  });
  const top = element('header', { className: 'desktop-top no-print' }, [
    element('span', { className: 'desktop-sandbox', text: 'SANDBOX · ระบบทดสอบ' }),
    element('a', {
      className: 'desktop-top-link desktop-top-tasks',
      iconHtml: ICONS.bell,
      attributes: { href: '#/tasks', 'aria-label': 'งานของฉัน' },
    }),
    accountMenu,
  ]);
  nav.hidden = top.hidden = true;
  function update({ visible, path, profile }) {
    nav.hidden = top.hidden = !visible;
    setAccountOpen(false);
    if (!visible) return;
    profileText.textContent = profile?.fullName?.trim() || 'บัญชีของฉัน';
    profileText.title = profileText.textContent;
    const available = desktopGroupsFor(profile, routes, visibleEntities);
    const canOpen = (target) => {
      const match = matchRoute(target, routes);
      return Boolean(match && profileForRoute({ session: {}, profile }, match.route, target));
    };
    const showHome = canOpen('/');
    const showTasks = canOpen('/tasks');
    top.querySelector('.desktop-top-tasks').hidden = !showTasks;
    const paths = available.flatMap((g) => g.items.map((i) => i[1]));
    const active = paths
      .filter((p) => path === p || path.startsWith(p + '/'))
      .sort((a, b) => b.length - a.length)[0];
    const link = (label, p, icon) =>
      element(
        'a',
        {
          className: 'desktop-nav-link',
          iconHtml: icon,
          attributes: {
            href: '#' + p,
            title: label,
            'aria-current':
              active === p || (p === '/' && path === '/') || (p === '/tasks' && path === '/tasks')
                ? 'page'
                : undefined,
          },
        },
        [element('span', { text: label })]
      );
    menu.replaceChildren(
      ...(showHome ? [link('หน้าหลัก (Dashboard)', '/', ICONS.tasks)] : []),
      ...(showTasks ? [link('งานของฉัน', '/tasks', ICONS.calendar)] : []),
      element('div', { className: 'mobile-account-link' }, [
        link('บัญชีของฉัน', '/settings/account', ICONS.menu),
      ])
    );
    for (const g of available) {
      if (g.items.some((i) => i[1] === active)) expanded.add(g.title);
      const sub = element(
        'div',
        { className: 'desktop-submenu' },
        g.items.map(([label, p]) => link(label, p))
      );
      sub.hidden = !expanded.has(g.title);
      const button = element(
        'button',
        {
          className: 'desktop-group',
          iconHtml: icons[g.icon],
          attributes: { type: 'button', title: g.title, 'aria-expanded': String(!sub.hidden) },
          on: {
            click: () => {
              if (shell.classList.contains('desktop-collapsed')) {
                shell.classList.remove('desktop-collapsed');
                collapse.setAttribute('aria-expanded', 'true');
                sub.hidden = false;
              } else sub.hidden = !sub.hidden;
              if (sub.hidden) expanded.delete(g.title);
              else expanded.add(g.title);
              button.setAttribute('aria-expanded', String(!sub.hidden));
            },
          },
        },
        [
          element('span', { className: 'desktop-group-copy' }, [
            element('strong', { text: g.title }),
            element('small', { text: g.subtitle }),
          ]),
          element('span', { className: 'desktop-chevron', iconHtml: ICONS.chevronRight }),
        ]
      );
      menu.append(element('section', { className: 'desktop-group-wrap' }, [button, sub]));
    }
  }
  return { nav, top, update };
}
