/**
 * รูปแบบวันที่/ตัวเลขภาษาไทย (ตาม mockup)
 * กติกาสำคัญ: ปีแสดงเป็น พ.ศ. · เวลาโซนไทย (Asia/Bangkok) ไม่ว่าเครื่องตั้งโซนอะไร
 * ตัวอย่าง: 2026-11-04 → "พุธ 4 พ.ย. 2569" · 45000 → "45,000"
 * ชุด 29: บัญชีผู้พัฒนาระบบ → ยอดเงินทุกจุดแสดงเป็น "•••" (ฐานข้อมูลไม่ส่งแถวเงินมาอยู่แล้ว · ชั้นนี้กันพลาด)
 */
const THAI_TIME_ZONE = 'Asia/Bangkok';
const BUDDHIST_YEAR_OFFSET = 543;
const WEEKDAYS_LONG = ['อาทิตย์', 'จันทร์', 'อังคาร', 'พุธ', 'พฤหัสบดี', 'ศุกร์', 'เสาร์'];
const WEEKDAYS_SHORT = ['อา', 'จ', 'อ', 'พ', 'พฤ', 'ศ', 'ส'];
const MONTHS_SHORT = [
  'ม.ค.',
  'ก.พ.',
  'มี.ค.',
  'เม.ย.',
  'พ.ค.',
  'มิ.ย.',
  'ก.ค.',
  'ส.ค.',
  'ก.ย.',
  'ต.ค.',
  'พ.ย.',
  'ธ.ค.',
];

/** แยกวัน/เดือน/ปี/ชั่วโมง ตามเวลาไทย */
export function thaiDateParts(date) {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: THAI_TIME_ZONE,
    year: 'numeric',
    month: 'numeric',
    day: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    weekday: 'short',
    hourCycle: 'h23',
  }).formatToParts(new Date(date));
  const value = (type) => parts.find((part) => part.type === type).value;
  const weekdayIndex = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].indexOf(value('weekday'));
  return {
    year: Number(value('year')),
    month: Number(value('month')),
    day: Number(value('day')),
    hour: value('hour'),
    minute: value('minute'),
    weekdayIndex,
  };
}

/** "พุธ 4 พ.ย. 2569" (หัวหน้างานของฉัน) */
export function formatThaiLongDate(date) {
  const parts = thaiDateParts(date);
  return `${WEEKDAYS_LONG[parts.weekdayIndex]} ${parts.day} ${MONTHS_SHORT[parts.month - 1]} ${parts.year + BUDDHIST_YEAR_OFFSET}`;
}

/** "พฤ 14 พ.ย." (หัววันในตารางงาน) */
export function formatThaiDayHeading(date) {
  const parts = thaiDateParts(date);
  return `${WEEKDAYS_SHORT[parts.weekdayIndex]} ${parts.day} ${MONTHS_SHORT[parts.month - 1]}`;
}

/** "14 พ.ย." */
export function formatThaiShortDate(date) {
  const parts = thaiDateParts(date);
  return `${parts.day} ${MONTHS_SHORT[parts.month - 1]}`;
}

/** "08:00" */
export function formatThaiTime(date) {
  const parts = thaiDateParts(date);
  return `${parts.hour}:${parts.minute}`;
}

/** "15 พ.ย. 09:12" */
export function formatThaiDateTime(date) {
  return `${formatThaiShortDate(date)} ${formatThaiTime(date)}`;
}

/** วันที่ตามเวลาไทยแบบ YYYY-MM-DD (ใช้เทียบ/จัดกลุ่มรายวัน) */
export function thaiDateKey(date) {
  const parts = thaiDateParts(date);
  return `${parts.year}-${String(parts.month).padStart(2, '0')}-${String(parts.day).padStart(2, '0')}`;
}

/** ตัวเลขเงินที่ซ่อน (บัญชีผู้พัฒนาระบบ) */
export const MASKED_MONEY = '•••';

// ซ่อนยอดเงินทั้งแอป — ตั้งจาก app-context ทุกครั้งที่ profile เปลี่ยน (ตำแหน่งจริง = ผู้พัฒนาระบบ)
let moneyMasked = false;

/** ตัวอย่าง: setMoneyMasked(true) → formatMoney(34282.8) = "•••" */
export function setMoneyMasked(masked) {
  moneyMasked = Boolean(masked);
}

/** เงินบาท 2 ตำแหน่งเสมอ: 34282.8 → "34,282.80" · 0 → "0.00" · null → "-" · ซ่อนอยู่ → "•••" */
export function formatMoney(value) {
  if (value === null || value === undefined || Number.isNaN(Number(value))) return '-';
  if (moneyMasked) return MASKED_MONEY;
  return Number(value).toLocaleString('en-US', {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });
}

/** 45000 → "45,000" · 367.2 → "367.2" · null → "-" */
export function formatNumber(value, maximumFractionDigits = 2) {
  if (value === null || value === undefined || Number.isNaN(Number(value))) return '-';
  return Number(value).toLocaleString('en-US', { maximumFractionDigits });
}

/** วันที่เอกสาร DD/MM/YYYY ใช้ปีคริสต์ศักราชตามปีในเลขเอกสาร */
export function formatDocumentDate(date) {
  const { day, month, year } = thaiDateParts(date);
  return `${String(day).padStart(2, '0')}/${String(month).padStart(2, '0')}/${year}`;
}
