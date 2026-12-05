/**
 * ตัวช่วยหน้า audit log (ฟังก์ชันล้วน เทสต์ได้) — เฟส 4 PR #24
 * ทำอะไร: หาช่องที่เปลี่ยน (ค่าก่อน → หลัง) · ย่อชื่ออุปกรณ์จาก User-Agent · ป้ายการกระทำ
 */
import { POSITION_NAMES_TH, POSITIONS } from '../../shared/constants/positions.js';

// ช่องที่ระบบเติมเองทุกครั้ง ไม่ต้องแสดงเป็น "การเปลี่ยนแปลง"
const SYSTEM_FIELDS = new Set(['updated_at', 'updated_by', 'created_at', 'created_by']);

export const ACTION_LABELS = Object.freeze({
  insert: ['เพิ่ม', 'teal'],
  update: ['แก้ไข', 'gold'],
  delete: ['ลบ', 'red'],
});

const show = (value) =>
  value === null || value === undefined
    ? '—'
    : typeof value === 'object'
      ? JSON.stringify(value)
      : String(value);

/**
 * ช่องที่เปลี่ยน · ตัวอย่าง: ({ price: 100 }, { price: 120 }) → [{ field: 'price', before: '100', after: '120' }]
 * เพิ่ม = ทุกช่องที่มีค่า (before '—') · ลบ = ทุกช่อง (after '—')
 */
export function changedFields(oldData, newData) {
  const keys = [...new Set([...Object.keys(oldData ?? {}), ...Object.keys(newData ?? {})])].filter(
    (key) => !SYSTEM_FIELDS.has(key)
  );
  return keys
    .filter(
      (key) => JSON.stringify(oldData?.[key] ?? null) !== JSON.stringify(newData?.[key] ?? null)
    )
    .map((key) => ({ field: key, before: show(oldData?.[key]), after: show(newData?.[key]) }))
    .filter((row) => !(row.before === '—' && row.after === '—'));
}

/** ย่อ User-Agent · ตัวอย่าง: '…(Linux; Android 14; SM-A546E)…Chrome/131…' → 'Android 14 · Chrome' */
export function describeDevice(userAgent) {
  const value = String(userAgent ?? '');
  if (!value) return 'ระบบ';
  const os =
    value.match(/Android [\d.]+/)?.[0] ??
    (value.match(/iPhone OS ([\d_]+)/)
      ? `iPhone iOS ${value.match(/iPhone OS ([\d_]+)/)[1].replace(/_/g, '.')}`
      : null) ??
    (/iPad/.test(value) ? 'iPad' : null) ??
    (/Windows NT/.test(value) ? 'Windows' : null) ??
    (/Mac OS X/.test(value) ? 'Mac' : null) ??
    (/Linux/.test(value) ? 'Linux' : null);
  const browser = /Edg\//.test(value)
    ? 'Edge'
    : /Line\//.test(value)
      ? 'LINE'
      : /CriOS|Chrome\//.test(value)
        ? 'Chrome'
        : /Firefox\//.test(value)
          ? 'Firefox'
          : /Safari\//.test(value)
            ? 'Safari'
            : null;
  return [os, browser].filter(Boolean).join(' · ') || value.slice(0, 40);
}

/**
 * ชื่อผู้ทำ (ชุด 20 สลับมุมมอง) · ตัวอย่าง: ('นภา', 'warehouse') → "นภา (ในฐานะ คลังสินค้า)" · ('นภา', null) → "นภา"
 * ผู้ทำ = คนจริงเสมอ · "ในฐานะ" = ตำแหน่งที่สลับมุมมองอยู่ตอนทำ
 * ผู้พัฒนาระบบ (ชุด 28): ('สมชาย', 'executive', 'developer') → "สมชาย (ผู้พัฒนาระบบ ดูในฐานะ ผู้บริหาร)"
 *                       ('สมชาย', null, 'developer') → "สมชาย (ผู้พัฒนาระบบ)"
 */
export function describeActor(name, actingAsPosition, actorPosition = null) {
  const actor = name ?? 'ระบบ';
  const acting = actingAsPosition
    ? (POSITION_NAMES_TH[actingAsPosition] ?? actingAsPosition)
    : null;
  if (actorPosition === POSITIONS.DEVELOPER) {
    const role = POSITION_NAMES_TH[POSITIONS.DEVELOPER];
    return acting ? `${actor} (${role} ดูในฐานะ ${acting})` : `${actor} (${role})`;
  }
  if (!acting) return actor;
  return `${actor} (ในฐานะ ${acting})`;
}
