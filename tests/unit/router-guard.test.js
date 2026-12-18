// @vitest-environment jsdom
/** เทสต์ router + ด่านตรวจ: ยังไม่ login เปิดหน้างาน ต้องถูกพาไปหน้า login */
import { afterEach, describe, expect, it, vi } from 'vitest';
import { startRouter } from '../../src/app/router.js';

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));

describe('startRouter + beforeRender', () => {
  afterEach(() => {
    window.location.hash = '';
  });

  it('ถูกพาไปหน้าอื่น → วาดหน้าปลายทาง ไม่วาดหน้าเดิม', async () => {
    const renderSettings = vi.fn();
    const renderLogin = vi.fn((container) => {
      container.textContent = 'login';
    });
    const contentElement = document.createElement('main');
    window.location.hash = '#/settings';

    startRouter({
      routes: [
        { pattern: '/settings', render: renderSettings },
        { pattern: '/login', render: renderLogin, isLogin: true },
      ],
      notFoundRoute: { render: vi.fn() },
      contentElement,
      context: { name: 'context' },
      beforeRender: (route) => (route.isLogin ? null : '/login'),
    });
    await flush();
    await flush();

    expect(window.location.hash).toBe('#/login');
    expect(renderSettings).not.toHaveBeenCalled();
    expect(renderLogin).toHaveBeenCalledWith(expect.any(HTMLElement), {}, { name: 'context' });
    expect(contentElement.textContent).toBe('login');
  });
});
