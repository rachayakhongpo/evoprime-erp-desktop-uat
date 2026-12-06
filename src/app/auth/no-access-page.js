/**
 * หน้า "เข้าใช้งานไม่ได้" (ชั่วคราว — หน้าตาจะปรับตาม mockup)
 * ทำอะไร: บอกสาเหตุ (ยังไม่มีตำแหน่ง / ถูกปิดใช้งาน / ตำแหน่งไม่มีสิทธิ์) + ปุ่มตรวจอีกครั้ง + ออกจากระบบ
 * เกี่ยวกับใคร: พนักงานใหม่ที่เพิ่งได้ login
 */
import { element } from '../../shared/ui/dom.js';
import { authFrame } from './auth-frame.js';
import { describeNoAccessReason } from './access-control.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';

export function renderNoAccessPage(container, _params, context) {
  const { profile, profileErrorMessage } = context.sessionStore.getState();

  const reason = createMessage();
  if (profileErrorMessage) reason.showError(profileErrorMessage);
  else reason.showInfo(describeNoAccessReason(profile));

  if (profile?.isActive === false) {
    const back = element('a', {
      className: 'auth-link',
      text: 'กลับไปเข้าสู่ระบบ',
      attributes: { href: '#/login' },
      on: {
        click: async (event) => {
          event.preventDefault();
          if (back.getAttribute('aria-busy') === 'true') return;
          back.setAttribute('aria-busy', 'true');
          const result = await context.authService.signOut();
          back.removeAttribute('aria-busy');
          if (!result.ok) return reason.showError(result.errorMessage);
          window.location.hash = '#/login';
        },
      },
    });
    container.append(
      authFrame('บัญชีนี้ถูกปิดการใช้งาน', [
        element('div', { className: 'form disabled-account-content' }, [reason.element, back]),
      ])
    );
    return;
  }

  // ผู้บริหารให้ตำแหน่งแล้ว → กดปุ่มนี้แทนการ logout/login ใหม่
  const retryButton = document.createElement('button');
  retryButton.type = 'button';
  retryButton.className = 'button is-primary';
  retryButton.textContent = 'ตรวจสอบอีกครั้ง';
  retryButton.addEventListener('click', async () => {
    setBusy(retryButton, true, 'กำลังตรวจสอบ...');
    await context.sessionStore.reloadProfile();
    window.location.hash = '#/';
  });

  const signOutButton = createSignOutButton(context);
  container.append(authFrame('ยังเข้าใช้งานไม่ได้', [reason.element, retryButton, signOutButton]));
}

/** ปุ่มออกจากระบบ (ใช้ซ้ำในหน้าตั้งค่า) */
export function createSignOutButton(context) {
  const button = document.createElement('button');
  button.type = 'button';
  button.className = 'button';
  button.textContent = 'ออกจากระบบ';
  button.addEventListener('click', async () => {
    setBusy(button, true, 'กำลังออก...');
    const result = await context.authService.signOut();
    if (!result.ok) {
      setBusy(button, false);
      window.alert(result.errorMessage);
    }
    // sessionStore ได้ยิน SIGNED_OUT → ด่านตรวจพาไปหน้า login เอง
  });
  return button;
}
