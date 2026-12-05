import { element } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';

export async function renderCreateEmployeeSection(context, onCreated) {
  const result = await context.dataService.list('positions', { order: [['sort_order', true]] });
  if (!result.ok) return element('p', { text: result.errorMessage });
  const fields = [
    { name: 'full_name', label: 'ชื่อ–นามสกุล', required: true },
    { name: 'email', label: 'Username (อีเมลพนักงาน)', type: 'email', required: true },
    {
      name: 'position_code',
      label: 'ตำแหน่ง',
      type: 'select',
      required: true,
      options: result.data
        .filter(({ code }) => !['executive', 'developer'].includes(code))
        .map(({ code, name_th }) => ({ value: code, label: name_th })),
    },
    {
      name: 'password',
      label: 'รหัสผ่านชั่วคราว (อย่างน้อย 12 ตัวอักษร)',
      type: 'password',
      required: true,
    },
  ];
  const inputs = fields.map((field) => createFormField(field));
  inputs.at(-1).querySelector('input').autocomplete = 'new-password';
  const message = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'สร้างบัญชี',
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'form' }, [...inputs, message.element, save]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const values = readFormValues(form, fields);
    // Keep the password as typed, including any leading or trailing spaces.
    values.password = form.elements.namedItem('password').value;
    const error = validateFieldValues(fields, values);
    if (error) return message.showError(error);
    setBusy(save, true, 'กำลังสร้างบัญชี…');
    const result = await context.dataService.invokeFunction('create-employee', values);
    setBusy(save, false);
    if (!result.ok) return message.showError(result.errorMessage);
    form.reset();
    message.showSuccess(
      `สร้างบัญชี ${result.data.email} แล้ว กรุณาแจ้งอีเมลและรหัสชั่วคราวแก่พนักงานโดยตรง`
    );
    await onCreated();
  });
  return element('details', { className: 'card' }, [
    element('summary', { className: 'card-section-title', text: 'สร้างบัญชีพนักงาน' }),
    form,
  ]);
}
