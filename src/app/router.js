/**
 * ตัวเปลี่ยนหน้า (Router) แบบ hash เช่น https://.../#/settings
 * ทำอะไร: อ่านส่วนหลัง # ในลิงก์ หา route ที่ตรง แล้วเรียกฟังก์ชันวาดหน้านั้น
 * เกี่ยวกับใคร: ทุกคน · ลิงก์ใน LINE จะชี้มาที่รูปแบบนี้ เช่น #/production-orders/<id>
 * กติกาสำคัญ: เลือก hash เพราะใช้ได้ทุก host (preview/production) โดยไม่ต้องตั้งค่าเซิร์ฟเวอร์เพิ่ม
 */

import { isEditDialogRoute, openEditDialog } from './edit-dialog.js';

/**
 * หา route ที่ตรงกับ path · รองรับตัวแปรแบบ :ชื่อ
 * ตัวอย่าง: pattern '/production-orders/:id' กับ path '/production-orders/42' → { id: '42' }
 * @param {string} path เช่น '/settings'
 * @param {{ pattern: string, render: Function }[]} routes
 * @returns {{ route: object, params: Record<string, string> } | null}
 */
export function matchRoute(path, routes) {
  const pathParts = splitPath(path);
  for (const route of routes) {
    const patternParts = splitPath(route.pattern);
    if (patternParts.length !== pathParts.length) continue;

    const params = {};
    const isMatch = patternParts.every((patternPart, index) => {
      if (patternPart.startsWith(':')) {
        params[patternPart.slice(1)] = decodeURIComponent(pathParts[index]);
        return true;
      }
      return patternPart === pathParts[index];
    });
    if (isMatch) return { route, params };
  }
  return null;
}

/**
 * แปลง location.hash เป็น path · '' หรือ '#' หรือ '#/' → '/'
 * @param {string} hash
 */
export function hashToPath(hash) {
  const path = hash.replace(/^#/, '').split('?')[0];
  return path === '' ? '/' : path;
}

function splitPath(path) {
  return path.split('/').filter((part) => part !== '');
}

/**
 * เริ่มฟังการเปลี่ยนลิงก์ และวาดหน้าแรกทันที
 * beforeRender(route) คืน path ที่ต้องพาไปแทน (เช่น '/login') หรือ null = วาดหน้านี้ได้
 * @param {{ routes: object[], notFoundRoute: object, contentElement: HTMLElement,
 *           context?: object, beforeRender?: (route: object) => string|null,
 *           afterRender?: (route: object, path: string) => void }} options
 * context ส่งให้ทุกหน้าเป็นพารามิเตอร์ที่ 3 ของ render (ดู app-context.js)
 * @returns {{ rerender: () => void }} ใช้สั่งวาดหน้าปัจจุบันใหม่ (เช่น หลัง login/logout)
 */
export function startRouter({
  routes,
  notFoundRoute,
  contentElement,
  context = {},
  contextForRoute = () => context,
  beforeRender = () => null,
  afterRender = () => {},
}) {
  const stateKey = 'evoRouteHistory';
  const isWorkRoute = (hash) => {
    if (!hash?.startsWith('#/')) return false;
    const route = matchRoute(hashToPath(hash), routes)?.route;
    return Boolean(
      route && (!route.access || route.access === 'staff') && !beforeRender(route, hashToPath(hash))
    );
  };

  const renderCurrentRoute = async (event) => {
    const hash = window.location.hash || '#/';
    const priorHash = event?.oldURL ? new URL(event.oldURL).hash || '#/' : null;

    const currentPath = hashToPath(window.location.hash);
    const match = matchRoute(currentPath, routes);
    const route = match ? match.route : notFoundRoute;

    const redirectPath = beforeRender(route, currentPath) ?? route.redirectTo;
    if (redirectPath && redirectPath !== currentPath) {
      // A guard redirect replaces the rejected route instead of adding another back step.
      window.history.replaceState(
        { ...window.history.state, [stateKey]: { previous: null } },
        '',
        `#${redirectPath}`
      );
      return renderCurrentRoute();
    }

    if (!window.history.state?.[stateKey]) {
      const previous = hash !== priorHash && isWorkRoute(priorHash) ? priorHash : null;
      window.history.replaceState(
        { ...window.history.state, [stateKey]: { previous } },
        '',
        window.location.href
      );
    }

    // Each render owns its DOM even if data from an earlier route arrives later.
    const page = document.createElement('div');
    page.className = 'route-content';
    contentElement.replaceChildren(page);
    document.documentElement.scrollTop = 0;
    afterRender(route, currentPath);
    try {
      await route.render(page, match ? match.params : {}, contextForRoute(route, currentPath));
    } catch (error) {
      if (page.parentNode !== contentElement) return false;
      console.error(error);
      page.textContent = 'เกิดข้อผิดพลาดในการเปิดหน้านี้ กรุณาลองใหม่ หรือแจ้งผู้ดูแลระบบ';
    }
    return page.parentNode === contentElement;
  };
  const eventRoot = contentElement.closest('.app-shell') ?? contentElement;
  eventRoot.addEventListener('click', (event) => {
    const link = event.target.closest?.('a[href]');
    if (
      !link ||
      event.defaultPrevented ||
      event.button !== 0 ||
      event.metaKey ||
      event.ctrlKey ||
      event.shiftKey ||
      event.altKey
    )
      return;
    const href = link.getAttribute('href');
    const target = href.startsWith('#/') && matchRoute(hashToPath(href), routes);
    if (
      (!link.closest('dialog') || target?.route.pattern === '/settings/change-password') &&
      target &&
      isEditDialogRoute(target.route) &&
      !beforeRender(target.route, hashToPath(href))
    ) {
      event.preventDefault();
      link.closest('dialog')?.close();
      openEditDialog(
        contentElement,
        link,
        target,
        contextForRoute(target.route, hashToPath(href)),
        async () => {
          const hash = window.location.hash;
          const input = contentElement.querySelector('.sub-header input[type="search"]');
          const search = input && !input.hidden ? input.value : null;
          const scroll = document.documentElement.scrollTop;
          const active = await renderCurrentRoute();
          if (!active || hash !== window.location.hash) return;
          const restored = contentElement.querySelector('.sub-header input[type="search"]');
          if (search !== null && restored) {
            if (restored.hidden) restored.nextElementSibling?.click();
            restored.value = search;
            restored.dispatchEvent(new Event('input'));
          }
          document.documentElement.scrollTop = scroll;
          [...contentElement.querySelectorAll('a[href]')]
            .find((anchor) => anchor.getAttribute('href') === href)
            ?.focus({ preventScroll: true });
        }
      );
      return;
    }
    if (!link.matches('[data-route-back]')) return;
    const previous = window.history.state?.[stateKey]?.previous;
    const fallback = link.getAttribute('href');
    if (previous !== window.location.hash && isWorkRoute(previous)) {
      event.preventDefault();
      window.history.back();
    } else if (fallback?.startsWith('#/') && fallback !== window.location.hash) {
      event.preventDefault();
      window.history.replaceState(
        { ...window.history.state, [stateKey]: { previous: null } },
        '',
        fallback
      );
      renderCurrentRoute();
    }
  });

  window.addEventListener('hashchange', renderCurrentRoute);
  renderCurrentRoute();
  return { rerender: renderCurrentRoute };
}
