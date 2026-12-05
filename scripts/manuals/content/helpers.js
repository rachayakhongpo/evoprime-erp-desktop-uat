/**
 * ตัวช่วยเขียนขั้นตอนในคู่มือ (ใช้ในไฟล์เนื้อหาแต่ละตำแหน่ง)
 */

/** วันที่ไทยวันนี้ + n วัน รูปแบบ YYYY-MM-DD (ใส่ช่อง input type=date) */
export function dateAfter(days = 0) {
  const date = new Date(Date.now() + 7 * 36e5 + days * 864e5);
  return date.toISOString().slice(0, 10);
}

/** เลือกตัวเลือกที่ index (1 = ตัวแรกหลัง "เลือก...") ของ select */
export async function pick(page, selector, index = 1) {
  // ไม่มีตัวเลือก/เลือกไม่ได้ → ข้าม (ภาพจะแสดงช่องว่างแทน ไม่ทำให้ทั้งบทล้ม)
  await page
    .locator(`${selector} >> visible=true`)
    .first()
    .selectOption({ index })
    .catch(() => {});
}

/** เลือกตัวเลือกที่ข้อความมีคำนี้ */
export async function pickText(page, selector, text) {
  const select = page.locator(selector).first();
  const value = await select.evaluate(
    (element, wanted) =>
      [...element.options].find((option) => option.textContent.includes(wanted))?.value,
    text
  );
  if (value === undefined) throw new Error(`ไม่มีตัวเลือก "${text}"`);
  await select.selectOption(value);
}

/** selector ช่องกรอกจากป้ายกำกับ/placeholder (ตัวอย่าง: field('วันที่คาดรับ')) */
export const field = (text) =>
  `:is(input, select, textarea):is([aria-label*="${text}"], [placeholder*="${text}"])`;

/** selector ปุ่มจากข้อความบนปุ่ม */
export const button = (text) => `#app :is(a, button):has-text("${text}")`;

/** selector ลิงก์ที่ไปหน้า (href ขึ้นต้นด้วย) */
export const link = (hrefPrefix) => `a[href^="${hrefPrefix}"]`;

/** หาลิงก์แรกที่ขึ้นต้นด้วย hrefPrefix แล้วคืน hash ของมัน (ไม่มี = null) */
export async function firstHref(page, hrefPrefix) {
  return page
    .locator(link(hrefPrefix))
    .first()
    .getAttribute('href', { timeout: 2000 })
    .catch(() => null);
}
