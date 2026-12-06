/** เทสต์บริการ login + การแปลง error เป็นภาษาไทย (ใช้ client ปลอม ไม่ต่อ Supabase จริง) */
import { describe, expect, it, vi } from 'vitest';
import {
  NETWORK_ERROR_MESSAGE,
  UNKNOWN_ERROR_MESSAGE,
  translateAuthError,
} from '../../src/shared/api/auth-errors.js';
import { createAuthService } from '../../src/shared/api/auth-service.js';

vi.spyOn(console, 'error').mockImplementation(() => {});

function createFakeClient(overrides = {}) {
  return {
    auth: {
      signInWithPassword: vi.fn(async () => ({
        data: { session: { user: { id: 'u1' } } },
        error: null,
      })),
      signOut: vi.fn(async () => ({ error: null })),
      getSession: vi.fn(async () => ({ data: { session: null }, error: null })),
      resetPasswordForEmail: vi.fn(async () => ({ data: {}, error: null })),
      updateUser: vi.fn(async () => ({ data: {}, error: null })),
      onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe: vi.fn() } } })),
      ...overrides,
    },
  };
}

describe('translateAuthError', () => {
  it('รหัสผ่านผิด/ไม่มีอีเมล → ข้อความรวม ไม่บอกว่าอีเมลมีในระบบไหม', () => {
    expect(translateAuthError({ code: 'invalid_credentials' })).toBe('อีเมลหรือรหัสผ่านไม่ถูกต้อง');
  });
  it('เน็ตหลุด → ข้อความให้ตรวจ Wi-Fi', () => {
    expect(translateAuthError({ name: 'AuthRetryableFetchError' })).toBe(NETWORK_ERROR_MESSAGE);
    expect(translateAuthError(new TypeError('Failed to fetch'))).toBe(NETWORK_ERROR_MESSAGE);
  });
  it('429 ไม่มี code → ให้รอสักครู่', () => {
    expect(translateAuthError({ status: 429 })).toContain('รอสักครู่');
  });
  it('ไม่รู้จัก → ข้อความกลาง · ไม่มี error → null', () => {
    expect(translateAuthError({ code: 'something_new' })).toBe(UNKNOWN_ERROR_MESSAGE);
    expect(translateAuthError(null)).toBeNull();
  });
});

describe('createAuthService', () => {
  it('login สำเร็จ: ตัดช่องว่างหัวท้ายอีเมล', async () => {
    const client = createFakeClient();
    const result = await createAuthService(client).signIn('  a@example.com ', 'secret123');
    expect(result.ok).toBe(true);
    expect(client.auth.signInWithPassword).toHaveBeenCalledWith({
      email: 'a@example.com',
      password: 'secret123',
    });
  });

  it('login ผิด: คืนข้อความไทย ไม่ throw', async () => {
    const client = createFakeClient({
      signInWithPassword: vi.fn(async () => ({
        data: null,
        error: { code: 'invalid_credentials' },
      })),
    });
    const result = await createAuthService(client).signIn('a@example.com', 'wrong');
    expect(result).toEqual({
      ok: false,
      data: null,
      errorMessage: 'อีเมลหรือรหัสผ่านไม่ถูกต้อง',
      errorCode: 'invalid_credentials',
    });
  });

  it('เน็ตหลุดจน throw: จับได้ คืนข้อความไทย', async () => {
    const client = createFakeClient({
      signOut: vi.fn(async () => {
        throw new TypeError('Failed to fetch');
      }),
    });
    const result = await createAuthService(client).signOut();
    expect(result.errorMessage).toBe(NETWORK_ERROR_MESSAGE);
  });

  it('getSession: ไม่ได้ login → null · error → null', async () => {
    expect(await createAuthService(createFakeClient()).getSession()).toBeNull();
    const broken = createFakeClient({
      getSession: vi.fn(async () => ({ data: null, error: { code: 'session_not_found' } })),
    });
    expect(await createAuthService(broken).getSession()).toBeNull();
  });

  it('ลืมรหัสผ่าน: ส่ง redirectTo ไปด้วย', async () => {
    const client = createFakeClient();
    await createAuthService(client).sendPasswordResetEmail(
      'a@example.com',
      'https://x/?flow=recovery'
    );
    expect(client.auth.resetPasswordForEmail).toHaveBeenCalledWith('a@example.com', {
      redirectTo: 'https://x/?flow=recovery',
    });
  });

  it('onAuthStateChange: ส่งต่อ event และยกเลิกการฟังได้', () => {
    const unsubscribe = vi.fn();
    const client = createFakeClient({
      onAuthStateChange: vi.fn((callback) => {
        callback('SIGNED_IN', { user: { id: 'u1' } });
        return { data: { subscription: { unsubscribe } } };
      }),
    });
    const listener = vi.fn();
    const stop = createAuthService(client).onAuthStateChange(listener);
    expect(listener).toHaveBeenCalledWith('SIGNED_IN', { user: { id: 'u1' } });
    stop();
    expect(unsubscribe).toHaveBeenCalled();
  });
});
