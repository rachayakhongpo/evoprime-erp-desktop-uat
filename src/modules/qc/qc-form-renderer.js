/**
 * ฟอร์ม QC ปรับได้ (ใช้ร่วม: QC รับเข้า/FG ต่อ Lot และ QC ระหว่างผลิตต่อขั้น)
 * ทำอะไร: ผ่าน/ไม่ผ่าน → ช่องตามแม่แบบ (ตัวเลข min-max เตือนนอกเกณฑ์ · ตัวเลือก · ข้อความ · ผ่าน/ไม่ผ่าน)
 *         → ช่องที่ QC เพิ่มเองหน้างาน (ข้อกำหนด 24 พ.ย. 2569) → รูป → หมายเหตุ → ปุ่มบันทึก
 * กติกา: ช่องบังคับต้องครบ · รูปบังคับตามแม่แบบ · ไม่ผ่านต้องมีเหตุผล (ฐานข้อมูลตรวจซ้ำทุกข้อ)
 * ใช้: createQcForm({ fields, failText, onSubmit: async ({ passed, values, extraValues, note, photoFiles }) => result })
 *      onSubmit คืน { ok, errorMessage } — ok แล้วฟอร์มไม่ทำอะไรต่อ (ผู้เรียกเปลี่ยนหน้าเอง)
 */
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import { describeCriteria, isOutOfRange } from './qc-form-helpers.js';

