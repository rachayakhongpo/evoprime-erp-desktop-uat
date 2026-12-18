// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { startRouter } from '../../src/app/router.js';
import { subHeader } from '../../src/shared/ui/page-header.js';

it('returns to the actual previous workspace and uses a safe fallback on direct entry', async () => {
  const contentElement = document.createElement('main');
  const routes = ['/', '/warehouse', '/quotations'].map((pattern) => ({
    pattern,
    render: (content) => content.append(subHeader({ title: pattern, backHref: '#/settings' })),
  }));
  window.history.replaceState(null, '', '#/warehouse');
  const router = startRouter({ routes, notFoundRoute: routes[0], contentElement });

  window.location.hash = '#/quotations';
  await vi.waitFor(() =>
    expect(contentElement.querySelector('h1').textContent).toBe('/quotations')
  );
  await router.rerender();
  contentElement.querySelector('[data-route-back]').click();
  await vi.waitFor(() => expect(window.location.hash).toBe('#/warehouse'));

  // A bookmark with no ERP predecessor should use the breadcrumb fallback.
  window.history.replaceState(null, '', '#/quotations');
  await router.rerender();
  contentElement.querySelector('[data-route-back]').click();
  expect(window.location.hash).toBe('#/');
});

it.each(['resolve', 'reject'])(
  'keeps the active page when an earlier menu load finishes with %s',
  async (outcome) => {
    const contentElement = document.createElement('main');
    const pendingPo = Promise.withResolvers();
    const routes = [
      {
        pattern: '/customer-pos',
        async render(page) {
          await pendingPo.promise;
          page.append('PO ลูกค้า');
        },
      },
      {
        pattern: '/quotations',
        render(page) {
          page.append('ใบเสนอราคา');
        },
      },
    ];
    window.history.replaceState(null, '', '#/customer-pos');
    const router = startRouter({ routes, notFoundRoute: routes[1], contentElement });
    window.history.replaceState(null, '', '#/quotations');
    await router.rerender();
    if (outcome === 'resolve') pendingPo.resolve();
    else pendingPo.reject(new Error('PO request failed'));
    await pendingPo.promise.catch(() => {});
    expect(contentElement.textContent).toBe('ใบเสนอราคา');
  }
);
