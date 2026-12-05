/**
 * ถ่ายภาพหน้าจอจริงของแอปสำหรับคู่มือ (Playwright) + วงกลม/ลูกศรชี้ปุ่มที่ต้องแตะ
 * ทำอะไร:
 *   - เปิดแอปที่ build แล้ว (vite preview) ในเบราว์เซอร์ขนาดมือถือ 390px (หรือแท็บเล็ต 820px)
 *   - ต่อ /rest/v1 เข้าฐานข้อมูลตัวอย่างผ่าน rest-bridge.js (RLS ทำงานจริงตามตำแหน่งของผู้ใช้)
 *   - Auth / Storage / Edge Function จำลอง (ไม่มีการเรียก Supabase จริงเลย — URL ปลอมตอน build)
 *   - แต่ละขั้น: ไปหน้า → ทำตามขั้น → วงกลมสีแดง + ลูกศร + เลขขั้น ที่ปุ่มที่ต้องแตะ → ถ่ายภาพ (JPEG)
 */
import { createRequire } from 'node:module';
import { join } from 'node:path';

// Playwright: ใช้ตัวที่ติดตั้งในเครื่อง (npm i -g playwright && npx playwright install chromium) — ไม่ใส่ใน package.json
// เพื่อไม่ให้ npm install ของทุกคนต้องโหลดเบราว์เซอร์ ~150 MB
const { chromium } = createRequire(import.meta.url)('playwright');

export const VIEWPORTS = {
  phone: { width: 390, height: 844 },
  tablet: { width: 820, height: 1180 },
};

// รูปแนบตัวอย่าง (แทนรูปใบเสร็จ/รูปถ่ายหน้างานใน Storage)
const SAMPLE_IMAGE = `<svg xmlns="http://www.w3.org/2000/svg" width="480" height="360">
  <rect width="100%" height="100%" fill="#e9e6f5"/>
  <text x="50%" y="50%" font-size="32" text-anchor="middle" fill="#5b4b9a" font-family="sans-serif">รูปตัวอย่าง</text>
</svg>`;

