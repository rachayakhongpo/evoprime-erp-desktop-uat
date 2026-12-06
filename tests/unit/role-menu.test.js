import { expect, it } from 'vitest';
import { menuRouteOperation, roleMenuAllows } from '../../src/app/menu-groups.js';

it('applies group, menu and operation settings without restricting the developer', () => {
  const profile = {
    realPositionCode: 'sales',
    menuRules: {
      'group:1': false,
      '/quotations': { edit: false },
      '/settings/data/customers': { view: false },
    },
  };
  expect(roleMenuAllows(profile, '/finance/dashboard/2026')).toBe(false);
  expect(roleMenuAllows(profile, '/quotations/quote-1')).toBe(true);
  expect(
    roleMenuAllows(
      profile,
      '/quotations/quote-1/edit',
      menuRouteOperation('/quotations/quote-1/edit', '/quotations/:id/edit')
    )
  ).toBe(false);
  expect(roleMenuAllows(profile, '/settings/data/customers/new', 'add')).toBe(false);
  expect(roleMenuAllows({ ...profile, realPositionCode: 'developer' }, '/finance/dashboard')).toBe(
    true
  );
});
