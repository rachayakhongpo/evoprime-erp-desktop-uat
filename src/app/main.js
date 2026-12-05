/**
 * จุดเริ่มต้นของเว็บแอป
 * ทำอะไร: วางโครงหน้าจอ → โหลดสถานะ login → (ถ้ากลับมาจากลิงก์ลืมรหัสผ่าน พาไปหน้าตั้งรหัสใหม่)
 *         → เริ่ม router พร้อมด่านตรวจสิทธิ์ → วาดหน้าใหม่ทุกครั้งที่ login/logout
 * เกี่ยวกับใคร: ทุกคน (ทุกหน้าเริ่มจากไฟล์นี้)
 * กติกาสำคัญ: หน้าใหม่ให้เพิ่มใน routes.js เท่านั้น ไม่เขียนเงื่อนไขหน้าในไฟล์นี้
 */
import '../shared/ui/base.css';
import { isSupabaseConfigured } from '../shared/api/supabase-client.js';
import { secretNoticeFor } from '../shared/api/read-only.js';
import { createAppContext } from './app-context.js';
import { ACCESS, decideRedirect } from './auth/access-control.js';
import { isRecoveryReturn, parseAuthLink, RESET_PASSWORD_PATH } from './auth/password-recovery.js';
import { renderLayout } from './layout.js';
import { accentColorFor } from '../shared/constants/position-theme.js';
import { startRouter } from './router.js';
import { switchViewAs } from './auth/view-as.js';
import { setBusy } from '../shared/ui/form-helpers.js';
import { visibleMasterDataEntities } from '../modules/settings/settings-page.js';
import { ROUTES, NOT_FOUND_ROUTE } from './routes.js';

async function startApp() {
  const appElement = document.getElementById('app');
  const { contentElement, updateNavigation, updateViewAsBanner, updateSecretNotice } = renderLayout(
    appElement,
    ROUTES,
    visibleMasterDataEntities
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
  if (authLink?.tokenHash && authLink.type) {
    const verified = await context.authService.verifyEmailLink(authLink.tokenHash, authLink.type);
    if (!verified.ok)
      linkErrorMessage =
        'ลิงก์ในอีเมลหมดอายุหรือถูกใช้ไปแล้ว — ขอลิงก์ใหม่ที่ "ลืมรหัสผ่าน?" หรือแจ้งผู้บริหาร';
  }
  await context.sessionStore.initialize();

  // กลับมาจากลิงก์ "ลืมรหัสผ่าน": supabase-js แลก ?code= เป็น session แล้วตอน initialize
  // → ลบ query ออกจาก URL (กันกดรีเฟรชซ้ำ) แล้วไปหน้าตั้งรหัสผ่านใหม่
  if (isRecoveryReturn(window.location.search)) {
    window.history.replaceState(
      null,
      '',
      `${window.location.pathname}#${linkErrorMessage ? '/login' : RESET_PASSWORD_PATH}`
    );
    if (linkErrorMessage) window.alert(linkErrorMessage);
  }

  const router = startRouter({
    routes: ROUTES,
    notFoundRoute: NOT_FOUND_ROUTE,
    contentElement,
    context,
    beforeRender: (route) => decideRedirect(route, context.sessionStore.getState()),
    // เมนูล่างแสดงเฉพาะหน้างานของพนักงาน (ไม่แสดงในหน้า login / ยังไม่มีสิทธิ์)
    afterRender: (route, path) => {
      const { profile } = context.sessionStore.getState();
      updateNavigation({
        visible: (route.access ?? ACCESS.STAFF) === ACCESS.STAFF,
        path,
        // ผู้พัฒนาระบบ = สีเทาเสมอ (แม้สลับดูในฐานะฝ่ายอื่น) ให้รู้ว่าเป็นบัญชีอ่านอย่างเดียว
        accentColor: accentColorFor(profile?.isReadOnly ? 'developer' : profile?.positionCode),
        positionCode: profile?.positionCode,
        profile,
      });
      // แถบ "กำลังดูในฐานะ…" (บัญชีสลับมุมมอง) — กด "กลับเป็นตัวเอง" คืนสิทธิ์ตำแหน่งจริงที่ฐานข้อมูล
      updateViewAsBanner(profile, async (button) => {
        setBusy(button, true);
        const result = await switchViewAs(context, null);
        setBusy(button, false);
        if (!result.ok) window.alert(result.errorMessage);
      });
      // ชุด 29: หน้าการเงิน/R&D ของผู้พัฒนาระบบ → แถบแจ้งว่าเป็นความลับ (แทนหน้าเปล่า)
      updateSecretNotice(secretNoticeFor(path, profile?.isReadOnly));
    },
  });
  context.sessionStore.subscribe(() => router.rerender());
}

startApp().catch((error) => {
  console.error(error);
  document.getElementById('app').textContent =
    'เปิดระบบไม่สำเร็จ กรุณาโหลดหน้าใหม่ หรือแจ้งผู้ดูแลระบบ';
});
