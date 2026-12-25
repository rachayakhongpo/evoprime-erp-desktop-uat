import { element } from './dom.js';

export function showSaveConfirmation(container, text, onClose, { compact = false } = {}) {
  const dialog = element(
    'dialog',
    {
      className: compact
        ? 'permissions-saved-dialog is-compact-message'
        : 'permissions-saved-dialog',
      attributes: { 'aria-label': text },
    },
    [
      element('h2', { text }),
      element('button', {
        className: 'button is-primary is-compact',
        text: 'ตกลง',
        attributes: { type: 'button', autofocus: true },
        on: { click: () => dialog.close() },
      }),
    ]
  );
  dialog.addEventListener(
    'close',
    () => {
      dialog.remove();
      if (container.isConnected) void onClose();
    },
    { once: true }
  );
  container.append(dialog);
  dialog.showModal();
}
