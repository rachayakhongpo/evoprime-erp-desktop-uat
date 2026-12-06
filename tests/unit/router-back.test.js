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
