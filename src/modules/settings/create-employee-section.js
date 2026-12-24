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
    { name: 'phone', label: 'โทรศัพท์', type: 'tel' },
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
  const recover = element('button', {
    className: 'button',
    text: 'บันทึกโปรไฟล์ให้บัญชีเดิม',
    attributes: { type: 'submit', formnovalidate: true },
  });
  const form = element('form', { className: 'form' }, [
    ...inputs,
    message.element,
    element('div', { className: 'page-header-actions' }, [recover, save]),
  ]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (save.disabled) return;
    const isRecovery = event.submitter === recover;
    const values = readFormValues(form, fields);
    // Preserve the temporary password exactly as entered for new accounts.
    values.password = form.elements.namedItem('password').value;
    const validatedFields = isRecovery ? fields.filter(({ name }) => name !== 'password') : fields;
    const error = validateFieldValues(validatedFields, values);
    if (error) return message.showError(error);
    message.clear();
    close.disabled = recover.disabled = true;
    setBusy(save, true, 'กำลังบันทึก…');
    try {
      const invoke = (payload) =>
        context.dataService.invokeFunction('create-employee', {
          ...payload,
          onboarding_version: 3,
        });
      const readiness = await invoke({ action: 'check' });
      if (!readiness.ok || readiness.data?.onboarding_version !== 3)
        return message.showError(
          'ยังไม่ได้ส่งข้อมูลพนักงาน กรุณาตรวจว่าได้รัน SQL ชุด 46 และ deploy create-employee จาก Build 53 ใน Sandbox แล้ว'
        );
      const { password, ...profile } = values;
      const result = await invoke(
        isRecovery ? { ...profile, action: 'recover' } : { ...profile, password }
      );
      if (!result.ok) return message.showError(result.errorMessage);
      if (
        result.data?.onboarding_version !== 3 ||
        !result.data?.user_id ||
        (isRecovery
          ? result.data.recovered !== true
          : result.data.position_code !== values.position_code ||
            result.data.must_change_password !== true)
      ) {
        return message.showError('ยังยืนยันผลบันทึกไม่ได้ กรุณาตรวจรายการบัญชีพนักงานก่อนส่งซ้ำ');
      }
      form.reset();
      message.showSuccess(
        isRecovery
          ? `บันทึกโปรไฟล์ ${result.data.email} แล้ว ให้พนักงานใช้รหัสชั่วคราวเดิม`
          : `สร้างบัญชี ${result.data.email} แล้ว กรุณาแจ้งอีเมลและรหัสชั่วคราวแก่พนักงานโดยตรง`
      );
      await onCreated();
    } finally {
      setBusy(save, false);
      close.disabled = recover.disabled = false;
    }
  });
  dialog.addEventListener('cancel', (event) => {
    if (save.disabled) event.preventDefault();
  });
  dialog.append(form);
  return dialog;
}
