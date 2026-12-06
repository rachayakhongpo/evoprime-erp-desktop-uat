// @vitest-environment jsdom
import { it, expect, vi } from 'vitest';
import { startRouter } from '../../src/app/router.js';
import { element } from '../../src/shared/ui/dom.js';

it('opens an edit route over its parent and refreshes that parent after saving', async () => {
  const prototype = window.HTMLDialogElement.prototype;
  prototype.showModal = function () {
    this.open = true;
  };
  prototype.close = function () {
    this.open = false;
    this.dispatchEvent(new Event('close'));
  };
  const container = element('main');
  document.body.append(container);
  window.history.replaceState(null, '', '#/settings/users');
  const list = vi.fn((content) =>
    content.append(
      element('a', {
        text: 'แก้ไข',
        attributes: { href: '#/settings/users/one' },
      })
    )
  );
  const edit = vi.fn((content, { id }, { onEditSaved }) =>
    content.append(element('button', { text: id, on: { click: onEditSaved } }))
  );
  startRouter({
    routes: [
      { pattern: '/settings/users', render: list },
      { pattern: '/settings/users/:id', render: edit },
    ],
    notFoundRoute: { render: () => {} },
    contentElement: container,
  });

  container.querySelector('a').click();
  await vi.waitFor(() => expect(edit).toHaveBeenCalledOnce());
  expect(window.location.hash).toBe('#/settings/users');
  expect(container.querySelector('dialog[open]')).toBeTruthy();
  expect(container.querySelector('a').textContent).toBe('แก้ไข');
  container.querySelector('.record-edit-content button').click();
  await vi.waitFor(() => expect(list).toHaveBeenCalledTimes(2));
  expect(container.querySelector('dialog')).toBeNull();
  expect(window.location.hash).toBe('#/settings/users');
});
