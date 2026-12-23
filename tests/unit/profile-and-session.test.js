/** เทสต์การโหลดข้อมูลพนักงาน และสถานะ login ของทั้งแอป */
import { describe, expect, it, vi } from 'vitest';
import { createProfileService, toProfile } from '../../src/shared/api/profile-service.js';
import { createSessionStore } from '../../src/app/auth/session-store.js';

vi.spyOn(console, 'error').mockImplementation(() => {});

const ROW = {
  id: 'u1',
  full_name: 'สมชาย ใจดี',
  nickname: 'ชาย',
  position_code: 'warehouse',
  is_active: true,
  positions: { name_th: 'คลังสินค้า' },
};

function createFakeClient(result) {
  const query = {
    select: vi.fn(() => query),
    eq: vi.fn(() => query),
    maybeSingle: vi.fn(async () => result),
  };
  return { from: vi.fn(() => query), query };
}

describe('profile-service', () => {
  it('แปลงแถวเป็น object ที่หน้าจอใช้', () => {
    expect(toProfile(ROW)).toEqual({
      id: 'u1',
      fullName: 'สมชาย ใจดี',
      nickname: 'ชาย',
      positionCode: 'warehouse',
      positionName: 'คลังสินค้า',
      realPositionCode: 'warehouse',
      realPositionName: 'คลังสินค้า',
      isReadOnly: false,
      isActive: true,
    });
    expect(toProfile({ ...ROW, position_code: null, positions: null }).positionName).toBeNull();
    expect(toProfile(null)).toBeNull();
  });

  it('ignores a saved role switch and keeps the developer identity', () => {
    const staleProfile = { ...ROW, can_switch_role: true, view_as_position: 'qc' };
    expect(toProfile({ ...staleProfile, position_code: 'executive' }).positionCode).toBe(
      'executive'
    );
    expect(
      toProfile({ ...staleProfile, position_code: 'developer', positions: null })
    ).toMatchObject({
      positionCode: 'executive',
      realPositionCode: 'developer',
      positionName: 'ผู้พัฒนาระบบ',
      isReadOnly: false,
    });
    expect(toProfile(staleProfile).positionCode).toBe('warehouse');
  });

  it('โหลดแถวของตัวเองตาม id', async () => {
    const client = createFakeClient({ data: ROW, error: null });
    const result = await createProfileService(client).loadProfile('u1');
    expect(client.from).toHaveBeenCalledWith('profiles');
    expect(client.query.eq).toHaveBeenCalledWith('id', 'u1');
    expect(result.profile.positionCode).toBe('warehouse');
    expect(result.errorMessage).toBeNull();
  });

  it('loads the authenticated developer without joining a position or reading grants', async () => {
    const client = createFakeClient({ data: null, error: { message: 'profiles query failed' } });
    client.rpc = vi.fn(async () => ({
      data: [{ ...ROW, position_code: 'developer', positions: undefined }],
      error: null,
    }));
    const result = await createProfileService(client).loadProfile('u1');
    expect(client.rpc).toHaveBeenCalledWith('get_session_profile');
    expect(client.from).not.toHaveBeenCalled();
    expect(result.profile.realPositionCode).toBe('developer');
    expect(result.profile.positionCode).toBe('executive');
  });

  it('falls back to an unembedded self lookup if the profile RPC is unavailable', async () => {
    const client = createFakeClient({ data: ROW, error: null });
    client.rpc = vi.fn(async () => ({ data: null, error: { code: 'PGRST202' } }));
    const result = await createProfileService(client).loadProfile('u1');
    expect(client.query.select.mock.calls[0][0]).not.toContain('positions(');
    expect(result.profile.id).toBe('u1');
  });

  it('rejects a profile returned for a different session', async () => {
    const client = createFakeClient({ data: null, error: null });
    client.rpc = vi.fn(async () => ({ data: [ROW], error: null }));
    const result = await createProfileService(client).loadProfile('another-user');
    expect(result.profile).toBeNull();
    expect(result.errorMessage).toBeTruthy();
  });

  it('ฐานข้อมูล error → ข้อความไทย ไม่ throw', async () => {
    const client = createFakeClient({ data: null, error: { message: 'boom' } });
    const result = await createProfileService(client).loadProfile('u1');
    expect(result.profile).toBeNull();
    expect(result.errorMessage).toContain('โหลดข้อมูลผู้ใช้ไม่สำเร็จ');
  });
});

