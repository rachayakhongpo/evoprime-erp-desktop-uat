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
      canSwitchRole: false,
      viewingAs: null,
      isReadOnly: false,
      isActive: true,
    });
    expect(toProfile({ ...ROW, position_code: null, positions: null }).positionName).toBeNull();
    expect(toProfile(null)).toBeNull();
  });

  it('สลับมุมมอง: ตำแหน่งที่มีผล = ตำแหน่งที่ดูอยู่ · ไม่มีสิทธิ์สลับ = ไม่สนค่าที่ค้าง', () => {
    const manager = {
      ...ROW,
      position_code: 'executive',
      positions: { name_th: 'ผู้บริหาร' },
      can_switch_role: true,
      view_as_position: 'qc',
    };
    expect(toProfile(manager)).toMatchObject({
      positionCode: 'qc',
      positionName: 'QC',
      realPositionCode: 'executive',
      realPositionName: 'ผู้บริหาร',
      viewingAs: 'qc',
      canSwitchRole: true,
    });
    expect(toProfile({ ...manager, can_switch_role: false })).toMatchObject({
      positionCode: 'executive',
      viewingAs: null,
    });
    expect(toProfile({ ...manager, view_as_position: 'executive' }).viewingAs).toBeNull();
    // ชุด 28: ผู้พัฒนาระบบสลับได้ + อ่านอย่างเดียวเสมอ
    expect(
      toProfile({ ...manager, position_code: 'developer', view_as_position: 'executive' })
    ).toMatchObject({
      positionCode: 'executive',
      realPositionCode: 'developer',
      viewingAs: 'executive',
      canSwitchRole: true,
      isReadOnly: true,
    });
    // ไม่ใช่ผู้บริหาร = ไม่สนค่าที่ค้าง (คำตอบ PR #26 ข้อ 1)
    expect(toProfile({ ...manager, position_code: 'factory_manager' })).toMatchObject({
      positionCode: 'factory_manager',
      viewingAs: null,
      canSwitchRole: false,
    });
  });

  it('ยังไม่ได้รัน SQL ชุด 20 (ไม่มีคอลัมน์) → โหลดแบบเดิม', async () => {
    const query = {
      select: vi.fn(() => query),
      eq: vi.fn(() => query),
      maybeSingle: vi
        .fn()
        .mockResolvedValueOnce({ data: null, error: { code: '42703', message: 'no column' } })
        .mockResolvedValueOnce({ data: ROW, error: null }),
    };
    const result = await createProfileService({ from: () => query }).loadProfile('u1');
    expect(query.select).toHaveBeenCalledTimes(2);
    expect(query.select.mock.calls[1][0]).not.toContain('can_switch_role');
    expect(result.profile.positionCode).toBe('warehouse');
  });

  it('โหลดแถวของตัวเองตาม id', async () => {
    const client = createFakeClient({ data: ROW, error: null });
    const result = await createProfileService(client).loadProfile('u1');
    expect(client.from).toHaveBeenCalledWith('profiles');
    expect(client.query.eq).toHaveBeenCalledWith('id', 'u1');
    expect(result.profile.positionCode).toBe('warehouse');
    expect(result.errorMessage).toBeNull();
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
