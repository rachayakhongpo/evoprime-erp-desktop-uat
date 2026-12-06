/** เทสต์ด่านตรวจก่อนเปิดหน้า (src/app/auth/access-control.js) */
import { describe, expect, it } from 'vitest';
import {
  ACCESS,
  decideRedirect,
  describeNoAccessReason,
  isActiveStaff,
} from '../../src/app/auth/access-control.js';

const SESSION = { user: { id: 'u1', email: 'a@example.com' } };
const EXECUTIVE = { id: 'u1', fullName: 'ผู้บริหาร', positionCode: 'executive', isActive: true };
const PRODUCTION = { ...EXECUTIVE, positionCode: 'production' };
const NO_POSITION = { ...EXECUTIVE, positionCode: null };
const DEACTIVATED = { ...EXECUTIVE, isActive: false };

const LOGIN_ROUTE = { access: ACCESS.PUBLIC, redirectWhenSignedIn: true };
const NO_ACCESS_ROUTE = { access: ACCESS.SIGNED_IN };
const STAFF_ROUTE = {};
const EXECUTIVE_ONLY_ROUTE = { allowedPositions: ['executive'] };

describe('isActiveStaff', () => {
  it('ต้องมีตำแหน่งและยังใช้งานได้', () => {
    expect(isActiveStaff(EXECUTIVE)).toBe(true);
    expect(isActiveStaff(NO_POSITION)).toBe(false);
    expect(isActiveStaff(DEACTIVATED)).toBe(false);
    expect(isActiveStaff(null)).toBe(false);
  });
});

describe('decideRedirect', () => {
  it('requires a new password before opening any work route', () => {
    const state = {
      session: { user: { id: 'employee' } },
      profile: { isActive: true, positionCode: 'qc', mustChangePassword: true },
    };
    expect(decideRedirect({ pattern: '/qc' }, state)).toBe('/reset-password');
    expect(decideRedirect({ pattern: '/reset-password', access: 'signed_in' }, state)).toBeNull();
  });

  it('ยังไม่ login: หน้างาน → /login · หน้า login เปิดได้', () => {
    const state = { session: null, profile: null };
    expect(decideRedirect(STAFF_ROUTE, state)).toBe('/login');
    expect(decideRedirect(NO_ACCESS_ROUTE, state)).toBe('/login');
    expect(decideRedirect(LOGIN_ROUTE, state)).toBeNull();
  });

  it('พนักงานปกติ: เปิดหน้างานได้ · เปิดหน้า login → ส่งกลับหน้าแรก', () => {
    const state = { session: SESSION, profile: PRODUCTION };
    expect(decideRedirect(STAFF_ROUTE, state)).toBeNull();
    expect(decideRedirect(LOGIN_ROUTE, state)).toBe('/');
  });

  it('login แล้วแต่ยังไม่มีตำแหน่ง → /no-access ทั้งจากหน้างานและหน้า login · หน้า /no-access เปิดได้ (ไม่วน)', () => {
    const state = { session: SESSION, profile: NO_POSITION };
    expect(decideRedirect(STAFF_ROUTE, state)).toBe('/no-access');
    expect(decideRedirect(LOGIN_ROUTE, state)).toBe('/no-access');
    expect(decideRedirect(NO_ACCESS_ROUTE, state)).toBeNull();
  });

  it('ถูกปิดใช้งาน หรือไม่พบ profile → /no-access', () => {
    expect(decideRedirect(STAFF_ROUTE, { session: SESSION, profile: DEACTIVATED })).toBe(
      '/no-access'
    );
    expect(decideRedirect(STAFF_ROUTE, { session: SESSION, profile: null })).toBe('/no-access');
  });

  it('หน้าที่จำกัดตำแหน่ง: ผู้บริหารเปิดได้ · ฝ่ายผลิต → /no-access', () => {
    expect(
      decideRedirect(EXECUTIVE_ONLY_ROUTE, { session: SESSION, profile: EXECUTIVE })
    ).toBeNull();
    expect(decideRedirect(EXECUTIVE_ONLY_ROUTE, { session: SESSION, profile: PRODUCTION })).toBe(
      '/no-access'
    );
  });
});

describe('describeNoAccessReason', () => {
  it('บอกสาเหตุตรงกับสถานะ', () => {
    expect(describeNoAccessReason(null)).toContain('ไม่พบข้อมูลพนักงาน');
    expect(describeNoAccessReason(DEACTIVATED)).toBe(
      'บัญชีนี้ถูกปิดการใช้งาน กรุณาติดต่อเจ้าหน้าที่'
    );
    expect(describeNoAccessReason(NO_POSITION)).toContain('ยังไม่ได้รับตำแหน่ง');
    expect(describeNoAccessReason(PRODUCTION)).toContain('ไม่มีสิทธิ์');
  });
});

it('blocks disabled employees before the password-change requirement', () => {
  const auth = {
    session: {},
    profile: { isActive: false, positionCode: 'sales', mustChangePassword: true },
  };
  expect(decideRedirect({ pattern: '/login', access: ACCESS.PUBLIC }, auth)).toBe('/no-access');
  expect(decideRedirect({ pattern: '/reset-password', access: ACCESS.SIGNED_IN }, auth)).toBe(
    '/no-access'
  );
  expect(decideRedirect({ pattern: '/no-access', access: ACCESS.SIGNED_IN }, auth)).toBeNull();
});
