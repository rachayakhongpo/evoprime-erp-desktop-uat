// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { renderIndividualPermissions } from '../../src/modules/settings/individual-permissions.js';

it('uses the selected employee and saves only the permitted secondary roles', async () => {
  const container = document.createElement('main');
  const rpc = vi.fn(async () => ({ ok: true }));
  await renderIndividualPermissions(container, {
    list: async (relation) => ({
      ok: true,
      data:
        relation === 'profiles'
          ? [
              { id: 'staff-1', full_name: 'Employee A', position_code: 'sales' },
              { id: 'staff-2', full_name: 'Employee B', position_code: 'warehouse' },
            ]
          : [{ employee_id: 'staff-2', position_code: 'purchasing' }],
    }),
    rpc,
  });
  const picker = container.querySelector('select');
  picker.value = 'staff-2';
  picker.dispatchEvent(new Event('change'));
  expect(container.querySelector('input[value=warehouse]')).toBeNull();
  expect(container.querySelector('input[value=executive]')).toBeNull();
  expect(container.querySelector('input[value=purchasing]').checked).toBe(true);
  container.querySelector('input[value=rd]').checked = true;
  container.querySelector('form').dispatchEvent(new Event('submit', { cancelable: true }));
  expect(rpc).toHaveBeenCalledWith('save_staff_secondary_positions', {
    target_employee: 'staff-2',
    positions: ['purchasing', 'rd'],
  });
});
