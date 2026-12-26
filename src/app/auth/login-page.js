/**
 * หน้าเข้าสู่ระบบ (ชั่วคราว — หน้าตาจะปรับตาม mockup เฟส 1)
 * ทำอะไร: ฟอร์มอีเมล + รหัสผ่าน · ปุ่ม "ลืมรหัสผ่าน" ส่งอีเมลรีเซ็ต
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ: ปุ่มกดซ้ำไม่ได้ระหว่างรอ (DEVELOPER-GUIDE 6)
 */
import { authFrame } from './auth-frame.js';
import { ICONS } from '../../shared/ui/icons.js';
import { element } from '../../shared/ui/dom.js';
import { createField, createMessage, setBusy } from '../../shared/ui/form-helpers.js';

export function renderLoginPage(container, _params, context) {
  const form = document.createElement('form');
  form.className = 'form';
  const emailField = createField({
    label: 'Username (อีเมลพนักงาน)',
    type: 'email',
    autocomplete: 'username',
  });
  const passwordField = createField({
    label: 'รหัสผ่าน',
    type: 'password',
    autocomplete: 'current-password',
  });
  emailField.input.name = 'username';
  passwordField.input.name = 'password';
  passwordField.input.id = 'login-password';
  const toggle = element('button', {
    iconHtml: ICONS.eyeOff,
    className: 'login-password-toggle',
    attributes: { type: 'button', 'aria-controls': 'login-password', 'aria-label': 'แสดงรหัสผ่าน' },
    on: {
      click: () => {
        const reveal = passwordField.input.type === 'password';
        passwordField.input.type = reveal ? 'text' : 'password';
        toggle.innerHTML = reveal ? ICONS.eye : ICONS.eyeOff;
        toggle.setAttribute('aria-label', reveal ? 'ซ่อนรหัสผ่าน' : 'แสดงรหัสผ่าน');
      },
    },
  });
  form.autocomplete = 'on';
  const remember = element('input', { attributes: { type: 'checkbox', name: 'remember' } });
  const rememberField = element('label', { className: 'login-remember' }, [
    remember,
    'จดจำการเข้าสู่ระบบบนเครื่องนี้',
  ]);
  const message = createMessage();
  const submitButton = document.createElement('button');
  submitButton.type = 'submit';
  submitButton.className = 'button is-primary';
  submitButton.textContent = 'เข้าสู่ระบบ';

  const forgotLink = element('a', {
    className: 'auth-link',
    text: 'ลืมรหัสผ่าน?',
    attributes: { href: '#/forgot-password' },
  });

  form.append(
    emailField.wrapper,
    element('div', { className: 'field' }, [
      element('label', {
        className: 'field-label',
        text: 'รหัสผ่าน',
        attributes: { for: 'login-password' },
      }),
      element('div', { className: 'login-password-field' }, [passwordField.input, toggle]),
    ]),
    rememberField,
    message.element,
    submitButton,
    forgotLink
  );
  container.append(authFrame('เข้าสู่ระบบ', [form]));

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    if (submitButton.disabled) return;
    message.clear();
    setBusy(submitButton, true, 'กำลังเข้าสู่ระบบ...');
    const address = emailField.input.value.trim();
    try {
      const result = await context.authService.signIn(
        address,
        passwordField.input.value,
        remember.checked
      );
      if (result.ok || address !== emailField.input.value.trim()) return;
      if (result.errorCode === 'invalid_credentials') {
        const checked = await context.dataService.invokeFunction('check-recovery-email', {
          email: address,
        });
        if (address !== emailField.input.value.trim()) return;
        if (checked.ok && checked.data?.exists === false) {
          return message.showError('ไม่พบข้อมูลการลงทะเบียน กรุณาติดต่อเจ้าหน้าที่ไอที');
        }
      }
      message.showError(result.errorMessage);
    } finally {
      setBusy(submitButton, false);
    }
  });
}
