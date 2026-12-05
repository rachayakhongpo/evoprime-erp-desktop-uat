/**
 * แม่แบบ HTML ของคู่มือ (แปลงเป็น PDF A4 ด้วย Chromium ฝั่งสคริปต์ — ไม่ได้พิมพ์จากเบราว์เซอร์ผู้ใช้)
 * โครงเล่ม: ปก → สารบัญ (มีเลขหน้า) → บทเนื้อหา (ขั้นตอนทีละแตะ + ภาพ) → ใครอนุมัติอะไร → LINE → ข้อผิดพลาดที่พบบ่อย → คำศัพท์
 * ฟอนต์: Noto Sans Thai (ฝังในไฟล์ PDF จาก @fontsource/noto-sans-thai) · ตัวอักษรเนื้อหา 11pt อ่านชัดบนกระดาษ A4
 */
import { pathToFileURL } from 'node:url';

const escapeHtml = (value) =>
  String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');

// **ตัวหนา** ในข้อความขั้นตอน → <strong>
const richText = (value) => escapeHtml(value).replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>');

const table = (headers, rows) => `
  <table>
    <thead><tr>${headers.map((header) => `<th>${escapeHtml(header)}</th>`).join('')}</tr></thead>
    <tbody>${rows.map((row) => `<tr>${row.map((cell) => `<td>${richText(cell)}</td>`).join('')}</tr>`).join('')}</tbody>
  </table>`;

function renderStep(step, index) {
  const number = `<div class="step-number">${index + 1}</div>`;
  const text = `<div class="step-text">${richText(step.text)}${
    step.tip ? `<div class="tip">💡 ${richText(step.tip)}</div>` : ''
  }</div>`;
  if (!step.image) return `<div class="step text-only">${number}${text}</div>`;
  return `<div class="step ${step.wide ? 'wide' : ''}">
    ${number}
    <img src="${pathToFileURL(step.image).href}" alt="">
    ${text}
  </div>`;
}

/**
 * @param {object} manual เล่มที่ถ่ายภาพแล้ว (ดู build-manuals.js)
 * @param {{ fontCss: string[], version: string, dateText: string, pageNumbers?: Record<string, number> }} options
 */
