// @vitest-environment jsdom
import { expect, it } from 'vitest';
import { createListPagination } from '../../src/shared/ui/list-pagination.js';

it('shows ten records, the count, and resets to the first page after a search', () => {
  let rows = Array.from({ length: 21 }, (_, index) => index + 1);
  let visible;
  const pagination = createListPagination(() => {
    visible = pagination.slice(rows);
  });
  const next = pagination.footer.querySelector('[aria-label="ถัดไป"]');
  expect(pagination.slice(rows)).toEqual(rows.slice(0, 10));
  next.click();
  expect(visible).toEqual(rows.slice(10, 20));
  expect(pagination.footer.textContent).toContain('ทั้งหมด 21 รายการ');
  next.click();
  expect(visible).toEqual([21]);
  expect(next.disabled).toBe(true);
  rows = [4, 8];
  pagination.reset();
  expect(pagination.slice(rows)).toEqual(rows);
  expect(pagination.footer.textContent).toContain('หน้า 1/1');
});