export function createQcForm({
  fields,
  failText = 'บันทึกผล: ไม่ผ่าน',
  passText = 'บันทึกผล: ผ่าน',
  onSubmit,
}) {
  let passed = true;
  const resultButtons = [
    element('button', { text: 'ผ่าน', attributes: { type: 'button' } }),
    element('button', { text: 'ไม่ผ่าน', attributes: { type: 'button' } }),
  ];
  const message = createMessage();
  const valueReaders = [];
  const fieldElements = [];
  let photoRequired = false;
  let photoLabel = 'รูปถ่าย';

  for (const field of fields) {
    if (field.field_type === 'photo') {
      photoRequired ||= field.is_required;
      photoLabel = field.label + (field.is_required ? ' (บังคับอย่างน้อย 1)' : '');
      continue;
    }
    const label = `${field.label}${field.unit ? ` (${field.unit})` : ''}${describeCriteria(field)}${field.is_required ? ' *' : ''}`;
    if (field.field_type === 'number') {
      const input = element('input', {
        attributes: {
          type: 'number',
          inputmode: 'decimal',
          step: 'any',
          'aria-label': field.label,
        },
      });
      const warning = element('div', {
        text: 'นอกเกณฑ์ — ต้องเลือก "ไม่ผ่าน"',
        attributes: { hidden: true },
        style: { color: 'var(--color-red)', 'font-size': '13px', 'font-weight': '700' },
      });
      input.addEventListener('input', () => {
        warning.hidden = !isOutOfRange(field, input.value);
      });
      fieldElements.push(
        element('label', { className: 'field' }, [
          element('span', { className: 'field-label', text: label }),
          input,
          warning,
        ])
      );
      valueReaders.push({
        field,
        read: () => ({
          field_id: field.id,
          value_number: input.value === '' ? null : Number(input.value),
        }),
      });
    } else if (field.field_type === 'text') {
      const input = element('input', { attributes: { type: 'text', 'aria-label': field.label } });
      fieldElements.push(
        element('label', { className: 'field' }, [
          element('span', { className: 'field-label', text: label }),
          input,
        ])
      );
      valueReaders.push({
        field,
        read: () => ({ field_id: field.id, value_text: input.value.trim() || null }),
      });
    } else {
      // choice / pass_fail = ชิปแตะเลือก
      const options =
        field.field_type === 'pass_fail' ? ['ผ่าน', 'ไม่ผ่าน'] : (field.options ?? []);
      let chosen = null;
      const chips = options.map((option) =>
        element('button', {
          className: 'chip-choice',
          text: option,
          attributes: { type: 'button', 'aria-pressed': 'false' },
          on: {
            click: () => {
              chosen = option;
              chips.forEach((chip) =>
                chip.setAttribute('aria-pressed', String(chip.textContent === option))
              );
            },
          },
        })
      );
      fieldElements.push(
        element('div', { className: 'field' }, [
          element('span', { className: 'field-label', text: label }),
          element('div', { className: 'chip-choices' }, chips),
        ])
      );
      valueReaders.push({ field, read: () => ({ field_id: field.id, value_text: chosen }) });
    }
  }

  // ช่องที่ QC เพิ่มเองหน้างาน (ข้อความ/ตัวเลข) — ข้อกำหนด 24 พ.ย. 2569
  const extraRows = [];
  const extraList = element('div', { className: 'list' });
  const addExtraButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มช่องหน้างาน',
    attributes: { type: 'button' },
  });
  addExtraButton.addEventListener('click', () => {
    const labelInput = element('input', {
      attributes: { type: 'text', placeholder: 'ชื่อช่อง เช่น สีผง', 'aria-label': 'ชื่อช่อง' },
    });
    const typeSelect = element('select', { attributes: { 'aria-label': 'ชนิดค่า' } }, [
      element('option', { text: 'ข้อความ', attributes: { value: 'text' } }),
      element('option', { text: 'ตัวเลข', attributes: { value: 'number' } }),
    ]);
    const valueInput = element('input', {
      attributes: { type: 'text', placeholder: 'ค่า', 'aria-label': 'ค่า' },
    });
    typeSelect.addEventListener('change', () =>
      valueInput.setAttribute('type', typeSelect.value === 'number' ? 'number' : 'text')
    );
    extraRows.push({ labelInput, typeSelect, valueInput });
    extraList.append(
      element(
        'div',
        {
          className: 'formula-row',
          style: { 'grid-template-columns': 'minmax(0, 1fr) 96px minmax(0, 1fr)' },
        },
        [labelInput, typeSelect, valueInput]
      )
    );
  });

  const photoInput = createPhotoInput({ label: photoLabel, required: photoRequired });
  const noteInput = element('textarea', {
    attributes: {
      rows: '2',
      'aria-label': 'หมายเหตุ',
      placeholder: 'หมายเหตุ (ไม่ผ่าน = ต้องใส่เหตุผล)',
    },
  });
  const saveButton = element('button', {
    className: 'button is-teal is-large',
    attributes: { type: 'button' },
  });
  const setResult = (value) => {
    passed = value;
    resultButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String((index === 0) === passed))
    );
    saveButton.textContent = passed ? passText : failText;
    saveButton.className = `button is-large ${passed ? 'is-teal' : 'is-danger'}`;
  };
  resultButtons.forEach((button, index) =>
    button.addEventListener('click', () => setResult(index === 0))
  );
  setResult(true);

  saveButton.addEventListener('click', async () => {
    message.clear();
    const values = valueReaders.map((reader) => reader.read());
    const missing = valueReaders.find(
      (reader, index) =>
        reader.field.is_required &&
        (values[index].value_text ?? null) === null &&
        (values[index].value_number ?? null) === null
    )?.field;
    if (missing) return message.showError(`กรอกให้ครบ: ${missing.label}`);
    if (photoRequired && !photoInput.getFiles().length)
      return message.showError('ต้องถ่ายรูปอย่างน้อย 1 รูป');
    if (!passed && !noteInput.value.trim())
      return message.showError('ไม่ผ่านต้องใส่เหตุผลในหมายเหตุ');
    setBusy(saveButton, true);
    const result = await onSubmit({
      passed,
      values,
      extraValues: extraRows
        .filter((row) => row.labelInput.value.trim() && row.valueInput.value !== '')
        .map((row) =>
          row.typeSelect.value === 'number'
            ? { label: row.labelInput.value.trim(), value_number: Number(row.valueInput.value) }
            : { label: row.labelInput.value.trim(), value_text: row.valueInput.value.trim() }
        ),
      note: noteInput.value.trim() || null,
      photoFiles: photoInput.getFiles(),
    });
    setBusy(saveButton, false);
    if (!result.ok) message.showError(result.errorMessage);
  });

  return {
    elements: [
      element('div', { className: 'segmented' }, resultButtons),
      ...fieldElements,
      element('div', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'ช่องที่ QC กรอกเองหน้างาน' }),
        extraList,
        addExtraButton,
      ]),
      photoInput.element,
      element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: 'หมายเหตุ' }),
        noteInput,
      ]),
      message.element,
      saveButton,
    ],
  };
}
