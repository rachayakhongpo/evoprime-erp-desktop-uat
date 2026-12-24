import { describe, expect, it } from 'vitest';
import { profileForRoute } from '../../src/app/assigned-role-access.js';
import { ROUTES } from '../../src/app/routes.js';
import { matchRoute } from '../../src/app/router.js';

const account = {
  session: { user: { id: 'employee-a' } },
  profile: {
    id: 'employee-a',
    isActive: true,
    realPositionCode: 'sales',
    positionCode: 'sales',
    availablePositions: ['sales', 'purchasing'],
    positionRules: { sales: {}, purchasing: {} },
  },
};
const open = (path, state = account) =>
  profileForRoute(state, matchRoute(path, ROUTES).route, path);

describe('combined department access', () => {
  it('opens create quotation and purchase order routes from one sign-in without changing identity', () => {
    expect(open('/quotations/new')).toMatchObject({
      positionCode: 'sales',
      realPositionCode: 'sales',
    });
    expect(open('/purchasing/orders/new')).toMatchObject({
      id: 'employee-a',
      positionCode: 'purchasing',
      realPositionCode: 'sales',
    });
    expect(account.profile.positionCode).toBe('sales');
    expect(open('/settings/permissions')).toBeNull();
  });

  it('does not use unrelated role menu rules to circumvent the purchasing add restriction', () => {
    expect(
      open('/purchasing/orders/new', {
        ...account,
        profile: {
          ...account.profile,
          positionRules: { sales: {}, purchasing: { '/purchasing': { add: false } } },
        },
      })
    ).toBeNull();
  });
});

describe('home and My Tasks permissions', () => {
  it('opens welcome even with a legacy home restriction and applies combined positions to tasks', () => {
    const state = {
      ...account,
      profile: {
        ...account.profile,
        positionRules: {
          sales: { '/': { view: false }, '/tasks': { view: true } },
          purchasing: { '/': { view: false }, '/tasks': { view: false } },
        },
      },
    };
    expect(open('/', state)?.isActive).toBe(true);
    expect(open('/tasks', state)?.positionCode).toBe('sales');
    expect(open('/tasks/', state)?.positionCode).toBe('sales');
  });
});
