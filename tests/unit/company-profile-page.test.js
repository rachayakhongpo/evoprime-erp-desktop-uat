// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { renderCompanyProfilePage } from '../../src/modules/settings/company-profile-page.js';

const sessionStore = { getState: () => ({ profile: { positionCode: 'executive' } }) };

it('saves an empty company form against the loaded record', async () => {
  const container = document.createElement('div');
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
  await vi.waitFor(() => expect(container.textContent).toContain('บันทึกข้อมูลบริษัทแล้ว'));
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
