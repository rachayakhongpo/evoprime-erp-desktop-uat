import { closeIcon } from '../../shared/ui/icon-actions.js';
/**
 * ป๊อปอัพ "+ เพิ่มสารใหม่เข้าระบบ" (ใช้ในหน้าแก้สูตร BOM แบบ v1.11)
 * ทำอะไร: กรอกชื่อจริง · ประเภท · หน่วย → create_material() ได้ Code ใหม่ → ส่งสารใหม่กลับให้ใส่ลงแถวทันที
 * เกี่ยวกับใคร: ผู้บริหาร R&D จัดซื้อ (ผู้เพิ่มสารได้)
 * กติกาสำคัญ: Code ระบบออกให้ (M-xxxx) · ชื่อจริงเก็บตารางลับเหมือนการเพิ่มจากหน้าข้อมูลหลัก
 */
import { element } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { STOCK_UNIT_OPTIONS } from './master-data/entities/materials.js';

/**
 * @param {{ context: object, categoryOptions: {value: string, label: string}[], defaultCategory: string,
 *           defaultUnit: string, title: string, onCreated: (material: object) => void }} options
 */
export function openQuickAddMaterialDialog({
  context,
  categoryOptions,
  defaultCategory,
  defaultUnit,
  title,
  onCreated,
}) {
  const fields = [
    { name: 'material_name', label: 'ชื่อสารจริง (ลับ)', required: true },
    {
      name: 'category',
      label: 'ประเภท',
      type: 'select',
      required: true,
      options: categoryOptions,
      defaultValue: defaultCategory,
    },
    {
      name: 'unit',
      label: 'หน่วยนับ',
      type: 'select',
      required: true,
      options: STOCK_UNIT_OPTIONS,
      defaultValue: defaultUnit,
    },
  ];
  const form = element(
    'form',
    { className: 'form', attributes: { method: 'dialog', novalidate: true } },
    [
      element('h2', { className: 'card-section-title', text: title }),
      ...fields.map((field) => createFormField(field, field.defaultValue)),
    ]
  );
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'เพิ่มและใส่ในสูตร',
    attributes: { type: 'submit' },
  });
  const cancelButton = element('button', {
    className: 'button',
    text: 'ยกเลิก',
    attributes: { type: 'button' },
  });
  form.append(
    message.element,
    element('div', { className: 'button-row' }, [cancelButton, saveButton])
  );
  const dialog = element('dialog', { className: 'dialog employee-create-dialog' }, [form]);
  document.body.append(dialog);
  const close = () => {
    dialog.close();
    dialog.remove();
  };
  dialog.prepend(
    closeIcon(() => {
      if (!saveButton.disabled) close();
    })
  );
  dialog.addEventListener('cancel', (event) => {
    if (saveButton.disabled) event.preventDefault();
  });
  dialog.addEventListener('close', () => dialog.remove(), { once: true });
  cancelButton.addEventListener('click', close);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const values = readFormValues(form, fields);
    const errorMessage = validateFieldValues(fields, values);
    if (errorMessage) return message.showError(errorMessage);
    setBusy(saveButton, true);
    const result = await context.dataService.rpc('create_material', {
      material_name: values.material_name,
      category: values.category,
      unit: values.unit,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    onCreated({ ...result.data, material_name: values.material_name });
    close();
  });
  dialog.showModal();
  return dialog;
}
