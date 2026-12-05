/**
 * สร้างคู่มืออบรมแยกตามตำแหน่ง (PDF ภาษาไทย A4 + ภาพหน้าจอจริงจากข้อมูลตัวอย่าง) — npm run manuals
 * ขั้นตอน:
 *   1) ฐานข้อมูลตัวอย่าง: PostgreSQL ชั่วคราว + migration ทุกไฟล์ + เดินขั้นตอนจริงครบวงจร + เปลี่ยนเป็นชื่อตัวอย่าง
 *      (scripts/manuals/prepare-sample-db.sh)
 *   2) build แอปด้วย URL Supabase ปลอม (ไม่มีทางเรียก Supabase จริง) → vite preview
 *   3) ถ่ายภาพทุกขั้นของแต่ละเล่มตามลำดับงานจริง (วางแผน → จัดซื้อ → ... → บัญชี) ผ่าน rest-bridge.js (RLS จริง)
 *   4) ประกอบ HTML → PDF ด้วย Chromium (2 รอบ: รอบแรกหาเลขหน้าให้สารบัญด้วย pdftotext ถ้ามี)
 *   ผลลัพธ์: docs/manuals/<code>.pdf (แอปคัดลอกไปเสิร์ฟที่ /manuals/<code>.pdf ตอน build)
 * ตัวเลือก: --only=warehouse,qc (ถ่ายเฉพาะบางเล่ม — ข้อมูลอาจไม่ครบเพราะไม่ได้เดินขั้นก่อนหน้า) · --keep-db (ไม่ปิดฐานข้อมูล)
 * ต้องมี: PostgreSQL 15+ · Playwright + Chromium (npx playwright install chromium) · pdftotext (ถ้าต้องการเลขหน้าในสารบัญ)
 */
import { execFileSync, spawn } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createCaptureSession } from './capture.js';
import { createRestBridge } from './rest-bridge.js';
import { renderManualHtml, SECTION_IDS } from './pdf-template.js';
import { MANUALS } from './content/index.js';
import { COMMON_ERRORS, COMMON_GLOSSARY, ROLE_LINE_GROUPS } from './content/common.js';

const REPO_DIR = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const WORK_DIR = join(REPO_DIR, '.manuals-build');
const DB_DIR = join(WORK_DIR, 'pg');
const DB_PORT = 54331;
const APP_PORT = 4180;
const FAKE_SUPABASE_URL = 'https://samplemanuals.supabase.co';
const OUTPUT_DIR = join(REPO_DIR, 'docs/manuals');
const args = Object.fromEntries(
  process.argv.slice(2).map((argument) => {
    const [key, value = 'true'] = argument.replace(/^--/, '').split('=');
    return [key, value];
  })
);
const only = args.only ? args.only.split(',') : null;
const packageJson = JSON.parse(readFileSync(join(REPO_DIR, 'package.json'), 'utf8'));
const { chromium } = createRequire(import.meta.url)('playwright');

const log = (text) => console.log(text);

function prepareDatabase() {
  log('━━ 1) ฐานข้อมูลตัวอย่าง');
  execFileSync(
    'bash',
    [join(REPO_DIR, 'scripts/manuals/prepare-sample-db.sh'), 'start', DB_DIR, String(DB_PORT)],
    {
      stdio: 'inherit',
    }
  );
}

function stopDatabase() {
  execFileSync('bash', [join(REPO_DIR, 'scripts/manuals/prepare-sample-db.sh'), 'stop', DB_DIR], {
    stdio: 'inherit',
  });
}

async function startApp() {
  log('━━ 2) build แอป (URL Supabase ปลอม)');
  const appDir = join(WORK_DIR, 'app');
  execFileSync(
    'npx',
    ['vite', 'build', '--outDir', appDir, '--emptyOutDir', '--logLevel', 'error'],
    {
      cwd: REPO_DIR,
      stdio: 'inherit',
      env: {
        ...process.env,
        VITE_SUPABASE_URL: FAKE_SUPABASE_URL,
        VITE_SUPABASE_PUBLISHABLE_KEY: 'sample-key',
      },
    }
  );
  const preview = spawn(
    'npx',
    ['vite', 'preview', '--outDir', appDir, '--port', String(APP_PORT), '--strictPort'],
    {
      cwd: REPO_DIR,
      stdio: 'ignore',
    }
  );
  for (let attempt = 0; attempt < 50; attempt += 1) {
    try {
      const response = await fetch(`http://localhost:${APP_PORT}/`);
      if (response.ok) return preview;
    } catch {
      /* ยังไม่พร้อม */
    }
    await new Promise((done) => setTimeout(done, 200));
  }
  throw new Error('เปิด vite preview ไม่ได้');
}

