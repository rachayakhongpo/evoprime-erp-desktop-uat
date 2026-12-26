// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { renderForgotPasswordPage } from '../../src/app/auth/forgot-password-page.js';
import { renderLoginPage } from '../../src/app/auth/login-page.js';

it('opens the recovery form before sending any email', async () => {
  const container = document.createElement('div');
  const sendPasswordResetEmail = vi.fn().mockResolvedValue({ ok: true });
  const context = {
    authService: { sendPasswordResetEmail },
    dataService: { invokeFunction: async () => ({ ok: true, data: { exists: true } }) },
  };
  renderLoginPage(container, {}, context);
  expect(container.querySelector('a[href="#/forgot-password"]')).not.toBeNull();
  expect(sendPasswordResetEmail).not.toHaveBeenCalled();

  container.replaceChildren();
  renderForgotPasswordPage(container, {}, context);
  expect(container.querySelector('img').getAttribute('src')).toBe('/evo-prime-logo-v45.webp');
  expect(sendPasswordResetEmail).not.toHaveBeenCalled();
  container.querySelector('input[type="email"]').value = 'employee@example.test';
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  await vi.waitFor(() =>
    expect(sendPasswordResetEmail).toHaveBeenCalledWith(
      'employee@example.test',
      expect.stringMatching(/\?flow=recovery$/)
    )
  );
  await vi.waitFor(() =>
    expect(container.querySelector('[role="status"]').textContent).toBe(
      'กรุณาตรวจสอบกล่องข้อความของ employee@example.test'
    )
  );
});

it.each([
  [renderForgotPasswordPage, 'ไม่มีอีเมลนี้ในระบบ'],
  [renderLoginPage, 'ไม่พบข้อมูลการลงทะเบียน กรุณาติดต่อเจ้าหน้าที่ไอที'],
])('checks the submitted email without a challenge', async (render, expected) => {
  const container = document.createElement('div');
  const sendPasswordResetEmail = vi.fn();
  const invokeFunction = vi.fn().mockResolvedValue({ ok: true, data: { exists: false } });
  render(
    container,
    {},
    {
      authService: {
        sendPasswordResetEmail,
        signIn: async () => ({ ok: false, errorCode: 'invalid_credentials' }),
      },
      dataService: { invokeFunction },
    }
  );
  container.querySelector('input[type="email"]').value = 'missing@example.test';
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  await vi.waitFor(() =>
    expect(container.querySelector('.form-message').textContent).toContain(expected)
  );
  expect(invokeFunction).toHaveBeenCalledWith('check-recovery-email', {
    email: 'missing@example.test',
  });
  expect(sendPasswordResetEmail).not.toHaveBeenCalled();
});

it('requests recovery through Auth when the directory check is unavailable', async () => {
  const container = document.createElement('div');
  const sendPasswordResetEmail = vi.fn().mockResolvedValue({ ok: true });
  renderForgotPasswordPage(
    container,
    {},
    {
      authService: { sendPasswordResetEmail },
      dataService: { invokeFunction: async () => ({ ok: false, errorMessage: '404' }) },
    }
  );
  container.querySelector('input[type="email"]').value = 'employee@example.test';
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  await vi.waitFor(() => expect(container.textContent).toContain('หากมีบัญชีสำหรับอีเมลนี้'));
  expect(sendPasswordResetEmail).toHaveBeenCalledOnce();
});

it('lets the employee reveal and hide the password while keeping password-manager hints', () => {
  const container = document.createElement('div');
  renderLoginPage(container, {}, {});
  const password = container.querySelector('[name="password"]');
  const toggle = container.querySelector('[aria-controls="login-password"]');
  expect(password.autocomplete).toBe('current-password');
  toggle.click();
  expect(password.type).toBe('text');
  toggle.click();
  expect(password.type).toBe('password');
});
