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

it('checks a challenged email and skips sending when the account does not exist', async () => {
  vi.stubEnv('VITE_UAT_TURNSTILE_SITE_KEY', 'example-site-key');
  const render = vi.fn();
  vi.stubGlobal('turnstile', { render, reset: vi.fn() });
  const container = document.body.appendChild(document.createElement('div'));
  try {
    const sendPasswordResetEmail = vi.fn();
    const invokeFunction = vi.fn().mockResolvedValue({ ok: true, data: { exists: false } });
    renderForgotPasswordPage(
      container,
      {},
      {
        authService: { sendPasswordResetEmail },
        dataService: { invokeFunction },
      }
    );
    await vi.waitFor(() => expect(render).toHaveBeenCalledOnce());
    render.mock.calls[0][1].callback('verified-token');
    container.querySelector('input[type="email"]').value = 'missing@example.test';
    container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
    await vi.waitFor(() =>
      expect(container.querySelector('.form-message').textContent).toContain('ไม่มีอีเมลนี้ในระบบ')
    );
    expect(invokeFunction).toHaveBeenCalledWith('check-recovery-email', {
      email: 'missing@example.test',
      token: 'verified-token',
    });
    expect(sendPasswordResetEmail).not.toHaveBeenCalled();
  } finally {
    container.remove();
    vi.unstubAllEnvs();
    vi.unstubAllGlobals();
  }
});
