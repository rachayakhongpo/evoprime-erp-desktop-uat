/**
 * หน้าเข้าสู่ระบบ (ชั่วคราว — หน้าตาจะปรับตาม mockup เฟส 1)
 * ทำอะไร: ฟอร์มอีเมล + รหัสผ่าน · ปุ่ม "ลืมรหัสผ่าน" ส่งอีเมลรีเซ็ต
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ: ปุ่มกดซ้ำไม่ได้ระหว่างรอ (DEVELOPER-GUIDE 6) · ไม่บอกว่าอีเมลมีในระบบหรือไม่
 */
import { authFrame } from './auth-frame.js';
import { buildRecoveryRedirectUrl } from './password-recovery.js';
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
  const message = createMessage();

  const submitButton = document.createElement('button');
  submitButton.type = 'submit';
  submitButton.className = 'button is-primary';
  submitButton.textContent = 'เข้าสู่ระบบ';

  const forgotButton = document.createElement('button');
  forgotButton.type = 'button';
  forgotButton.className = 'button is-link';
  forgotButton.textContent = 'ลืมรหัสผ่าน?';

  form.append(
    emailField.wrapper,
    passwordField.wrapper,
    message.element,
    submitButton,
    forgotButton
  );
  container.append(authFrame('เข้าสู่ระบบ', [form]));

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    message.clear();
    setBusy(submitButton, true, 'กำลังเข้าสู่ระบบ...');
    const result = await context.authService.signIn(
      emailField.input.value,
      passwordField.input.value
    );
    setBusy(submitButton, false);
    // สำเร็จ: sessionStore ได้ยินเหตุการณ์ SIGNED_IN แล้วพาไปหน้าแรกเอง
    if (!result.ok) message.showError(result.errorMessage);
  });

  forgotButton.addEventListener('click', async () => {
    message.clear();
    if (!emailField.input.value.trim()) {
      message.showError('กรอกอีเมลก่อน แล้วกด "ลืมรหัสผ่าน?" อีกครั้ง');
      return;
    }
    setBusy(forgotButton, true, 'กำลังส่ง...');
    const result = await context.authService.sendPasswordResetEmail(
      emailField.input.value,
      buildRecoveryRedirectUrl(window.location.origin)
    );
    setBusy(forgotButton, false);
    // ตอบเหมือนกันทุกกรณีที่ส่งได้ (ไม่บอกว่าอีเมลนี้มีในระบบหรือไม่)
    if (result.ok)
      message.showSuccess('ถ้าอีเมลนี้มีในระบบ จะได้รับลิงก์ตั้งรหัสผ่านใหม่ภายในไม่กี่นาที');
    else message.showError(result.errorMessage);
  });
}
