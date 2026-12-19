// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { renderAccountPage } from '../../src/modules/settings/account-page.js';

it('confirms a saved name without closing the account page or refreshing the route', async () => {
  const container = document.createElement('main');
  document.body.append(container);
  const updateProfileName = vi.fn();
  const onEditSaved = vi.fn();
  const dialogPrototype = HTMLDialogElement.prototype;
  const previousShow = Object.getOwnPropertyDescriptor(dialogPrototype, 'showModal');
  const previousClose = Object.getOwnPropertyDescriptor(dialogPrototype, 'close');
  Object.defineProperty(dialogPrototype, 'showModal', {
    configurable: true,
    value() {
      this.open = true;
    },
  });
  Object.defineProperty(dialogPrototype, 'close', {
    configurable: true,
    value() {
      this.open = false;
      this.dispatchEvent(new Event('close'));
    },
  });
  try {
    renderAccountPage(
      container,
      {},
      {
        sessionStore: {
          getState: () => ({ profile: { fullName: 'ชื่อเดิม' }, session: { user: { id: 'me' } } }),
          updateProfileName,
        },
        dataService: { rpc: async () => ({ ok: true, data: 'ชื่อใหม่' }) },
        onEditSaved,
      }
    );
    container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
    await vi.waitFor(() => expect(container.querySelector('dialog[open]')).not.toBeNull());
    expect(container.querySelector('.account-identity h2').textContent).toBe('ชื่อใหม่');
    expect(updateProfileName).toHaveBeenCalledWith('ชื่อใหม่', 'me');
    expect(onEditSaved).not.toHaveBeenCalled();
    container.querySelector('dialog button').click();
    expect(container.querySelector('dialog')).toBeNull();
    expect(container.querySelector('.account-workspace')).not.toBeNull();
  } finally {
    if (previousShow) Object.defineProperty(dialogPrototype, 'showModal', previousShow);
    else delete dialogPrototype.showModal;
    if (previousClose) Object.defineProperty(dialogPrototype, 'close', previousClose);
    else delete dialogPrototype.close;
    container.remove();
  }
});
