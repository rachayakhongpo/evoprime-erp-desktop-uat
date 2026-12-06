/**
 * หน้าตั้งรหัสผ่านใหม่ (ชั่วคราว — หน้าตาจะปรับตาม mockup)
 * ทำอะไร: เปิดจากลิงก์ในอีเมล "ลืมรหัสผ่าน" (ตอนนั้นระบบ login ให้ชั่วคราวแล้ว) ให้ตั้งรหัสใหม่
 * เกี่ยวกับใคร: ทุกคน
 */
import { createSignOutButton } from './no-access-page.js';
import { ICONS } from '../../shared/ui/icons.js';
import { element } from '../../shared/ui/dom.js';
import { subHeader, pageBody } from '../../shared/ui/page-header.js';
import { authFrame } from './auth-frame.js';
import { validateNewPassword } from './password-recovery.js';
import { createField, createMessage, setBusy } from '../../shared/ui/form-helpers.js';

export function renderResetPasswordPage(container, _params, context, { inAccount = false } = {}) {
  const firstLogin = context.sessionStore.getState().profile?.mustChangePassword;
  const form = document.createElement('form');
  form.className = 'form';
  const newPasswordField = createField({
    label: 'รหัสผ่านใหม่',
    type: 'password',
    autocomplete: 'new-password',
  });
  const confirmField = createField({
    label: 'พิมพ์รหัสผ่านใหม่อีกครั้ง',
    type: 'password',
    autocomplete: 'new-password',
  });
  const message = createMessage();
  const submitButton = document.createElement('button');
  submitButton.type = 'submit';
  submitButton.className = 'button is-primary';
  submitButton.textContent = 'บันทึกรหัสผ่านใหม่';

  form.append(newPasswordField.wrapper, confirmField.wrapper, message.element, submitButton);
  if (inAccount)
    container.append(subHeader({ title: 'เปลี่ยนรหัสผ่าน', search: false }), pageBody([form]));
  else
    container.append(
      authFrame(firstLogin ? 'ตั้งรหัสผ่านสำหรับการเข้าใช้ครั้งแรก' : 'เปลี่ยนรหัสผ่าน', [
        form,
        firstLogin
          ? createSignOutButton(context)
          : element(
              'a',
              {
                className: 'auth-link auth-home-link',
                iconHtml: ICONS.arrowLeft,
                attributes: { href: '#/' },
              },
              ['กลับหน้าหลัก']
            ),
      ])
    );

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    message.clear();
    const validationError = validateNewPassword(
      newPasswordField.input.value,
      confirmField.input.value
    );
    if (validationError) {
      message.showError(validationError);
      return;
    }
    setBusy(submitButton, true, 'กำลังบันทึก...');
    const result = await context.authService.updatePassword(newPasswordField.input.value);
    setBusy(submitButton, false);
    if (!result.ok) {
      message.showError(result.errorMessage);
      return;
    }
    if (inAccount) {
      form.reset();
      message.showSuccess('เปลี่ยนรหัสผ่านแล้ว');
      return;
    }
    await context.sessionStore.reloadProfile();
    form.reset();
    message.showSuccess('เปลี่ยนรหัสผ่านแล้ว');
    window.location.hash = '#/';
  });
}
