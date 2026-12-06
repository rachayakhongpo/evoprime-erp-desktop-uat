import { bindTaxIdField, taxIdError } from '../utils/tax-id.js';
/**
 * ตัวช่วยสร้างฟอร์ม (ใช้ซ้ำทุกหน้า) — หน้าตาตาม mockup: ป้าย 12px สีรอง · ช่องกรอกสูง 44px ขอบ #C9CEDF
 * ทำอะไร:
 *  - createField(...)       ช่องกรอกแบบง่าย (หน้า login)
 *  - createFormField(def)   ช่องกรอกจากคำอธิบาย (ข้อมูลหลัก) รองรับ text number date select textarea checkbox
 *  - readFormValues(...)    อ่านค่าทั้งฟอร์ม แปลงตัวเลข/ค่าว่าง ให้พร้อมบันทึก
 *  - createMessage / setBusy กล่องข้อความแจ้งผล · ปุ่มกันกดซ้ำ
 * กติกาสำคัญ: ทุกการบันทึกต้องกันกดซ้ำ — ปุ่ม disabled + "กำลังบันทึก..." ระหว่างรอ (DEVELOPER-GUIDE 6)
 */
import { element } from './dom.js';

export function createField({ label, type = 'text', autocomplete }) {
  const input = element('input', { attributes: { type, required: true, autocomplete } });
  const wrapper = element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    input,
  ]);
  return { wrapper, input };
}

/**
 * @typedef {{ name: string, label: string, type?: 'text'|'number'|'integer'|'date'|'time'|'select'|'textarea'|'checkbox'|'email'|'tel',
 *   required?: boolean, options?: { value: string, label: string }[], hint?: string, placeholder?: string,
 *   min?: number, step?: string, readOnly?: boolean, defaultValue?: unknown }} FieldDefinition
 */

/** @param {FieldDefinition} definition */
export function createFormField(definition, value) {
  const { name, label, type = 'text', required = false, hint, placeholder, readOnly } = definition;
  let control;
  if (type === 'select') {
    control = element('select', { attributes: { name, required, disabled: readOnly } }, [
      element('option', { text: required ? 'เลือก...' : '— ไม่ระบุ —', attributes: { value: '' } }),
      ...(definition.options ?? []).map((option) =>
        element('option', { text: option.label, attributes: { value: option.value } })
      ),
    ]);
    control.value = value ?? '';
  } else if (type === 'textarea') {
    control = element('textarea', {
      attributes: { name, required, placeholder, readonly: readOnly },
    });
    control.value = value ?? '';
  } else if (type === 'checkbox') {
    control = element('input', { attributes: { name, type: 'checkbox', disabled: readOnly } });
    control.checked = Boolean(value);
    return element('label', { className: 'field field-check' }, [control, label]);
  } else {
    const inputType = type === 'integer' ? 'number' : type;
    control = element('input', {
      attributes: {
        name,
        type: inputType,
        required,
        placeholder,
        readonly: readOnly,
        min: definition.min === undefined ? undefined : String(definition.min),
        step: type === 'integer' ? '1' : type === 'number' ? (definition.step ?? 'any') : undefined,
        inputmode: type === 'integer' ? 'numeric' : type === 'number' ? 'decimal' : undefined,
      },
    });
    control.value = value ?? '';
  }
  const taxError =
    name === 'tax_id'
      ? element('span', { className: 'field-validation', attributes: { role: 'status' } })
      : null;
  if (taxError) bindTaxIdField(control, taxError);
  return element('label', { className: 'field' }, [
    element('span', { className: 'field-label' }, [
      label,
      required ? element('span', { className: 'required', text: ' *' }) : null,
    ]),
    control,
    taxError,
    hint ? element('span', { className: 'field-hint', text: hint }) : null,
  ]);
}

/**
 * แปลงค่าที่กรอกเป็นค่าพร้อมบันทึก
 * ตัวอย่าง: '' → null · ' ABC ' → 'ABC' · number '12.5' → 12.5 · integer '30' → 30 · checkbox → true/false
 * @param {FieldDefinition} definition
 * @param {string|boolean} rawValue
 */
export function parseFieldValue(definition, rawValue) {
  const type = definition.type ?? 'text';
  if (type === 'checkbox') return Boolean(rawValue);
  if (definition.name === 'tax_id') return rawValue === '' ? null : rawValue;
  const text = typeof rawValue === 'string' ? rawValue.trim() : rawValue;
  if (text === '' || text === null || text === undefined) return null;
  if (type === 'number') return Number(text);
  if (type === 'integer') return Number.parseInt(text, 10);
  return text;
}

/**
 * ตรวจค่าก่อนส่ง (ฐานข้อมูลตรวจซ้ำอีกชั้น)
 * @returns {string|null} ข้อความไทยของช่องแรกที่ผิด
 */
export function validateFieldValues(definitions, values) {
  for (const definition of definitions) {
    const value = values[definition.name];
    if (definition.required && (value === null || value === undefined)) {
      return `กรุณากรอก "${definition.label}"`;
    }
    if (definition.name === 'tax_id' && taxIdError(value)) return taxIdError(value);
    if ((definition.type === 'number' || definition.type === 'integer') && value !== null) {
      if (Number.isNaN(value)) return `"${definition.label}" ต้องเป็นตัวเลข`;
      if (definition.min !== undefined && value < definition.min) {
        return `"${definition.label}" ต้องไม่น้อยกว่า ${definition.min}`;
      }
    }
  }
  return null;
}

/** อ่านค่าทุกช่องของฟอร์มตามคำอธิบาย */
export function readFormValues(form, definitions) {
  const values = {};
  for (const definition of definitions) {
    const control = form.elements.namedItem(definition.name);
    if (!control) continue;
    const raw = definition.type === 'checkbox' ? control.checked : control.value;
    values[definition.name] = parseFieldValue(definition, raw);
  }
  return values;
}

export function createMessage() {
  const messageElement = element('p', {
    className: 'form-message',
    attributes: { role: 'status' },
  });
  const show = (text, kind) => {
    messageElement.textContent = text;
    messageElement.dataset.kind = kind;
  };
  return {
    element: messageElement,
    showError: (text) => show(text, 'error'),
    showSuccess: (text) => show(text, 'success'),
    showInfo: (text) => show(text, 'info'),
    clear: () => show('', ''),
  };
}

/** ปิดปุ่มระหว่างรอ แล้วคืนข้อความเดิมเมื่อเสร็จ */
export function setBusy(button, isBusy, busyText = 'กำลังบันทึก...') {
  if (isBusy) {
    button.dataset.idleText = button.textContent;
    button.textContent = busyText;
    button.disabled = true;
  } else {
    button.textContent = button.dataset.idleText ?? button.textContent;
    button.disabled = false;
  }
}
