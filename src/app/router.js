/**
 * ตัวเปลี่ยนหน้า (Router) แบบ hash เช่น https://.../#/settings
 * ทำอะไร: อ่านส่วนหลัง # ในลิงก์ หา route ที่ตรง แล้วเรียกฟังก์ชันวาดหน้านั้น
 * เกี่ยวกับใคร: ทุกคน · ลิงก์ใน LINE จะชี้มาที่รูปแบบนี้ เช่น #/production-orders/<id>
 * กติกาสำคัญ: เลือก hash เพราะใช้ได้ทุก host (preview/production) โดยไม่ต้องตั้งค่าเซิร์ฟเวอร์เพิ่ม
 */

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
  beforeRender = () => null,
  afterRender = () => {},
}) {
  const renderCurrentRoute = async () => {
    const currentPath = hashToPath(window.location.hash);
    const match = matchRoute(currentPath, routes);
    const route = match ? match.route : notFoundRoute;

    const redirectPath = beforeRender(route);
    if (redirectPath && redirectPath !== currentPath) {
      // เปลี่ยน hash → hashchange จะเรียก renderCurrentRoute อีกรอบด้วยหน้าใหม่
      window.location.hash = `#${redirectPath}`;
      return;
    }

    contentElement.innerHTML = '';
    document.documentElement.scrollTop = 0;
    afterRender(route, currentPath);
    try {
      await route.render(contentElement, match ? match.params : {}, context);
    } catch (error) {
      console.error(error);
      contentElement.textContent =
        'เกิดข้อผิดพลาดในการเปิดหน้านี้ กรุณาลองใหม่ หรือแจ้งผู้ดูแลระบบ';
    }
  };
  window.addEventListener('hashchange', renderCurrentRoute);
  renderCurrentRoute();
  return { rerender: renderCurrentRoute };
}
