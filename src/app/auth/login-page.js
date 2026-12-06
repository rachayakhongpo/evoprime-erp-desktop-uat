/**
 * หน้าเข้าสู่ระบบ (ชั่วคราว — หน้าตาจะปรับตาม mockup เฟส 1)
 * ทำอะไร: ฟอร์มอีเมล + รหัสผ่าน · ปุ่ม "ลืมรหัสผ่าน" ส่งอีเมลรีเซ็ต
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ: ปุ่มกดซ้ำไม่ได้ระหว่างรอ (DEVELOPER-GUIDE 6)
 */
import { startRecoveryChallenge } from './recovery-challenge.js';
import { authFrame } from './auth-frame.js';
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
  const message = createMessage();
  const siteKey = import.meta.env.VITE_UAT_TURNSTILE_SITE_KEY?.trim();
  let pendingAddress = null;
  let challengeHost;
  let resetChallenge;
  emailField.input.addEventListener('input', () => {
    pendingAddress = null;
  });

  async function checkFailedAddress(token) {
    const address = pendingAddress;
    if (!token || !address || !form.isConnected) return;
    pendingAddress = null;
    const result = await context.dataService.invokeFunction('check-recovery-email', {
      email: address,
      token,
    });
    if (!pendingAddress) resetChallenge?.();
    if (!form.isConnected || pendingAddress || emailField.input.value.trim() !== address) return;
    if (result.ok && result.data?.exists === false) {
      message.showError('ไม่พบข้อมูลการลงทะเบียน กรุณาติดต่อเจ้าหน้าที่ไอที');
    } else {
      message.showError('อีเมลหรือรหัสผ่านไม่ถูกต้อง');
    }
  }

  function requestAddressCheck(address) {
    pendingAddress = address;
    message.showError('กรุณายืนยันว่าไม่ใช่โปรแกรมอัตโนมัติเพื่อตรวจสอบอีเมล');
    if (challengeHost) {
      resetChallenge?.();
      return;
    }
    challengeHost = element('div');
    message.element.before(challengeHost);
    const showChallengeError = () => message.showError('อีเมลหรือรหัสผ่านไม่ถูกต้อง');
    startRecoveryChallenge(challengeHost, siteKey, checkFailedAddress, showChallengeError)
      .then((reset) => {
        resetChallenge = reset;
      })
      .catch(() => {
        challengeHost.remove();
        challengeHost = null;
        showChallengeError();
      });
  }

  const submitButton = document.createElement('button');
  submitButton.type = 'submit';
  submitButton.className = 'button is-primary';
  submitButton.textContent = 'เข้าสู่ระบบ';

  const forgotLink = element('a', {
    className: 'auth-link',
    text: 'ลืมรหัสผ่าน?',
    attributes: { href: '#/forgot-password' },
  });

  form.append(emailField.wrapper, passwordField.wrapper, message.element, submitButton, forgotLink);
  container.append(authFrame('เข้าสู่ระบบ', [form]));

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    message.clear();
    setBusy(submitButton, true, 'กำลังเข้าสู่ระบบ...');
    pendingAddress = null;
    const address = emailField.input.value.trim();
    const result = await context.authService.signIn(address, passwordField.input.value);
    setBusy(submitButton, false);
    // สำเร็จ: sessionStore ได้ยินเหตุการณ์ SIGNED_IN แล้วพาไปหน้าแรกเอง
    if (
      result.errorCode === 'invalid_credentials' &&
      siteKey &&
      address === emailField.input.value.trim()
    ) {
      requestAddressCheck(address);
    } else if (!result.ok) {
      message.showError(result.errorMessage);
    }
  });
}
