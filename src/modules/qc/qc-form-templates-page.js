/**
 * แก้ฟอร์ม QC ปรับได้ (Blueprint 6) — ตั้งค่า → ฟอร์ม QC
 * route: #/settings/qc-forms
 * ตารางที่ใช้: qc_form_templates + qc_form_fields · บันทึกด้วย save_qc_form_template() (QC ผู้บริหาร)
 * กติกาสำคัญ:
 *  - บันทึก = เวอร์ชันใหม่ (v1 → v2) ผลตรวจเดิมยังอ้างเวอร์ชันเดิม · ฟอร์มใหม่ใช้ตั้งแต่การตรวจครั้งถัดไป
 *  - ชนิดช่อง: ผ่าน/ไม่ผ่าน · ตัวเลข (min-max) · ตัวเลือก · ข้อความ · รูป (บังคับ/ไม่)
 *  - ทุกฟอร์มมี "ผล ผ่าน/ไม่ผ่าน" "หมายเหตุ" และ "ช่องที่ QC เพิ่มเองหน้างาน" อยู่แล้ว ไม่ต้องตั้งเพิ่ม
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatThaiDateTime } from '../../shared/utils/thai-format.js';
import { buildTemplateFields, QC_CHECKPOINTS, QC_FIELD_TYPES } from './qc-form-helpers.js';

export async function renderQcFormTemplatesPage(container, _params, context) {
  const { dataService } = context;
  const writable = canWrite(
    context.sessionStore.getState().profile.positionCode,
    'qc_form_templates'
  );
  const result = await dataService.list('qc_form_templates', {
    select: '*, qc_form_fields(*)',
    order: [['version', false]],
  });
  const templates = result.data ?? [];
  let checkpoint = QC_CHECKPOINTS[0].value;
  const body = element('div', { className: 'list' });
  const tabs = QC_CHECKPOINTS.map((item) =>
    element('button', {
      className: 'chip-choice',
      text: item.label,
      attributes: { type: 'button' },
    })
  );

  const render = () => {
    tabs.forEach((tab, index) =>
      tab.setAttribute('aria-pressed', String(QC_CHECKPOINTS[index].value === checkpoint))
    );
    const versions = templates.filter((template) => template.checkpoint === checkpoint);
    const active = versions.find((template) => template.is_active);
    body.replaceChildren(
      active
        ? renderEditor(active, writable, dataService)
        : emptyState(result.ok ? 'ยังไม่มีฟอร์ม' : result.errorMessage),
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'ประวัติเวอร์ชัน' }),
        ...versions.map((template) =>
          element(
            'div',
            {
              className: 'card-row',
              dataset: { pageSearchText: template.name + ' ' + template.version },
              style: { 'font-size': '13px' },
            },
            [
              element('span', {
                text: `${template.name} v${template.version}${template.is_active ? ' (ใช้อยู่)' : ''}`,
              }),
              element('span', {
                className: 'muted',
                text: `${template.qc_form_fields?.length ?? 0} ช่อง · ${formatThaiDateTime(template.created_at)}`,
              }),
            ]
          )
        ),
      ])
    );
  };
  tabs.forEach((tab, index) =>
    tab.addEventListener('click', () => {
      checkpoint = QC_CHECKPOINTS[index].value;
      render();
    })
  );
  container.append(
    subHeader({
      title: 'ฟอร์ม QC',
      eyebrow: 'ตั้งค่า',
      backHref: '#/settings',
      below: [element('div', { className: 'chip-scroll' }, tabs)],
    }),
    pageBody([body])
  );
  render();
}

function renderEditor(template, writable, dataService) {
  const nameInput = element('input', { attributes: { type: 'text', 'aria-label': 'ชื่อฟอร์ม' } });
  nameInput.value = template.name;
  const rows = [];
  const list = element('div', { className: 'list' });
  const addRow = (field = { field_type: 'text', is_required: false }) => {
    const label = element('input', {
      attributes: { type: 'text', placeholder: 'ชื่อช่อง เช่น ความชื้น', 'aria-label': 'ชื่อช่อง' },
    });
    label.value = field.label ?? '';
    const type = element(
      'select',
      { attributes: { 'aria-label': 'ชนิดช่อง' } },
      QC_FIELD_TYPES.map((option) =>
        element('option', { text: option.label, attributes: { value: option.value } })
      )
    );
    type.value = field.field_type;
    const unit = element('input', {
      attributes: { type: 'text', placeholder: 'หน่วย เช่น %', 'aria-label': 'หน่วย' },
    });
    unit.value = field.unit ?? '';
    const minValue = element('input', {
      attributes: { type: 'number', step: 'any', placeholder: 'ต่ำสุด', 'aria-label': 'ค่าต่ำสุด' },
    });
    minValue.value = field.min_value ?? '';
    const maxValue = element('input', {
      attributes: { type: 'number', step: 'any', placeholder: 'สูงสุด', 'aria-label': 'ค่าสูงสุด' },
    });
    maxValue.value = field.max_value ?? '';
    const options = element('input', {
      attributes: {
        type: 'text',
        placeholder: 'ตัวเลือก คั่นด้วย , เช่น ปกติ, มีรอยย่น',
        'aria-label': 'ตัวเลือก',
      },
    });
    options.value = (field.options ?? []).join(', ');
    const required = element('input', { attributes: { type: 'checkbox', 'aria-label': 'บังคับ' } });
    required.checked = field.is_required;
    const numberPart = element('div', { className: 'field-grid' }, [unit, minValue, maxValue]);
    const syncVisibility = () => {
      numberPart.hidden = type.value !== 'number';
      options.hidden = type.value !== 'choice';
    };
    type.addEventListener('change', syncVisibility);
    syncVisibility();
    const removeButton = element('button', {
      className: 'icon-button',
      text: '✕',
      attributes: { type: 'button', 'aria-label': 'ลบช่อง' },
    });
    const row = { label, type, unit, minValue, maxValue, options, required };
    const rowElement = element('div', { className: 'card', style: { gap: '8px' } }, [
      element(
        'div',
        {
          className: 'formula-row',
          style: { 'grid-template-columns': 'minmax(0, 1fr) 130px 44px' },
        },
        [label, type, removeButton]
      ),
      numberPart,
      options,
      element(
        'label',
        { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
        [
          element('span', { className: 'checkbox-target' }, [required]),
          element('span', { text: 'บังคับกรอก (รูป: บังคับอย่างน้อย 1 รูป)' }),
        ]
      ),
    ]);
    removeButton.addEventListener('click', () => {
      rows.splice(rows.indexOf(row), 1);
      rowElement.remove();
    });
    rows.push(row);
    list.append(rowElement);
  };
  [...(template.qc_form_fields ?? [])]
    .sort((first, second) => first.sort_order - second.sort_order)
    .forEach(addRow);

  if (!writable) {
    list.querySelectorAll('input, select, button').forEach((control) => {
      control.disabled = true;
    });
  }
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: `บันทึกเป็นเวอร์ชัน ${template.version + 1}`,
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    const built = buildTemplateFields(
      rows.map((row) => ({
        label: row.label.value,
        fieldType: row.type.value,
        unit: row.unit.value,
        minValue: row.minValue.value,
        maxValue: row.maxValue.value,
        optionsText: row.options.value,
        isRequired: row.required.checked,
      }))
    );
    if (built.error) return message.showError(built.error);
    setBusy(saveButton, true);
    const result = await dataService.rpc('save_qc_form_template', {
      target_checkpoint: template.checkpoint,
      template_name: nameInput.value.trim() || template.name,
      fields: built.fields,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.reload();
  });
  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มช่อง',
    attributes: { type: 'button' },
  });
  addButton.addEventListener('click', () => addRow());
  return element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: `ใช้อยู่: v${template.version}` }),
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'ชื่อฟอร์ม' }),
      nameInput,
    ]),
    list,
    writable ? addButton : null,
    element('div', {
      className: 'muted',
      text: 'ทุกฟอร์มมีผล ผ่าน/ไม่ผ่าน หมายเหตุ และช่องที่ QC เพิ่มเองหน้างานอยู่แล้ว',
    }),
    message.element,
    writable ? saveButton : null,
  ]);
}
