import { element } from '../../shared/ui/dom.js';
import { createField, createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { authFrame } from './auth-frame.js';
import { buildRecoveryRedirectUrl } from './password-recovery.js';

export function renderForgotPasswordPage(container, _params, context) {
  const email = createField({
    label: 'อีเมลที่ใช้เข้าสู่ระบบ',
    type: 'email',
    autocomplete: 'email',
  });
  email.input.required = true;
  const message = createMessage();
  const submit = element('button', {
    text: 'ส่งลิงก์ตั้งรหัสผ่านใหม่',
    className: 'button is-primary',
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'form' }, [
    email.wrapper,
    message.element,
    submit,
    element('a', {
      className: 'auth-link',
      text: 'กลับไปเข้าสู่ระบบ',
      attributes: { href: '#/login' },
    }),
  ]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    message.clear();
    const address = email.input.value.trim();
    setBusy(submit, true, 'กำลังส่ง…');
    const checked = await context.dataService.invokeFunction('check-recovery-email', {
      email: address,
    });
    if (!checked.ok || checked.data?.exists !== true) {
      setBusy(submit, false);
      return message.showError(
        checked.ok && checked.data?.exists === false
          ? 'ไม่มีอีเมลนี้ในระบบ กรุณาตรวจสอบอีเมลใหม่อีกครั้ง'
          : (checked.errorMessage ?? 'ตรวจสอบอีเมลไม่ได้ กรุณาลองใหม่')
      );
    }
    const result = await context.authService.sendPasswordResetEmail(
      address,
      buildRecoveryRedirectUrl(window.location.origin)
    );
    setBusy(submit, false);
    if (!result.ok) return message.showError(result.errorMessage);
    message.showSuccess(`กรุณาตรวจสอบกล่องข้อความของ ${address}`);
  });
  container.append(authFrame('ลืมรหัสผ่าน', [form]));
}
