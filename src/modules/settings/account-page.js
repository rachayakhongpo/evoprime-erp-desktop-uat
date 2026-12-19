import { createFileChooser } from '../../shared/ui/file-chooser.js';
import { element } from '../../shared/ui/dom.js';
import { createField, createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';

export function renderAccountPage(container, _params, context) {
  const { profile, session } = context.sessionStore.getState();
  const name = createField({ label: 'ชื่อ–นามสกุล', autocomplete: 'name' });
  name.input.value = profile.fullName ?? '';
  name.input.required = true;
  name.input.maxLength = 150;
  const message = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกชื่อ',
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'form account-profile-form' }, [
    name.wrapper,
    message.element,
    save,
  ]);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    setBusy(save, true);
    const result = await context.dataService.rpc('update_my_full_name', {
      new_full_name: name.input.value,
    });
    setBusy(save, false);
    if (!result.ok) return message.showError(result.errorMessage);
    const updated = typeof result.data === 'string' ? result.data : name.input.value.trim();
    context.sessionStore.updateProfileName(updated, session.user.id);
    if (!container.isConnected) return;
    name.input.value = updated;
    identityName.textContent = updated;
    avatar.textContent = Array.from(updated)[0] ?? 'E';
    confirmSaved(save);
  });

  const chooser = createFileChooser({
    label: 'ไฟล์ลายเซ็น PNG หรือ WebP',
    accept: 'image/png,image/webp',
  });
  const image = chooser.input;
  const signatureStatus = createMessage();
  const signatureSave = element('button', {
    className: 'button is-primary',
    text: 'บันทึกลายเซ็น',
    attributes: { type: 'submit' },
  });
  const signatureForm = element('form', { className: 'form account-profile-form' }, [
    element('div', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'ไฟล์ลายเซ็น' }),
      chooser.element,
    ]),
    signatureStatus.element,
    signatureSave,
  ]);
  signatureForm.addEventListener('submit', async (event) => {
    event.preventDefault();
    const file = image.files?.[0];
    if (!file || !['image/png', 'image/webp'].includes(file.type) || file.size > 2097152)
      return signatureStatus.showError('เลือกไฟล์ PNG หรือ WebP ขนาดไม่เกิน 2 MB');
    const extension = file.type === 'image/png' ? 'png' : 'webp';
    const path = `${session.user.id}/${crypto.randomUUID()}.${extension}`;
    setBusy(signatureSave, true);
    try {
      const uploaded = await context.dataService.uploadFile(
        'quote-signatures',
        path,
        file,
        file.type
      );
      if (!uploaded.ok) return signatureStatus.showError(uploaded.errorMessage);
      const saved = await context.dataService.rpc('save_my_quote_signature', { path });
      if (!saved.ok) return signatureStatus.showError(saved.errorMessage);
      signatureForm.reset();
      chooser.displaySelection([]);
      if (container.isConnected) confirmSaved(signatureSave);
    } finally {
      setBusy(signatureSave, false);
    }
  });

  const avatar = element('span', {
    className: 'account-avatar',
    text: Array.from(profile.fullName?.trim() || 'E')[0],
    attributes: { 'aria-hidden': 'true' },
  });
  const identityName = element('h2', { text: profile.fullName ?? 'บัญชีของฉัน' });

  function confirmSaved(trigger) {
    const button = element('button', {
      className: 'button is-primary is-compact',
      text: 'ตกลง',
      attributes: { type: 'button', autofocus: true },
      on: { click: () => dialog.close() },
    });
    const dialog = element(
      'dialog',
      {
        className: 'permissions-saved-dialog',
        attributes: { 'aria-label': 'บันทึกสำเร็จ' },
        on: {
          close: () => {
            dialog.remove();
            trigger.focus();
          },
        },
      },
      [element('h2', { text: 'บันทึกสำเร็จ' }), button]
    );
    container.append(dialog);
    dialog.showModal();
  }

  container.append(
    subHeader({ title: 'บัญชีของฉัน', backHref: '#/', search: false }),
    pageBody([
      element('div', { className: 'account-workspace' }, [
        element('header', { className: 'account-identity' }, [
          avatar,
          element('div', {}, [
            identityName,
            element('p', {
              text: [profile.realPositionName, session.user.email].filter(Boolean).join(' · '),
            }),
          ]),
        ]),
        element('section', { className: 'card account-profile-panel' }, [
          element('h3', { text: 'ข้อมูลส่วนตัว' }),
          form,
        ]),
        element('section', { className: 'card account-profile-panel' }, [
          element('h3', { text: 'ลายเซ็น' }),
          signatureForm,
        ]),
      ]),
    ])
  );
}
