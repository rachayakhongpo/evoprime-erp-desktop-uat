/**
 * ตัวช่วยสร้าง element แบบสั้น (แทนการเขียน createElement ซ้ำ ๆ)
 * ตัวอย่าง: element('div', { className: 'card' }, [element('p', { text: 'สวัสดี' })])
 * กติกาสำคัญ: ข้อความใส่ผ่าน text (textContent) เสมอ — ห้ามเอาข้อมูลจากฐานข้อมูลใส่ innerHTML
 *            (กันชื่อสินค้า/หมายเหตุที่มี <script> ทำงานในหน้าเว็บ)
 *            innerHTML ใช้ได้เฉพาะไอคอน SVG ที่เขียนไว้ในโค้ด (icons.js)
 */

/**
 * @param {string} tagName
 * @param {{ className?: string, text?: string|number, attributes?: Record<string, string|boolean|undefined>,
 *           dataset?: Record<string, string>, style?: Record<string, string>,
 *           on?: Record<string, Function>, iconHtml?: string }} [options]
 * @param {(Node|string|null|undefined|false)[]} [children]
 */
export function element(tagName, options = {}, children = []) {
  const node = document.createElement(tagName);
  if (options.className) node.className = options.className;
  if (options.iconHtml) node.innerHTML = options.iconHtml;
  if (options.text !== undefined && options.text !== null) node.textContent = String(options.text);
  for (const [name, value] of Object.entries(options.attributes ?? {})) {
    if (value === undefined || value === false) continue;
    node.setAttribute(name, value === true ? '' : value);
  }
  Object.assign(node.dataset, options.dataset ?? {});
  for (const [property, value] of Object.entries(options.style ?? {})) {
    node.style.setProperty(property, value);
  }
  for (const [eventName, handler] of Object.entries(options.on ?? {})) {
    node.addEventListener(eventName, handler);
  }
  for (const child of children) {
    if (child === null || child === undefined || child === false) continue;
    node.append(child);
  }
  return node;
}

/** ป้ายสถานะ tone: neutral · purple · teal · gold · red · solid-teal */
export function statusChip(text, tone = 'neutral') {
  return element('span', { className: tone === 'neutral' ? 'chip' : `chip tone-${tone}`, text });
}

/** ข้อความว่างเมื่อไม่มีรายการ */
export function emptyState(text) {
  return element('div', { className: 'empty-state', text });
}

/** ล้างแล้วใส่ใหม่ */
export function replaceChildren(container, children) {
  container.replaceChildren(...children.filter(Boolean));
}
