/**
 * ไอคอน SVG (เส้น) ชุดเดียวกับ mockup — ใช้กับ element(..., { iconHtml: ICONS.back })
 * กติกาสำคัญ: เป็นข้อความคงที่ในโค้ดเท่านั้น จึงใส่ innerHTML ได้ปลอดภัย
 */
const svg = (paths, size = 22) =>
  `<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">${paths}</svg>`;

export const ICONS = Object.freeze({
  arrowLeft: svg('<path d="M19 12H5m6-6-6 6 6 6"></path>', 18),
  eye: svg(
    '<path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7-10-7-10-7z"></path><circle cx="12" cy="12" r="3"></circle>',
    18
  ),
  eyeOff: svg(
    '<path d="M3 3l18 18M10.6 5.1a10 10 0 0 1 1.4-.1c6.5 0 10 7 10 7a18 18 0 0 1-3 3.7M6 6.7A18 18 0 0 0 2 12s3.5 7 10 7a9.4 9.4 0 0 0 4.1-.9M10 10a3 3 0 0 0 4 4"></path>',
    18
  ),
  pencil: svg('<path d="M17 3l4 4L8 20l-5 1 1-5L17 3zM14.5 5.5l4 4"></path>', 18),
  cross: svg('<path d="M6 6l12 12M18 6L6 18"></path>', 20),
  back: svg('<path d="M15 18l-6-6 6-6"></path>'),
  bell: svg(
    '<path d="M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9"></path><path d="M13.7 21a2 2 0 0 1-3.4 0"></path>'
  ),
  tasks: svg(
    '<path d="M9 11l3 3L22 4"></path><path d="M21 12v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h11"></path>'
  ),
  calendar: svg(
    '<rect x="3" y="4" width="18" height="18" rx="2"></rect><path d="M16 2v4M8 2v4M3 10h18"></path>'
  ),
  document: svg(
    '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"></path><path d="M14 2v6h6M16 13H8M16 17H8M10 9H8"></path>'
  ),
  box: svg('<path d="M21 8l-9-5-9 5v8l9 5 9-5z"></path><path d="M3 8l9 5 9-5M12 13v8"></path>'),
  menu: svg('<path d="M3 6h18M3 12h18M3 18h18"></path>'),
  chevronLeft: svg('<path d="M15 18l-6-6 6-6"></path>', 18),
  chevronRight: svg('<path d="M9 18l6-6-6-6"></path>', 18),
  plus: svg('<path d="M12 5v14M5 12h14"></path>', 18),
  search: svg('<circle cx="11" cy="11" r="7"></circle><path d="M21 21l-4.3-4.3"></path>'),
  scan: svg(
    '<path d="M3 7V5a2 2 0 0 1 2-2h2M17 3h2a2 2 0 0 1 2 2v2M21 17v2a2 2 0 0 1-2 2h-2M7 21H5a2 2 0 0 1-2-2v-2"></path><path d="M7 12h10"></path>'
  ),
});
