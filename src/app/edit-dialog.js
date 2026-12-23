import { showSaveConfirmation } from '../shared/ui/save-confirmation.js';
import { closeIcon } from '../shared/ui/icon-actions.js';
import { element } from '../shared/ui/dom.js';

const dialogRoutes = new Set([
  '/settings/account',
  '/settings/change-password',
  '/settings/users/:id',
  '/settings/users/:id/view',
  '/settings/data/:entity/:id',
  '/settings/data/customers/:id/view',
  '/settings/data/material-groups/:id/view',
  '/quotations/:id/edit',
  '/purchasing/orders/:id/edit',
  '/rd/:id/edit',
  '/rd/:id/trials/:trialId/edit',
]);

export function isEditDialogRoute(route) {
  return dialogRoutes.has(route.pattern) || /\/new(?:\/:[^/]+)?$/.test(route.pattern);
}

export function openEditDialog(container, link, { route, params }, context, refresh) {
  const viewOnly = route.pattern.endsWith('/view');
  const successText =
    route.pattern === '/stock/rm/new'
      ? 'บันทึกข้อมูลสาร RM สำเร็จ'
      : route.pattern === '/settings/data/:entity/new' && params.entity === 'material-groups'
        ? 'บันทึกกลุ่มสารใหม่เรียบร้อย'
        : null;
  let dialogLabel = 'เพิ่มข้อมูล';
  if (dialogRoutes.has(route.pattern)) dialogLabel = 'แก้ไขข้อมูล';
  if (viewOnly)
    dialogLabel = route.pattern.startsWith('/settings/users/')
      ? 'ข้อมูลพนักงาน'
      : route.pattern.includes('material-groups')
        ? 'ข้อมูลกลุ่มสาร'
        : 'ข้อมูลลูกค้า';
  const editor = element('div', { className: 'record-edit-content' });
  const loading = element('p', {
    className: 'record-edit-loading',
    text: 'กำลังโหลด…',
    attributes: { role: 'status' },
  });
  const title = element('h2', {
    className: 'record-edit-title',
    text: dialogLabel,
  });
  const busy = () => Boolean(editor.querySelector('button[type=submit]:disabled'));
  const dialog = element(
    'dialog',
    {
      className: [
        'record-edit-dialog',
        viewOnly && 'customer-view-dialog',
        route.pattern === '/settings/change-password' && 'password-change-dialog',
      ]
        .filter(Boolean)
        .join(' '),
      attributes: { 'aria-label': dialogLabel },
    },
    [
      element('header', { className: 'record-edit-controls' }, [
        title,
        closeIcon(() => {
          if (!busy()) dialog.close();
        }),
      ]),
      loading,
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
  const onEditSaved = () => {
    if (!dialog.open || !dialog.isConnected) return;
    if (successText) {
      dialog.addEventListener(
        'close',
        () => {
          if (container.isConnected) showSaveConfirmation(container, successText, refresh);
        },
        { once: true }
      );
      dialog.close();
      return;
    }
    dialog.close();
    return refresh();
  };
  Promise.resolve()
    .then(() =>
      route.render(
        editor,
        params,
        dialogRoutes.has(route.pattern) || successText ? { ...context, onEditSaved } : context
      )
    )
    .then(() => {
      const header = editor.querySelector(':scope > .sub-header');
      const pageTitle = header?.querySelector('.sub-header-title');
      if (pageTitle?.textContent) {
        title.textContent = pageTitle.textContent;
        dialog.setAttribute('aria-label', title.textContent);
        header.classList.add('record-edit-original-header');
      }
    })
    .catch((error) => {
      console.error(error);
      editor.replaceChildren(element('p', { text: 'เปิดข้อมูลไม่สำเร็จ กรุณาลองอีกครั้ง' }));
    })
    .finally(() => loading.remove());
}
