/**
 * เทสต์ Edge Function invite-employee ด้วย Supabase ปลอม (ไม่ต้องมี Deno/ฐานข้อมูลจริง)
 * สิ่งที่ต้องจริงเสมอ: ผู้บริหารเท่านั้นที่เชิญได้ · ข้อมูลต้องครบ · บันทึกว่าใครเชิญ
 */
import { describe, expect, it, vi } from 'vitest';
import {
  handleInviteRequest,
  validateInvite,
} from '../../supabase/functions/invite-employee/index.ts';

function createFakeAdmin({
  callerPosition = 'executive',
  callerActive = true,
  inviteError = null,
} = {}) {
  const calls = { updates: [], audits: [], invites: [] };
  const admin = {
    auth: {
      getUser: vi.fn(async (token) =>
        token === 'valid'
          ? { data: { user: { id: 'boss' } }, error: null }
          : { data: null, error: { message: 'bad jwt' } }
      ),
      admin: {
        inviteUserByEmail: vi.fn(async (email, options) => {
          calls.invites.push({ email, options });
          return inviteError
            ? { data: null, error: inviteError }
            : { data: { user: { id: 'new-user' } }, error: null };
        }),
      },
    },
    from: vi.fn((table) => ({
      select: () => ({
        eq: () => ({
          maybeSingle: async () => ({
            data: { position_code: callerPosition, is_active: callerActive },
          }),
        }),
      }),
      update: (values) => ({
        eq: async (_column, id) => (calls.updates.push({ table, values, id }), { error: null }),
      }),
      insert: async (row) => (calls.audits.push({ table, row }), { error: null }),
    })),
  };
  return { admin, calls };
}

const request = (body, { token = 'valid', method = 'POST' } = {}) =>
  new Request('https://example.supabase.co/functions/v1/invite-employee', {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      Origin: 'https://erp.example.com',
      'Content-Type': 'application/json',
    },
    body: method === 'POST' ? JSON.stringify(body) : undefined,
  });

const VALID_BODY = {
  full_name: ' สมหญิง ใจดี ',
  email: 'Somying@Example.com',
  position_code: 'qc',
  nickname: 'หญิง',
};

describe('validateInvite', () => {
  it('ถูกต้อง: ตัดช่องว่าง อีเมลตัวเล็ก', () => {
    expect(validateInvite(VALID_BODY).value).toEqual({
      fullName: 'สมหญิง ใจดี',
      nickname: 'หญิง',
      email: 'somying@example.com',
      positionCode: 'qc',
    });
  });
  it('ผิด: ไม่มีชื่อ · อีเมลผิด · ตำแหน่งไม่รู้จัก', () => {
    expect(validateInvite({ ...VALID_BODY, full_name: '' }).error).toBe('กรอกชื่อ-นามสกุล');
    expect(validateInvite({ ...VALID_BODY, email: 'abc' }).error).toBe('อีเมลไม่ถูกต้อง');
    expect(validateInvite({ ...VALID_BODY, position_code: 'admin' }).error).toBe('เลือกตำแหน่ง');
    expect(validateInvite(null).error).toBe('กรอกชื่อ-นามสกุล');
  });
});

describe('handleInviteRequest', () => {
  it('ผู้บริหาร: เชิญสำเร็จ · ลิงก์กลับเว็บ ?flow=invite · ตั้งตำแหน่ง · บันทึกผู้เชิญ', async () => {
    const { admin, calls } = createFakeAdmin();
    const response = await handleInviteRequest(request(VALID_BODY), { admin });
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ user_id: 'new-user', email: 'somying@example.com' });
    expect(calls.invites[0].options.redirectTo).toBe('https://erp.example.com/?flow=invite');
    expect(calls.invites[0].options.data.invited_by).toBe('boss');
    expect(calls.updates[0]).toMatchObject({
      table: 'profiles',
      id: 'new-user',
      values: { position_code: 'qc' },
    });
    expect(calls.audits[0].row).toMatchObject({
      table_name: 'profiles',
      changed_by: 'boss',
      record_id: 'new-user',
    });
  });
  it('ไม่ใช่ผู้บริหาร / ถูกปิด → 403 และไม่ส่งอีเมล', async () => {
    for (const options of [{ callerPosition: 'planner' }, { callerActive: false }]) {
      const { admin, calls } = createFakeAdmin(options);
      const response = await handleInviteRequest(request(VALID_BODY), { admin });
      expect(response.status).toBe(403);
      expect(calls.invites).toHaveLength(0);
    }
  });
  it('ผู้พัฒนาระบบ (ชุด 28) → 403 อ่านอย่างเดียว แม้สลับดูในฐานะผู้บริหาร · เชิญคนเป็นผู้พัฒนาระบบได้', async () => {
    const { admin, calls } = createFakeAdmin({ callerPosition: 'developer' });
    const response = await handleInviteRequest(request(VALID_BODY), { admin });
    expect(response.status).toBe(403);
    expect((await response.json()).error).toBe('บัญชีผู้พัฒนาระบบดูได้อย่างเดียว');
    expect(calls.invites).toHaveLength(0);
    expect(validateInvite({ ...VALID_BODY, position_code: 'developer' }).error).toBeUndefined();
  });
  it('ไม่ได้ login → 401 · ข้อมูลผิด → 400 · อีเมลซ้ำ → 409 · ไม่ใช่ POST → 405 · OPTIONS → 204', async () => {
    const { admin } = createFakeAdmin();
    expect((await handleInviteRequest(request(VALID_BODY, { token: '' }), { admin })).status).toBe(
      401
    );
    expect(
      (await handleInviteRequest(request(VALID_BODY, { token: 'expired' }), { admin })).status
    ).toBe(401);
    expect(
      (await handleInviteRequest(request({ ...VALID_BODY, email: 'x' }), { admin })).status
    ).toBe(400);
    expect(
      (await handleInviteRequest(request(VALID_BODY, { method: 'GET' }), { admin })).status
    ).toBe(405);
    expect(
      (await handleInviteRequest(request(null, { method: 'OPTIONS' }), { admin })).status
    ).toBe(204);
    const duplicate = createFakeAdmin({
      inviteError: { message: 'A user with this email address has already been registered' },
    });
    const response = await handleInviteRequest(request(VALID_BODY), { admin: duplicate.admin });
    expect(response.status).toBe(409);
    expect((await response.json()).error).toBe('อีเมลนี้มีบัญชีอยู่แล้ว');
  });
});
