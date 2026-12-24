import { describe, expect, it, vi } from 'vitest';
import { handleCreateEmployee } from '../../supabase/functions/create-employee/index.ts';

const password = 'Temporary123!';
const payload = {
  full_name: 'Employee Name',
  nickname: 'เอ',
  phone: '0812345678',
  onboarding_version: 3,
  email: 'employee@example.test',
  password,
  position_code: 'qc',
};

function setup(position = 'developer', pendingPassword = true, ready = true, completedId = null) {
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
          ? {
              full_name: payload.full_name,
              phone: payload.phone,
              position_code: 'qc',
              must_change_password: pendingPassword,
              nickname: payload.nickname,
            }
          : { position_code: position, is_active: true, must_change_password: false },
    }),
  };
  const createUser = vi.fn(async () => ({ data: { user: { id: 'new', email: payload.email } } }));
  const admin = {
    from: () => query,
    rpc: async (name) => ({ data: name === 'employee_onboarding_v3_ready' ? ready : completedId }),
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
        user_metadata: {
          full_name: payload.full_name,
          nickname: payload.nickname,
          erp_phone: payload.phone,
        },
        app_metadata: {
          erp_initial_position: 'qc',
          erp_created_by: 'actor',
          erp_onboarding_version: 3,
        },
      })
    );
    const created = await response.json();
    expect(created).toEqual({
      onboarding_version: 3,
      user_id: 'new',
      email: payload.email,
      position_code: 'qc',
      must_change_password: true,
    });
    expect(JSON.stringify(created)).not.toContain(password);
  });

  it('confirms the deployed contract without creating a user', async () => {
    const { send, createUser } = setup();
    const result = await send({ action: 'check', onboarding_version: 3 });
    expect(await result.json()).toEqual({ onboarding_version: 3 });
    expect(createUser).not.toHaveBeenCalled();
  });

  it('checks database readiness before creating an Auth user', async () => {
    const { send, createUser } = setup('developer', true, false);
    expect((await send(payload)).status).toBe(503);
    expect(createUser).not.toHaveBeenCalled();
  });

  it('completes a pending profile in the same creation request', async () => {
    const { send, createUser } = setup('developer', false, true, 'new');
    const response = await send(payload);
    expect(response.status).toBe(201);
    expect(await response.json()).toMatchObject({ user_id: 'new', must_change_password: true });
    expect(createUser).toHaveBeenCalledTimes(1);
  });

  it('reports failed onboarding when the created profile does not require a password change', async () => {
    const { send } = setup('developer', false);
    expect((await send(payload)).status).toBe(500);
  });

  it('rejects privileged positions and weak temporary credentials', async () => {
    const { send, createUser } = setup();
    expect((await send({ ...payload, position_code: 'unknown' })).status).toBe(400);
    expect((await send({ ...payload, password: 'short' })).status).toBe(400);
    expect(createUser).not.toHaveBeenCalled();
  });
});
