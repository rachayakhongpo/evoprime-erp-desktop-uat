import { element } from '../shared/ui/dom.js';

const dialogRoutes = new Set([
  '/settings/account',
  '/settings/users/:id',
  '/settings/data/:entity/:id',
  '/quotations/:id/edit',
  '/purchasing/orders/:id/edit',
  '/rd/:id/edit',
  '/rd/:id/trials/:trialId/edit',
]);

export function isEditDialogRoute(route) {
  return dialogRoutes.has(route.pattern);
}

export function openEditDialog(container, link, { route, params }, context, refresh) {
  const editor = element('div', { className: 'record-edit-content' }, [
    element('p', { text: 'กำลังโหลด…', attributes: { role: 'status' } }),
  ]);
  const busy = () => Boolean(editor.querySelector('button[type=submit]:disabled'));
  const dialog = element(
    'dialog',
    {
      className: 'record-edit-dialog',
      attributes: { 'aria-label': 'แก้ไขข้อมูล' },
    },
    [
      element('div', { className: 'record-edit-controls' }, [
        element('button', {
          className: 'button is-compact',
          text: 'ปิด',
          attributes: { type: 'button', autofocus: true },
          on: {
            click: () => {
              if (!busy()) dialog.close();
            },
          },
        }),
      ]),
      editor,
    ]
  );
  dialog.addEventListener(
    'close',
    () => {
      dialog.remove();
      link.focus();
    },
    { once: true }
  );
  dialog.addEventListener('cancel', (event) => {
    if (busy()) event.preventDefault();
  });
  dialog.addEventListener('click', (event) => {
    const anchor = event.target.closest?.('a');
    if (anchor?.matches('[data-route-back]') || anchor?.textContent.trim() === 'ยกเลิก') {
      event.preventDefault();
      event.stopPropagation();
      if (!busy()) dialog.close();
    }
  });
  container.append(dialog);
  dialog.showModal();
  editor.replaceChildren();
  const onEditSaved = () => {
    if (!dialog.open || !dialog.isConnected) return;
    dialog.close();
    return refresh();
  };
  Promise.resolve()
    .then(() => route.render(editor, params, { ...context, onEditSaved }))
    .catch((error) => {
      console.error(error);
      editor.replaceChildren(
        element('p', { text: 'เปิดข้อมูลสำหรับแก้ไขไม่สำเร็จ กรุณาลองอีกครั้ง' })
      );
    });
}
