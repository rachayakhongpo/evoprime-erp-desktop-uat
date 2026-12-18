import { createSignOutButton } from '../../app/auth/no-access-page.js';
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
  const form = element('form', { className: 'form' }, [name.wrapper, message.element, save]);

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    setBusy(save, true);
    const result = await context.dataService.rpc('update_my_full_name', {
      new_full_name: name.input.value,
    });
    setBusy(save, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (context.onEditSaved) await context.onEditSaved();
    await context.sessionStore.reloadProfile();
  });

  const image = element('input', {
    attributes: { type: 'file', accept: 'image/png,image/webp', required: true },
  });
  const signatureStatus = createMessage();
  const signatureSave = element('button', {
    className: 'button is-primary',
    text: 'บันทึกลายเซ็น',
    attributes: { type: 'submit' },
  });
  const signatureForm = element('form', { className: 'form' }, [
    element('label', { className: 'field' }, ['ไฟล์ลายเซ็น PNG หรือ WebP (ไม่เกิน 2 MB)', image]),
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
      signatureStatus.showSuccess('บันทึกลายเซ็นแล้ว');
    } finally {
      setBusy(signatureSave, false);
    }
  });

  container.append(
    subHeader({ title: 'บัญชีของฉัน', backHref: '#/', search: false }),
    pageBody([
      element('div', { className: 'account-workspace' }, [
        element('header', { className: 'account-identity' }, [
          element('span', {
            className: 'account-avatar',
            text: Array.from(profile.fullName?.trim() || 'E')[0],
            attributes: { 'aria-hidden': 'true' },
          }),
          element('div', {}, [
            element('h2', { text: profile.fullName ?? 'บัญชีของฉัน' }),
            element('p', {
              text: [profile.realPositionName, session.user.email].filter(Boolean).join(' · '),
            }),
          ]),
        ]),
        element('section', { className: 'card' }, [element('h3', { text: 'ข้อมูลส่วนตัว' }), form]),
        element('section', { className: 'card' }, [
          element('h3', { text: 'ลายเซ็นผู้เสนอราคา' }),
          signatureForm,
        ]),
        element('section', { className: 'card account-actions' }, [
          element('a', {
            className: 'button',
            text: 'เปลี่ยนรหัสผ่าน',
            attributes: { href: '#/settings/change-password' },
          }),
          createSignOutButton(context),
        ]),
      ]),
    ])
  );
}