async function captureManual(manual, bridge) {
  const shotDir = join(WORK_DIR, 'shots', manual.code);
  rmSync(shotDir, { recursive: true, force: true });
  mkdirSync(shotDir, { recursive: true });
  const user = {
    id: manual.userId,
    email: `${manual.code}@example.com`,
    positionCode: manual.code,
    promptAnswer: manual.promptAnswer,
  };
  const sessions = {};
  const sessionFor = async (viewport) => {
    sessions[viewport] ??= await createCaptureSession({
      appUrl: `http://localhost:${APP_PORT}`,
      supabaseUrl: FAKE_SUPABASE_URL,
      bridge,
      user,
      outDir: shotDir,
      viewport,
    });
    return sessions[viewport];
  };
  const failures = [];
  const chapters = [];
  for (const chapter of manual.chapters) {
    const steps = [];
    const viewport = chapter.viewport ?? 'phone';
    const session = await sessionFor(viewport);
    let shotNumber = 0;
    const helpers = {
      session,
      page: session.page,
      user,
      admin: bridge.adminQuery,
      note: (text, tip) => steps.push({ text, tip }),
      // ถ่ายภาพ 1 ขั้น: tap = ปุ่มที่ต้องแตะ (วงกลม) · click = แตะต่อหลังถ่าย · fill = { selector: value } ก่อนถ่าย
      step: async (
        text,
        { tap = null, click = false, fill = null, tip = null, fullPage = false } = {}
      ) => {
        try {
          for (const [selector, value] of Object.entries(fill ?? {}))
            await session.page.fill(selector, value);
          shotNumber += 1;
          const image = await session.shot(`${chapters.length + 1}-${shotNumber}`, {
            tap,
            label: String(steps.length + 1),
            fullPage,
          });
          steps.push({ text, tip, image, wide: viewport === 'tablet' });
          if (click && tap) await session.tap(tap);
        } catch (error) {
          failures.push(
            `${manual.code} · ${chapter.title} · "${text.slice(0, 40)}": ${error.message.split('\n')[0]}`
          );
          steps.push({ text, tip });
        }
      },
      go: (hash) => session.go(hash),
    };
    try {
      await chapter.run(helpers);
    } catch (error) {
      failures.push(`${manual.code} · ${chapter.title}: ${error.message.split('\n')[0]}`);
    }
    chapters.push({ title: chapter.title, intro: chapter.intro, steps });
  }
  const pageErrors = Object.values(sessions).flatMap((session) => session.errors);
  for (const session of Object.values(sessions)) await session.close();
  return { chapters, failures, pageErrors };
}

async function lineRowsFor(bridge, code) {
  const groups = ROLE_LINE_GROUPS[code] ?? [];
  if (!groups.length) return [];
  const rows = await bridge.adminQuery(
    `select rule.description, string_agg(line_group.name, ', ' order by line_group.sort_order) as group_names
     from public.notification_rules as rule
     join public.notification_rule_groups as rule_group on rule_group.event_type = rule.event_type
     join public.line_groups as line_group on line_group.id = rule_group.line_group_id
     where rule.kind = 'instant' and line_group.code = any($1)
     group by rule.event_type, rule.description, rule.sort_order order by rule.sort_order`,
    [groups]
  );
  return rows.map((row) => [row.description, row.group_names]);
}

async function lineGroupNames(bridge, code) {
  const groups = ROLE_LINE_GROUPS[code] ?? [];
  if (!groups.length) return '';
  const rows = await bridge.adminQuery(
    'select name from public.line_groups where code = any($1) order by sort_order',
    [groups]
  );
  return rows.map((row) => row.name).join(' · ');
}

