import { closeIcon } from '../../shared/ui/icon-actions.js';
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
  const dialog = element(
    'dialog',
    {
      className: 'card employee-create-dialog',
      attributes: { 'aria-labelledby': 'employee-create-title' },
    },
    [element('h2', { text: 'สร้างบัญชีพนักงาน', attributes: { id: 'employee-create-title' } })]
  );
  const close = closeIcon(() => dialog.close());
  dialog.prepend(close);
  if (!result.ok) {
    dialog.append(element('p', { text: result.errorMessage }));
    return dialog;
  }
  const fields = [
    { name: 'full_name', label: 'ชื่อ–นามสกุล', required: true },
    { name: 'nickname', label: 'ชื่อเล่น' },
    { name: 'email', label: 'Username (อีเมลพนักงาน)', type: 'email', required: true },
    {
      name: 'position_code',
      label: 'ตำแหน่ง',
      type: 'select',
      required: true,
      options: result.data.map(({ code, name_th }) => ({ value: code, label: name_th })),
    },
    {
      name: 'password',
      label: 'รหัสผ่านชั่วคราว (อย่างน้อย 12 ตัวอักษร)',
      type: 'password',
      required: true,
    },
  ];
  const inputs = fields.map((field) => createFormField(field));
  inputs[1].querySelector('input').maxLength = 80;
  inputs.at(-1).querySelector('input').autocomplete = 'new-password';
  const message = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'สร้างบัญชี',
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'form' }, [
    ...inputs,
    message.element,
    element('div', { className: 'page-header-actions' }, [save]),
  ]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const values = readFormValues(form, fields);
    // Keep the password as typed, including any leading or trailing spaces.
    values.password = form.elements.namedItem('password').value;
    const error = validateFieldValues(fields, values);
    if (error) return message.showError(error);
    close.disabled = true;
    setBusy(save, true, 'กำลังสร้างบัญชี…');
    const result = await context.dataService.invokeFunction('create-employee', {
      ...values,
      onboarding_version: 2,
    });
    setBusy(save, false);
    close.disabled = false;
    if (!result.ok) return message.showError(result.errorMessage);
    if (
      result.data?.position_code !== values.position_code ||
      result.data?.must_change_password !== true
    ) {
      return message.showError(
        'บริการไม่ได้ส่งผลยืนยันการสร้างบัญชี กรุณาตรวจว่าอีเมลนี้อยู่ใน Auth แล้วหรือยัง และ deploy create-employee จาก Build 49'
      );
    }
    form.reset();
    message.showSuccess(
      `สร้างบัญชี ${result.data.email} แล้ว กรุณาแจ้งอีเมลและรหัสชั่วคราวแก่พนักงานโดยตรง`
    );
    await onCreated();
  });
  dialog.addEventListener('cancel', (event) => {
    if (save.disabled) event.preventDefault();
  });
  dialog.append(form);
  return dialog;
}
