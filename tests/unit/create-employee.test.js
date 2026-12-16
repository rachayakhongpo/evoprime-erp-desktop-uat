import { describe, expect, it, vi } from 'vitest';
import { handleCreateEmployee } from '../../supabase/functions/create-employee/index.ts';

const password = 'Temporary123!';
const payload = {
  full_name: 'Employee Name',
  email: 'employee@example.test',
  password,
  position_code: 'qc',
};

function setup(position = 'developer') {
  let selectedId;
  const query = {
    select: () => query,
    eq: (_column, id) => {
      selectedId = id;
      return query;
    },
    maybeSingle: async () => ({
      data:
        selectedId === 'new'
          ? { position_code: 'qc', must_change_password: true }
          : { position_code: position, is_active: true, must_change_password: false },
    }),
  };
  const createUser = vi.fn(async () => ({ data: { user: { id: 'new', email: payload.email } } }));
  const admin = {
    from: () => query,
    auth: { getUser: async () => ({ data: { user: { id: 'actor' } } }), admin: { createUser } },
  };
  const send = (data) =>
    handleCreateEmployee(
      new Request('https://example.test', {
        method: 'POST',
        headers: { authorization: 'Bearer test' },
        body: JSON.stringify(data),
      }),
      admin
    );
  return { send, createUser };
}

describe('Create employee', () => {
  it('rejects an executive before using the Auth admin API', async () => {
    const { send, createUser } = setup('executive');
    expect((await send(payload)).status).toBe(403);
    expect(createUser).not.toHaveBeenCalled();
  });

  it('creates a standard employee using server-controlled onboarding fields', async () => {
    const { send, createUser } = setup();
    const response = await send(payload);
    expect(response.status).toBe(201);
    expect(createUser).toHaveBeenCalledWith(
      expect.objectContaining({
        password,
        email_confirm: true,
        app_metadata: { erp_initial_position: 'qc', erp_created_by: 'actor' },
      })
    );
    expect(await response.text()).not.toContain(password);
  });

  it('rejects privileged positions and weak temporary credentials', async () => {
    const { send, createUser } = setup();
    expect((await send({ ...payload, position_code: 'unknown' })).status).toBe(400);
    expect((await send({ ...payload, password: 'short' })).status).toBe(400);
    expect(createUser).not.toHaveBeenCalled();
  });
});