async function renderPdf(browser, manual, captured, extras) {
  const fontDir = join(REPO_DIR, 'node_modules/@fontsource/noto-sans-thai');
  const fontCss = ['400.css', '700.css'].map((file) => pathToFileURL(join(fontDir, file)).href);
  const today = new Date();
  const dateText = today.toLocaleDateString('th-TH', {
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  });
  const data = { ...manual, ...captured, ...extras };
  const htmlFile = join(WORK_DIR, `${manual.code}.html`);
  const pdfFile = join(OUTPUT_DIR, `${manual.code}.pdf`);
  const page = await browser.newPage();
  const footer = `<div style="width:100%;font-size:8pt;color:#888;padding:0 15mm;display:flex;justify-content:space-between;font-family:sans-serif">
      <span>ERP 2.0 · v${packageJson.version}</span><span><span class="pageNumber"></span> / <span class="totalPages"></span></span></div>`;
  const render = async (pageNumbers) => {
    writeFileSync(
      htmlFile,
      renderManualHtml(data, { fontCss, version: packageJson.version, dateText, pageNumbers })
    );
    await page.goto(pathToFileURL(htmlFile).href, { waitUntil: 'networkidle' });
    await page.evaluate(() => document.fonts.ready);
    await page.pdf({
      path: pdfFile,
      format: 'A4',
      printBackground: true,
      displayHeaderFooter: true,
      headerTemplate: '<span></span>',
      footerTemplate: footer,
      margin: { top: '16mm', bottom: '18mm', left: '15mm', right: '15mm' },
    });
  };
  await render({});
  // รอบ 2: หาเลขหน้าของแต่ละบทจากข้อความ "บทที่ N" ใน PDF รอบแรก (ต้องมี pdftotext)
  try {
    const pages = execFileSync('pdftotext', ['-layout', pdfFile, '-'], { encoding: 'utf8' }).split(
      '\f'
    );
    const pageNumbers = {};
    for (const section of SECTION_IDS(data)) {
      const index = pages.findIndex(
        (text, pageIndex) =>
          pageIndex > 1 && new RegExp(`^\\s*${section.marker}\\s*$`, 'm').test(text)
      );
      if (index >= 0) pageNumbers[section.id] = index + 1;
    }
    await render(pageNumbers);
  } catch {
    log('  (ไม่มี pdftotext — สารบัญไม่มีเลขหน้า แต่แตะลิงก์ได้)');
  }
  await page.close();
  return pdfFile;
}

async function main() {
  mkdirSync(WORK_DIR, { recursive: true });
  mkdirSync(OUTPUT_DIR, { recursive: true });
  if (!args['reuse-db']) prepareDatabase();
  const preview = await startApp();
  const bridge = createRestBridge({
    connectionString: `postgresql://postgres@/manuals?host=${DB_DIR}&port=${DB_PORT}`,
  });
  const allFailures = [];
  const results = [];
  try {
    log('━━ 3) ถ่ายภาพหน้าจอ');
    for (const manual of MANUALS) {
      if (only && !only.includes(manual.code)) continue;
      const captured = await captureManual(manual, bridge);
      const imageCount = captured.chapters.reduce(
        (sum, chapter) => sum + chapter.steps.filter((step) => step.image).length,
        0
      );
      log(
        `  ✓ ${manual.title}: ${imageCount} ภาพ${captured.failures.length ? ` · ขั้นที่ถ่ายไม่ได้ ${captured.failures.length}` : ''}`
      );
      allFailures.push(
        ...captured.failures,
        ...captured.pageErrors.map((error) => `${manual.code} · หน้าเว็บ error: ${error}`)
      );
      results.push({ manual, captured });
    }
    log('━━ 4) สร้าง PDF');
    const browser = await chromium.launch();
    for (const { manual, captured } of results) {
      const groupNames = await lineGroupNames(bridge, manual.code);
      const file = await renderPdf(browser, manual, captured, {
        lineIntro: groupNames
          ? `ตำแหน่งนี้ควรอยู่ในกลุ่ม LINE: **${groupNames}** (ผู้บริหารเชิญเข้ากลุ่ม) · เหตุการณ์ด้านล่างส่งเข้ากลุ่มนั้นอัตโนมัติ — ผู้บริหารเปลี่ยนได้ที่ ตั้งค่า → การแจ้งเตือน LINE`
          : 'ตำแหน่งนี้ไม่ได้อยู่ในกลุ่มแจ้งเตือน LINE',
        lineRows: await lineRowsFor(bridge, manual.code),
        errors: [...manual.errors, ...COMMON_ERRORS],
        glossary: [...manual.glossary, ...COMMON_GLOSSARY],
      });
      log(`  ✓ ${file.replace(`${REPO_DIR}/`, '')}`);
    }
    await browser.close();
  } finally {
    await bridge.close();
    preview.kill();
    if (!args['keep-db']) stopDatabase();
  }
  if (allFailures.length) {
    log(`\n⚠ ขั้นที่ถ่ายภาพไม่ได้ ${allFailures.length} รายการ:`);
    for (const failure of allFailures) log(`  - ${failure}`);
    if (args.strict) process.exit(1);
  }
}

if (!existsSync(join(REPO_DIR, 'node_modules/pg'))) {
  console.error('ต้อง npm install ก่อน');
  process.exit(1);
}
main().catch((error) => {
  console.error(error);
  process.exit(1);
});
