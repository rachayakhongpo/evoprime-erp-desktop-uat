// @vitest-environment jsdom
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { renderCompanyProfilePage } from '../../src/modules/settings/company-profile-page.js';

const sessionStore = { getState: () => ({ profile: { positionCode: 'executive' } }) };

beforeEach(() => {
  vi.stubGlobal('HTMLDialogElement', window.HTMLDialogElement);
  Object.defineProperty(HTMLDialogElement.prototype, 'showModal', {
    configurable: true,
    value() {
      this.setAttribute('open', '');
    },
  });
  Object.defineProperty(HTMLDialogElement.prototype, 'close', {
    configurable: true,
    value() {
      this.removeAttribute('open');
      this.dispatchEvent(new Event('close'));
    },
  });
});
afterEach(() => {
  delete HTMLDialogElement.prototype.showModal;
  delete HTMLDialogElement.prototype.close;
  vi.unstubAllGlobals();
  document.body.replaceChildren();
});

it('saves an empty company form against the loaded record', async () => {
  const container = document.createElement('div');
  document.body.append(container);
  const update = vi.fn().mockResolvedValue({ ok: true, data: { logo_path: null } });
  await renderCompanyProfilePage(
    container,
    {},
    {
      sessionStore,
      dataService: {
        list: async () => ({ ok: true, data: [{ id: 'company-id' }] }),
        update,
      },
    }
  );
  container.querySelector('form').dispatchEvent(new Event('submit'));
  await vi.waitFor(() =>
    expect(update).toHaveBeenCalledWith('company_profile', 'company-id', {
      name: '',
      tax_id: null,
      phone: null,
      email: null,
      address: null,
      logo_path: null,
    })
  );
  await vi.waitFor(() =>
    expect(container.querySelector('dialog[open]')?.textContent).toContain('บันทึกข้อมูลบริษัทแล้ว')
  );
  container.querySelector('dialog button').click();
  expect(container.querySelector('dialog')).toBeNull();
  expect(container.querySelector('form')).not.toBeNull();
});

it('shows a data load issue and avoids saving against an undefined ID', async () => {
  const container = document.createElement('div');
  await renderCompanyProfilePage(
    container,
    {},
    {
      sessionStore,
      dataService: { list: async () => ({ ok: true, data: [] }) },
    }
  );
  expect(container.textContent).toContain('ไม่พบรายการตั้งค่าบริษัท');
  expect(container.querySelector('form')).toBeNull();
});
