// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { renderForgotPasswordPage } from '../../src/app/auth/forgot-password-page.js';
import { renderLoginPage } from '../../src/app/auth/login-page.js';

it('opens the recovery form before sending any email', async () => {
  const container = document.createElement('div');
  const sendPasswordResetEmail = vi.fn().mockResolvedValue({ ok: true });
  const context = { authService: { sendPasswordResetEmail } };
  renderLoginPage(container, {}, context);
  expect(container.querySelector('a[href="#/forgot-password"]')).not.toBeNull();
  expect(sendPasswordResetEmail).not.toHaveBeenCalled();

  container.replaceChildren();
  renderForgotPasswordPage(container, {}, context);
  expect(container.querySelector('img').getAttribute('src')).toBe('/evo-prime-logo.webp');
  expect(sendPasswordResetEmail).not.toHaveBeenCalled();
  container.querySelector('input[type="email"]').value = 'employee@example.test';
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  expect(sendPasswordResetEmail).toHaveBeenCalledWith(
    'employee@example.test',
    expect.stringMatching(/\?flow=recovery$/)
  );
  await vi.waitFor(() =>
    expect(container.querySelector('[role="status"]').textContent).toBe(
      'กรุณาตรวจสอบกล่องข้อความของ employee@example.test'
    )
  );
});