describe('session-store', () => {
  function setup({ initialSession = null, profile = toProfile(ROW) } = {}) {
    let authListener;
    const authService = {
      getSession: vi.fn(async () => initialSession),
      onAuthStateChange: vi.fn((listener) => {
        authListener = listener;
        return () => {};
      }),
    };
    const profileService = { loadProfile: vi.fn(async () => ({ profile, errorMessage: null })) };
    const deferred = [];
    const store = createSessionStore({
      authService,
      profileService,
      defer: (task) => deferred.push(task),
    });
    const runDeferred = async () => {
      while (deferred.length) await deferred.shift()();
    };
    return {
      store,
      authService,
      profileService,
      fire: (...args) => authListener(...args),
      runDeferred,
    };
  }

  it('เปิดแอปตอนยังไม่ login: พร้อมใช้ ไม่โหลด profile', async () => {
    const { store, profileService } = setup();
    await store.initialize();
    expect(store.getState()).toMatchObject({ isReady: true, session: null, profile: null });
    expect(profileService.loadProfile).not.toHaveBeenCalled();
  });

  it('เปิดแอปตอน login ค้างไว้: โหลด profile ทันที', async () => {
    const { store } = setup({ initialSession: { user: { id: 'u1' } } });
    await store.initialize();
    expect(store.getState().profile.fullName).toBe('สมชาย ใจดี');
  });

  it('login → โหลด profile (หลัง callback จบ) แล้วแจ้งหน้าจอ · logout → ล้าง', async () => {
    const { store, fire, runDeferred, profileService } = setup();
    const listener = vi.fn();
    await store.initialize();
    store.subscribe(listener);

    fire('SIGNED_IN', { user: { id: 'u1' } });
    expect(profileService.loadProfile).not.toHaveBeenCalled(); // ยังไม่เรียกใน callback
    await runDeferred();
    expect(store.getState().profile.positionCode).toBe('warehouse');
    expect(listener).toHaveBeenCalledTimes(1);

    fire('SIGNED_OUT', null);
    await runDeferred();
    expect(store.getState()).toMatchObject({ session: null, profile: null });
  });

  it('ต่ออายุ token ของคนเดิม: ไม่โหลด profile ซ้ำ', async () => {
    const { store, fire, runDeferred, profileService } = setup({
      initialSession: { user: { id: 'u1' }, access_token: 'old' },
    });
    await store.initialize();
    fire('TOKEN_REFRESHED', { user: { id: 'u1' }, access_token: 'new' });
    await runDeferred();
    expect(profileService.loadProfile).toHaveBeenCalledTimes(1);
    expect(store.getState().session.access_token).toBe('new');
  });

  it('does not repaint or reload the profile on repeated sign-in for the same account', async () => {
    const { store, fire, runDeferred, profileService } = setup({
      initialSession: { user: { id: 'u1' }, access_token: 'old' },
    });
    await store.initialize();
    const listener = vi.fn();
    store.subscribe(listener);
    fire('SIGNED_IN', { user: { id: 'u1' }, access_token: 'renewed' });
    await runDeferred();
    expect(profileService.loadProfile).toHaveBeenCalledTimes(1);
    expect(listener).not.toHaveBeenCalled();
    expect(store.getState().session.access_token).toBe('renewed');
  });

  it('reloadProfile: ผู้บริหารเพิ่งให้ตำแหน่ง → กดตรวจอีกครั้งได้ตำแหน่งใหม่', async () => {
    const { store, profileService } = setup({ initialSession: { user: { id: 'u1' } } });
    await store.initialize();
    profileService.loadProfile.mockResolvedValueOnce({
      profile: toProfile({ ...ROW, position_code: 'qc' }),
      errorMessage: null,
    });
    await store.reloadProfile();
    expect(store.getState().profile.positionCode).toBe('qc');
  });
});
