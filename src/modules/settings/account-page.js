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

  container.append(
    subHeader({ title: 'บัญชีของฉัน', backHref: '#/', search: false }),
    pageBody([
      element('section', { className: 'card' }, [
        element('p', {
          text: [profile.realPositionName, session.user.email].filter(Boolean).join(' · '),
        }),
        form,
      ]),
      element('section', { className: 'card account-actions' }, [
        element('a', {
          className: 'button',
          text: 'เปลี่ยนรหัสผ่าน',
          attributes: { href: '#/reset-password' },
        }),
        createSignOutButton(context),
      ]),
    ])
  );
}