export async function createCaptureSession({
  appUrl,
  supabaseUrl,
  bridge,
  user,
  outDir,
  viewport = 'phone',
}) {
  const browser = await chromium.launch();
  const context = await browser.newContext({
    viewport: VIEWPORTS[viewport],
    deviceScaleFactor: 2,
    locale: 'th-TH',
    timezoneId: 'Asia/Bangkok',
    userAgent: `Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) คู่มือ ERP (${user.positionCode})`,
  });
  const page = await context.newPage();
  page.setDefaultTimeout(6000);
  const errors = [];
  page.on('pageerror', (error) => errors.push(error.message));
  page.on('dialog', (dialog) =>
    dialog.type() === 'prompt'
      ? dialog.accept(user.promptAnswer ?? 'ตัวอย่างเหตุผล')
      : dialog.accept()
  );
  const projectRef = new URL(supabaseUrl).hostname.split('.')[0];
  const now = Math.floor(Date.now() / 1000);
  const session = {
    access_token: `sample-${user.id}`,
    token_type: 'bearer',
    expires_in: 36000,
    expires_at: now + 36000,
    refresh_token: 'sample-refresh',
    user: {
      id: user.id,
      email: user.email,
      aud: 'authenticated',
      role: 'authenticated',
      app_metadata: {},
      user_metadata: {},
    },
  };
  let signedIn = user.startSignedIn !== false;
  await context.addInitScript(
    ({ key, value, enabled }) => {
      if (enabled && !sessionStorage.getItem('manual-signed-out'))
        localStorage.setItem(key, JSON.stringify(value));
    },
    { key: `sb-${projectRef}-auth-token`, value: session, enabled: signedIn }
  );

  await context.route(`${supabaseUrl}/auth/v1/**`, (route) => {
    const url = route.request().url();
    if (url.includes('/logout')) return route.fulfill({ status: 204, body: '' });
    if (url.includes('/recover') || url.includes('/otp'))
      return route.fulfill({ status: 200, contentType: 'application/json', body: '{}' });
    if (url.includes('/user'))
      return route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify(session.user),
      });
    signedIn = true;
    return route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify(session),
    });
  });
  await context.route(`${supabaseUrl}/rest/v1/**`, async (route) => {
    const request = route.request();
    let body = null;
    try {
      body = request.postDataJSON();
    } catch {
      body = null;
    }
    const result = await bridge.handle({
      method: request.method(),
      url: request.url(),
      headers: request.headers(),
      body,
      userId: user.id,
    });
    await route.fulfill({
      status: result.status,
      contentType: 'application/json',
      headers: { ...(result.headers ?? {}), 'access-control-expose-headers': 'content-range' },
      body:
        result.body === null || result.body === undefined ? 'null' : JSON.stringify(result.body),
    });
  });
  await context.route(`${supabaseUrl}/storage/v1/**`, async (route) => {
    const url = route.request().url();
    if (url.includes('/object/sign/')) {
      const payload = route.request().postDataJSON() ?? {};
      const paths = payload.paths ?? [];
      return route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify(
          paths.map((path) => ({
            path,
            signedURL: `/sample-image/${encodeURIComponent(path)}`,
            error: null,
          }))
        ),
      });
    }
    if (url.includes('/sample-image/') || url.includes('/object/'))
      return route.fulfill({
        status: 200,
        contentType: 'application/json',
        body: JSON.stringify({ Key: 'sample' }),
      });
    return route.fulfill({ status: 200, contentType: 'application/json', body: '{}' });
  });
  await context.route('**/sample-image/**', (route) =>
    route.fulfill({ status: 200, contentType: 'image/svg+xml', body: SAMPLE_IMAGE })
  );
  await context.route(`${supabaseUrl}/functions/v1/**`, (route) =>
    route.fulfill({
      status: 200,
      contentType: 'application/json',
      body: JSON.stringify({ ok: true, sent: 0, user_id: 'sample' }),
    })
  );

  let shotIndex = 0;

  async function settle() {
    await page.waitForLoadState('networkidle').catch(() => {});
    await page.waitForTimeout(350);
  }

  async function go(hash) {
    await page.goto(`${appUrl}/${hash.startsWith('#') ? hash : `#${hash}`}`);
    await settle();
  }

  async function clearMarks() {
    await page.evaluate(() =>
      document.querySelectorAll('[data-manual-mark]').forEach((node) => node.remove())
    );
  }

  // วงกลม + ลูกศร + เลข ชี้ที่ปุ่ม (ไม่บังข้อความบนปุ่ม)
  async function mark(selector, label) {
    const locator = page.locator(selector).first();
    // เลื่อนให้ปุ่มอยู่กลางจอ (ไม่ถูกแถบปุ่มบันทึก/เมนูล่างที่ลอยอยู่บัง)
    await locator.evaluate((element) =>
      element.scrollIntoView({ block: 'center', inline: 'nearest' })
    );
    await page.waitForTimeout(150);
    const box = await locator.boundingBox();
    if (!box) throw new Error(`หาไม่เจอบนหน้าจอ: ${selector}`);
    await page.evaluate(
      ({ box, label }) => {
        const pad = 6;
        const ring = document.createElement('div');
        ring.dataset.manualMark = '1';
        Object.assign(ring.style, {
          position: 'fixed',
          left: `${box.x - pad}px`,
          top: `${box.y - pad}px`,
          width: `${box.width + pad * 2}px`,
          height: `${box.height + pad * 2}px`,
          border: '4px solid #e53935',
          borderRadius: '16px',
          zIndex: 99999,
          pointerEvents: 'none',
          boxShadow: '0 0 0 4px rgba(229,57,53,.25)',
        });
        const badge = document.createElement('div');
        badge.dataset.manualMark = '1';
        badge.textContent = label;
        const below = box.y < window.innerHeight / 2;
        const badgeX = Math.min(Math.max(box.x + box.width / 2 - 18, 8), window.innerWidth - 44);
        const badgeY = below ? box.y + box.height + pad + 46 : box.y - pad - 82;
        Object.assign(badge.style, {
          position: 'fixed',
          left: `${badgeX}px`,
          top: `${badgeY}px`,
          width: '36px',
          height: '36px',
          borderRadius: '50%',
          background: '#e53935',
          color: '#fff',
          font: '700 18px sans-serif',
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          zIndex: 99999,
          pointerEvents: 'none',
        });
        const arrow = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
        arrow.dataset.manualMark = '1';
        const startX = badgeX + 18;
        const startY = below ? badgeY : badgeY + 36;
        const endY = below ? box.y + box.height + pad + 4 : box.y - pad - 4;
        Object.assign(arrow.style, {
          position: 'fixed',
          left: 0,
          top: 0,
          zIndex: 99999,
          pointerEvents: 'none',
        });
        arrow.setAttribute('width', window.innerWidth);
        arrow.setAttribute('height', window.innerHeight);
        arrow.innerHTML = `<defs><marker id="manual-head" markerWidth="8" markerHeight="8" refX="4" refY="4" orient="auto">
            <path d="M0,0 L8,4 L0,8 z" fill="#e53935"/></marker></defs>
          <line x1="${startX}" y1="${startY}" x2="${startX}" y2="${endY}" stroke="#e53935" stroke-width="4" marker-end="url(#manual-head)"/>`;
        document.body.append(ring, arrow, badge);
      },
      { box, label: String(label) }
    );
  }

  /**
   * ถ่าย 1 ภาพ · options.tap = selector ปุ่มที่ต้องแตะ (วงกลม) · options.label = เลขบนวงกลม
   * คืน path ของภาพ
   */
  async function shot(name, { tap = null, label = '1', fullPage = false } = {}) {
    await clearMarks();
    if (tap) await mark(tap, label);
    else await page.evaluate(() => window.scrollTo(0, 0)).catch(() => {});
    shotIndex += 1;
    const file = join(outDir, `${String(shotIndex).padStart(3, '0')}-${name}.jpg`);
    await page.screenshot({ path: file, type: 'jpeg', quality: 72, fullPage });
    await clearMarks();
    return file;
  }

  async function tap(selector) {
    await page.locator(selector).first().click();
    await settle();
  }

  async function signOutForLogin() {
    if (!page.url().startsWith(appUrl)) await go('#/login');
    await page.evaluate(() => {
      sessionStorage.setItem('manual-signed-out', '1');
      Object.keys(localStorage)
        .filter((key) => key.startsWith('sb-'))
        .forEach((key) => localStorage.removeItem(key));
    });
    // โหลดหน้าใหม่ให้แอปลืม session ที่ค้างในหน่วยความจำ
    await page.reload();
    await settle();
  }

  return {
    page,
    errors,
    go,
    shot,
    tap,
    settle,
    signOutForLogin,
    close: () => browser.close(),
  };
}
