/**
 * ด่านตรวจก่อนเปิดหน้า (Route guard)
 * ทำอะไร: ตัดสินว่าผู้ใช้เปิดหน้านี้ได้ไหม ถ้าไม่ได้ให้พาไปหน้าไหน
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ:
 *  - นี่คือ "ความสะดวกของหน้าจอ" ไม่ใช่ความปลอดภัย — ข้อมูลลับถูกกันด้วย RLS ที่ฐานข้อมูลอยู่แล้ว
 *    (ถึงมีคนแก้โค้ดหน้าเว็บให้ข้ามด่านนี้ ก็ไม่ได้ข้อมูลที่ไม่มีสิทธิ์)
 *  - ระดับการเข้าถึงของแต่ละหน้า (route.access):
 *      public    ใครก็เปิดได้ (หน้า login)
 *      signed_in ต้อง login แล้ว แต่ยังไม่มีตำแหน่งก็ได้ (หน้าแจ้งรอตำแหน่ง, ตั้งรหัสผ่านใหม่)
 *      staff     ต้อง login + มีตำแหน่ง + ยังใช้งานได้ (ค่าเริ่มต้นของทุกหน้างาน)
 *    route.allowedPositions (ไม่บังคับ) = จำกัดเฉพาะบางตำแหน่ง เช่น ['executive']
 *
 * ตัวอย่าง:
 *   ยังไม่ login เปิด #/settings            → ไป #/login
 *   login แล้วแต่ยังไม่มีตำแหน่ง เปิด #/      → ไป #/no-access
 *   ฝ่ายผลิตเปิดหน้าที่จำกัดเฉพาะผู้บริหาร     → ไป #/no-access
 *   ผู้บริหารเปิด #/login (login อยู่แล้ว)     → ไป #/
 *   ยังไม่มีตำแหน่ง login สำเร็จ (อยู่หน้า login) → ไป #/no-access
 */

import { RESET_PASSWORD_PATH } from './password-recovery.js';

export const ACCESS = Object.freeze({
  PUBLIC: 'public',
  SIGNED_IN: 'signed_in',
  STAFF: 'staff',
});

export const LOGIN_PATH = '/login';
export const NO_ACCESS_PATH = '/no-access';
export const HOME_PATH = '/';

/** พนักงานที่ใช้งานได้ = มี profile, มีตำแหน่ง, ไม่ถูกปิด (ตรงกับ is_active_staff() ในฐานข้อมูล) */
export function isActiveStaff(profile) {
  return Boolean(profile && profile.isActive && profile.positionCode);
}

/**
 * @param {{ access?: string, allowedPositions?: string[], allowedRealPositions?: string[], redirectWhenSignedIn?: boolean }} route
 * @param {{ session: object|null, profile: object|null }} authState
 * @returns {string|null} path ที่ต้องพาไป หรือ null = เปิดหน้านี้ได้
 */
export function decideRedirect(route, { session, profile }) {
  if (session && profile?.isActive === false && route.pattern !== NO_ACCESS_PATH) {
    return NO_ACCESS_PATH;
  }
  if (
    session &&
    profile?.isActive !== false &&
    profile?.mustChangePassword &&
    route.pattern !== RESET_PASSWORD_PATH
  ) {
    return RESET_PASSWORD_PATH;
  }
  const access = route.access ?? ACCESS.STAFF;

  if (access === ACCESS.PUBLIC) {
    // หน้า login ตอน login อยู่แล้ว: ใช้งานได้ → หน้าแรก · ยังไม่มีตำแหน่ง/ถูกปิด → หน้าแจ้งสาเหตุ
    // (ถ้าปล่อยไว้หน้า login ผู้ใช้จะกด login ซ้ำโดยไม่รู้ว่าทำไมเข้าไม่ได้)
    if (route.redirectWhenSignedIn && session) {
      return isActiveStaff(profile) ? HOME_PATH : NO_ACCESS_PATH;
    }
    return null;
  }

  if (!session) return LOGIN_PATH;
  if (access === ACCESS.SIGNED_IN) return null;

  if (!isActiveStaff(profile)) return NO_ACCESS_PATH;
  if (route.allowedRealPositions && !route.allowedRealPositions.includes(profile.realPositionCode))
    return NO_ACCESS_PATH;
  if (
    profile.realPositionCode !== 'developer' &&
    route.allowedPositions &&
    !route.allowedPositions.includes(profile.positionCode)
  ) {
    return NO_ACCESS_PATH;
  }
  return null;
}

/**
 * ข้อความบนหน้า "เข้าใช้งานไม่ได้" ตามสาเหตุ
 * ตัวอย่าง: สมัครใหม่ยังไม่มีตำแหน่ง → บอกให้แจ้งผู้บริหาร
 */
export function describeNoAccessReason(profile) {
  if (!profile) {
    return 'ไม่พบข้อมูลพนักงานของบัญชีนี้ กรุณาแจ้งผู้บริหารให้ตรวจสอบ';
  }
  if (!profile.isActive) {
    return 'บัญชีนี้ถูกปิดการใช้งาน กรุณาติดต่อเจ้าหน้าที่';
  }
  if (!profile.positionCode) {
    return 'บัญชีของคุณยังไม่ได้รับตำแหน่ง กรุณาแจ้งผู้บริหารให้กำหนดตำแหน่งในระบบ';
  }
  return 'ตำแหน่งของคุณไม่มีสิทธิ์เปิดหน้านี้';
}
