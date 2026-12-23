// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { renderCustomerPoListPage } from '../../src/modules/customers/customer-po-list-page.js';
import { renderUsersPage } from '../../src/modules/settings/users-page.js';
import { element } from '../../src/shared/ui/dom.js';
import { pageBody, subHeader } from '../../src/shared/ui/page-header.js';
import { observePageSearch } from '../../src/shared/ui/page-search.js';

it('filters only rendered page records and keeps the add action next to search', async () => {
  const container = element('main');
  const add = element('a', { text: 'เพิ่มสินค้า' });
  const row = (value) => element('div', { className: 'list-item', text: value });
  const e01 = row('E01 สินค้าทดสอบ');
  const e02 = row('E02 สินค้าอื่น');
  const list = pageBody([e01, e02]);
  observePageSearch(container);
  container.append(subHeader({ title: 'สินค้า', actions: [add] }), list);
  await vi.waitFor(() => expect(add.nextElementSibling.querySelector('button')).toBeTruthy());
  const input = container.querySelector('input[type="search"]');
  input.value = 'e01 ทดสอบ';
  input.dispatchEvent(new Event('input'));
  expect(e01.classList.contains('page-search-excluded')).toBe(false);
  expect(e02.classList.contains('page-search-excluded')).toBe(true);

  const changed = row('สินค้าแท็บใหม่ E03');
  list.replaceChildren(changed);
  await vi.waitFor(() => expect(changed.classList.contains('page-search-excluded')).toBe(true));
});

it('searches employees by name and nickname without searching phone numbers or calling the API again', async () => {
  const container = element('main');
  const dataService = {
    list: vi.fn().mockResolvedValue({
      ok: true,
      data: [
        { id: 'a', full_name: 'สมใจ ใจดี', nickname: 'น้ำ', phone: '0812345678', is_active: true },
        { id: 'b', full_name: 'สมนึก นามสกุล', nickname: 'บี', is_active: true },
      ],
    }),
  };
  await renderUsersPage(
    container,
    {},
    {
      dataService,
      sessionStore: { getState: () => ({ profile: { realPositionCode: 'developer' } }) },
    }
  );
  const input = container.querySelector('input[type="search"]');
  expect(input.hidden).toBe(false);
  expect(input.parentElement.previousElementSibling.textContent).toContain('สร้างบัญชีพนักงาน');
  expect(container.querySelector('.list a[aria-label="แก้ไข สมใจ ใจดี"]')).not.toBeNull();
  expect(container.querySelector('.list a[aria-label="ดูข้อมูล สมใจ ใจดี"]')).not.toBeNull();
  input.value = 'ใจดี น้ำ';
  input.dispatchEvent(new Event('input'));
  expect(container.querySelector('.list').textContent).toContain('สมใจ');
  expect(container.querySelector('.list').textContent).not.toContain('สมนึก');
  input.value = '0812345678';
  input.dispatchEvent(new Event('input'));
  expect(container.querySelector('.empty-state').textContent).toContain('ไม่พบพนักงาน');
  expect(dataService.list).toHaveBeenCalledTimes(1);
  const [[relation, options]] = dataService.list.mock.calls;
  expect(relation).toBe('profiles');
  expect(options.select).toContain('position_code');
  expect(options.select).not.toContain('positions(');
});

it('searches customer POs by customer and reference as soon as the list opens', async () => {
  const container = element('main');
  observePageSearch(container);
  await renderCustomerPoListPage(
    container,
    {},
    {
      dataService: {
        list: async () => ({
          ok: true,
          data: [
            {
              id: 'one',
              status: 'open',
              document_number: 'PO-01',
              customers: { name: 'เอโว' },
              customer_reference: 'REF-A',
            },
            {
              id: 'two',
              status: 'open',
              document_number: 'PO-02',
              customers: { name: 'ไพรม์' },
            },
          ],
        }),
      },
      sessionStore: { getState: () => ({ profile: { positionCode: 'executive' } }) },
    }
  );
  const input = container.querySelector('input[type="search"]');
  expect(input.hidden).toBe(false);
  input.value = 'เอโว ref-a';
  input.nextElementSibling.click();
  const rows = [...container.querySelectorAll('[data-page-search-text]')];
  expect(rows.map((row) => row.querySelector('a').getAttribute('href'))).toEqual([
    '#/customer-pos/one/view',
  ]);
  expect(input.hidden).toBe(false);
});
