/**
 * ชิ้นส่วนฟอร์มที่ใช้ร่วมกันในหน้า R&D (ช่องกรอก · ช่องเลือก) — ปุ่ม/ช่องสูง ≥44px ตาม CSS กลาง
 */
import { element } from '../../shared/ui/dom.js';

/** ช่องพร้อมป้ายชื่อ · ตัวอย่าง: field('ชื่องาน', input) */
export function field(label, control, hint) {
  return element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    control,
    hint ? element('span', { className: 'field-hint', text: hint }) : null,
  ]);
}

/** ช่องกรอก + ค่าเริ่มต้น · ตัวอย่าง: input('number', 10, { step: 'any' }) */
export function input(type, value, attributes = {}) {
  const node = element('input', { attributes: { type, ...attributes } });
  node.value = value ?? '';
  return node;
}

/** ช่องเลือก · options = [{ value, label }] */
export function select(options, value, attributes = {}) {
  const node = element(
    'select',
    { attributes },
    options.map((option) =>
      element('option', {
        text: option.label,
        attributes: { value: option.value, ...(option.disabled ? { disabled: true } : {}) },
      })
    )
  );
  node.value = value ?? '';
  return node;
}

export const deviceText = () => navigator.userAgent;
export const todayKey = () => new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