export function renderManualHtml(manual, { fontCss, version, dateText, pageNumbers = {} }) {
  const sections = [
    ...manual.chapters.map((chapter, index) => ({
      id: `chapter-${index + 1}`,
      title: chapter.title,
    })),
    { id: 'approvals', title: 'ใครต้องอนุมัติอะไร' },
    { id: 'line', title: 'แจ้งเตือน LINE ที่จะได้รับ' },
    { id: 'errors', title: 'ข้อผิดพลาดที่พบบ่อย + วิธีแก้' },
    { id: 'glossary', title: 'คำศัพท์' },
  ];
  const tocRows = sections
    .map(
      (section, index) => `<a class="toc-row" href="#${section.id}">
        <span>${index + 1}. ${escapeHtml(section.title)}</span><span class="dots"></span>
        <span>${pageNumbers[section.id] ?? ''}</span></a>`
    )
    .join('');
  const chapterHtml = manual.chapters
    .map(
      (chapter, index) => `
      <section class="chapter" id="chapter-${index + 1}">
        <h1><span class="marker">บทที่ ${index + 1}</span> ${escapeHtml(chapter.title)}</h1>
        ${chapter.intro ? `<p class="intro">${richText(chapter.intro)}</p>` : ''}
        ${chapter.steps.map(renderStep).join('')}
      </section>`
    )
    .join('');
  const base = manual.chapters.length;
  return `<!doctype html>
<html lang="th"><head><meta charset="utf-8">
${fontCss.map((href) => `<link rel="stylesheet" href="${href}">`).join('\n')}
<style>
  @page { size: A4; margin: 16mm 15mm 18mm; }
  * { box-sizing: border-box; }
  body { font-family: 'Noto Sans Thai', sans-serif; font-size: 11pt; line-height: 1.6; color: #1f2340; margin: 0; }
  h1 { font-size: 18pt; color: #2d3250; border-bottom: 3px solid #7b5ea7; padding-bottom: 4pt; margin: 0 0 10pt; }
  h1 .marker { display: block; font-size: 10pt; color: #7b5ea7; letter-spacing: .5pt; }
  h2 { font-size: 13pt; color: #2d3250; margin: 14pt 0 6pt; }
  .cover { height: 255mm; display: flex; flex-direction: column; justify-content: center; page-break-after: always; }
  .cover .brand { color: #7b5ea7; font-weight: 700; font-size: 13pt; }
  .cover .title { font-size: 30pt; font-weight: 700; line-height: 1.25; margin: 6pt 0 2pt; color: #2d3250; }
  .cover .role { font-size: 22pt; font-weight: 700; color: #7b5ea7; }
  .cover .meta { margin-top: 24pt; color: #555b7a; }
  .cover .notice { margin-top: 30pt; padding: 10pt 12pt; border-radius: 8pt; background: #f3effa; font-size: 10pt; }
  .toc { page-break-after: always; }
  .toc-row { display: flex; gap: 6pt; color: inherit; text-decoration: none; padding: 3pt 0; font-size: 12pt; }
  .toc-row .dots { flex: 1; border-bottom: 1px dotted #aab; margin-bottom: 6pt; }
  .chapter { page-break-before: always; }
  .intro { background: #f6f7fb; border-left: 4px solid #7b5ea7; padding: 6pt 10pt; border-radius: 4pt; }
  .duties li { margin-bottom: 3pt; }
  .step { display: grid; grid-template-columns: 22pt 48mm 1fr; gap: 10pt; align-items: start;
          margin: 10pt 0; page-break-inside: avoid; }
  .step.wide { grid-template-columns: 22pt 1fr; }
  .step.wide img { grid-column: 2; width: 100%; max-height: 110mm; object-fit: contain; object-position: left top; }
  .step.wide .step-text { grid-column: 2; }
  .step.text-only { grid-template-columns: 22pt 1fr; }
  .step img { width: 48mm; border: 1px solid #d5d8e6; border-radius: 8pt; }
  .step-number { width: 20pt; height: 20pt; border-radius: 50%; background: #2d3250; color: #fff;
                 font-weight: 700; font-size: 10pt; display: flex; align-items: center; justify-content: center; }
  .step-text { padding-top: 1pt; }
  .tip { margin-top: 6pt; background: #fff8e6; border-radius: 6pt; padding: 5pt 8pt; font-size: 10pt; }
  table { width: 100%; border-collapse: collapse; margin: 6pt 0 12pt; font-size: 10pt; page-break-inside: auto; }
  tr { page-break-inside: avoid; }
  th { background: #2d3250; color: #fff; text-align: left; padding: 5pt 6pt; }
  td { border-bottom: 1px solid #e2e4ee; padding: 5pt 6pt; vertical-align: top; }
  .muted { color: #6b7090; font-size: 10pt; }
</style></head>
<body>
  <section class="cover">
    <div class="brand">ERP 2.0 · Evoprime</div>
    <div class="title">คู่มือการใช้งาน</div>
    <div class="role">ตำแหน่ง${escapeHtml(manual.title)}</div>
    <div class="meta">เวอร์ชันระบบ ${escapeHtml(version)} · จัดทำ ${escapeHtml(dateText)}</div>
    <div class="notice">ภาพหน้าจอทุกภาพถ่ายจากระบบจริงด้วย <strong>ข้อมูลตัวอย่าง</strong> (ชื่อคน ลูกค้า สาร และตัวเลขสมมติทั้งหมด)
      · วงกลมสีแดงพร้อมเลข = ปุ่มที่ต้องแตะในขั้นนั้น · หน้าจอจริงของคุณอาจมีรายการมากกว่า/น้อยกว่าในภาพ</div>
  </section>
  <section class="toc">
    <h1>สารบัญ</h1>
    ${tocRows}
  </section>
  ${chapterHtml}
  <section class="chapter" id="approvals">
    <h1><span class="marker">บทที่ ${base + 1}</span> ใครต้องอนุมัติอะไร</h1>
    <p class="intro">งานที่ต้องมีคนอนุมัติ ระบบบันทึกชื่อ เวลา และอุปกรณ์ของผู้อนุมัติทุกครั้ง · ผู้อนุมัติเห็นงานเป็นการ์ดใน "งานของฉัน"</p>
    ${table(['เรื่อง', 'ใครทำ/ขอ', 'ใครอนุมัติ'], manual.approvals)}
  </section>
  <section class="chapter" id="line">
    <h1><span class="marker">บทที่ ${base + 2}</span> แจ้งเตือน LINE ที่จะได้รับ</h1>
    <p class="intro">${richText(manual.lineIntro)}</p>
    ${manual.lineRows.length ? table(['เหตุการณ์', 'ส่งเข้ากลุ่ม'], manual.lineRows) : '<p>ตำแหน่งนี้ไม่ได้อยู่ในกลุ่มแจ้งเตือน LINE — ดูงานจากการ์ด "งานของฉัน" และกระดิ่งในแอป</p>'}
    <p class="muted">ข้อความ LINE ไม่มีชื่อสารจริง (แสดงเป็น Code เช่น M-0001) · แตะลิงก์ในข้อความเพื่อเปิดเอกสารในแอป</p>
  </section>
  <section class="chapter" id="errors">
    <h1><span class="marker">บทที่ ${base + 3}</span> ข้อผิดพลาดที่พบบ่อย + วิธีแก้</h1>
    ${table(['อาการ / ข้อความที่เห็น', 'สาเหตุ และวิธีแก้'], manual.errors)}
  </section>
  <section class="chapter" id="glossary">
    <h1><span class="marker">บทที่ ${base + 4}</span> คำศัพท์</h1>
    ${table(['คำ', 'ความหมาย'], manual.glossary)}
  </section>
</body></html>`;
}

export const SECTION_IDS = (manual) => [
  ...manual.chapters.map((_, index) => ({
    id: `chapter-${index + 1}`,
    marker: `บทที่ ${index + 1}`,
  })),
  { id: 'approvals', marker: `บทที่ ${manual.chapters.length + 1}` },
  { id: 'line', marker: `บทที่ ${manual.chapters.length + 2}` },
  { id: 'errors', marker: `บทที่ ${manual.chapters.length + 3}` },
  { id: 'glossary', marker: `บทที่ ${manual.chapters.length + 4}` },
];
