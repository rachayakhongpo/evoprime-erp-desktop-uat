import { desktopGroupsFor } from './desktop-navigation.js';
import { matchRoute, startRouter } from './router.js';
import { profileForRoute } from './assigned-role-access.js';
/**
 * จุดเริ่มต้นของเว็บแอป
 * ทำอะไร: วางโครงหน้าจอ → โหลดสถานะ login → (ถ้ากลับมาจากลิงก์ลืมรหัสผ่าน พาไปหน้าตั้งรหัสใหม่)
 *         → เริ่ม router พร้อมด่านตรวจสิทธิ์ → วาดหน้าใหม่ทุกครั้งที่ login/logout
 * เกี่ยวกับใคร: ทุกคน (ทุกหน้าเริ่มจากไฟล์นี้)
 * กติกาสำคัญ: หน้าใหม่ให้เพิ่มใน routes.js เท่านั้น ไม่เขียนเงื่อนไขหน้าในไฟล์นี้
 */
import '../shared/ui/base.css';
import { isSupabaseConfigured } from '../shared/api/supabase-client.js';
import { createAppContext } from './app-context.js';
import { ACCESS, decideRedirect } from './auth/access-control.js';
import { isRecoveryReturn, parseAuthLink, RESET_PASSWORD_PATH } from './auth/password-recovery.js';
import { renderLayout } from './layout.js';
import { accentColorFor } from '../shared/constants/position-theme.js';
import { observePageSearch } from '../shared/ui/page-search.js';
import { visibleMasterDataEntities } from '../modules/settings/settings-page.js';
import { ROUTES, NOT_FOUND_ROUTE } from './routes.js';

async function startApp() {
  const appElement = document.getElementById('app');
  const { contentElement, updateNavigation } = renderLayout(
    appElement,
    ROUTES,
    visibleMasterDataEntities,
    async () => {
      const result = await context.authService.signOut();
      if (!result.ok) window.alert(result.errorMessage);
    }
  );

  if (!isSupabaseConfigured()) {
    contentElement.textContent =
      'ตั้งค่า Supabase Sandbox ให้ครบและให้ Project Reference ตรงกับ URL — ดู docs/UAT-DEVELOPMENT-TH.md';
    return;
  }

  const context = createAppContext();
  // ลิงก์แบบ token_hash จากอีเมล (เชิญพนักงาน/ลืมรหัสผ่าน) → ยืนยันก่อนเพื่อให้ได้ session ของเจ้าของลิงก์
  const authLink = parseAuthLink(window.location.search);
  let linkErrorMessage = null;
  if (authLink) {
    const code = new URLSearchParams(window.location.search).get('code');
    const verified =
      authLink.tokenHash && authLink.type
        ? await context.authService.verifyEmailLink(authLink.tokenHash, authLink.type)
        : code
          ? await context.authService.exchangeRecoveryCode(code)
          : null;
    if (!verified?.data?.session)
      linkErrorMessage =
        'ลิงก์หมดอายุหรือเปิดจากเบราว์เซอร์อื่น กรุณาขอลิงก์ใหม่ที่ “ลืมรหัสผ่าน?”';
  }
  await context.sessionStore.initialize();

  // เปิดหน้าตั้งรหัสหลังยืนยันลิงก์สำเร็จ
  // → ลบ query ออกจาก URL (กันกดรีเฟรชซ้ำ) แล้วไปหน้าตั้งรหัสผ่านใหม่
  if (isRecoveryReturn(window.location.search)) {
    window.history.replaceState(
      null,
      '',
      `${window.location.pathname}#${linkErrorMessage ? '/login' : RESET_PASSWORD_PATH}`
    );
    if (linkErrorMessage) window.alert(linkErrorMessage);
  }

  observePageSearch(contentElement);
  const router = startRouter({
    routes: ROUTES,
    notFoundRoute: NOT_FOUND_ROUTE,
    contentElement,
    context,
    beforeRender: (route, path) => {
      const state = context.sessionStore.getState();
      if (!state.profile) return decideRedirect(route, state);
      if (profileForRoute(state, route, path)) return null;
      const redirect = decideRedirect(route, state);
      if (redirect) return redirect;
      if (route.pattern === '/') {
        const tasks = matchRoute('/tasks', ROUTES).route;
        if (profileForRoute(state, tasks, '/tasks')) return '/tasks';
        const groups = desktopGroupsFor(state.profile, ROUTES, visibleMasterDataEntities);
        return groups[0]?.items[0]?.[1] ?? '/settings/account';
      }
      return '/no-access';
    },
    contextForRoute: (route, path) => ({
      ...context,
      sessionStore: {
        ...context.sessionStore,
        getState() {
          const state = context.sessionStore.getState();
          return { ...state, profile: profileForRoute(state, route, path) ?? state.profile };
        },
      },
    }),
    // เมนูล่างแสดงเฉพาะหน้างานของพนักงาน (ไม่แสดงในหน้า login / ยังไม่มีสิทธิ์)
    afterRender: (route, path) => {
      const { profile } = context.sessionStore.getState();
      updateNavigation({
        visible: (route.access ?? ACCESS.STAFF) === ACCESS.STAFF,
        path,
        accentColor: accentColorFor(profile?.realPositionCode),
        positionCode: profile?.positionCode,
        profile,
      });
    },
  });
  context.sessionStore.subscribe(({ profile }, change) => {
    if (change !== 'name') return router.rerender();
    const label = document.querySelector('.desktop-profile');
    if (label) {
      label.textContent = profile.fullName;
      label.title = profile.fullName;
    }
  });
}

startApp().catch((error) => {
  console.error(error);
  document.getElementById('app').textContent =
    'เปิดระบบไม่สำเร็จ กรุณาโหลดหน้าใหม่ หรือแจ้งผู้ดูแลระบบ';
});
