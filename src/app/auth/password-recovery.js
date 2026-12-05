/**
 * ลิงก์ "ลืมรหัสผ่าน" และกติการหัสผ่านใหม่
 * ทำอะไร:
 *  1) สร้าง URL ที่ลิงก์ในอีเมลรีเซ็ตจะพากลับมา: <เว็บ>/?flow=recovery
 *  2) ตรวจว่าเพิ่งกลับมาจากลิงก์นั้นไหม (แล้ว main.js พาไปหน้า #/reset-password)
 *  3) ตรวจรหัสผ่านใหม่ก่อนส่ง
 * ทำไมใช้ ?flow=recovery แทน #/reset-password ตรง ๆ:
 *   Supabase (แบบ PKCE) ต่อท้าย ?code=... ให้ลิงก์ ถ้า URL มี # อยู่แล้ว code จะไปต่อหลัง # และหายไป
 *   จึงกลับมาที่หน้าแรกพร้อม query ก่อน แล้วค่อยเปลี่ยนเป็น hash ภายหลัง
 * ลิงก์แบบ token_hash (แนะนำ — ใช้ข้ามเครื่องได้ ตั้งแม่แบบอีเมลตาม docs/DEPLOY-EDGE-FUNCTIONS.md):
 *   <เว็บ>/?flow=invite&token_hash=...&type=invite      (พนักงานใหม่ที่ผู้บริหารเชิญ)
 *   <เว็บ>/?flow=recovery&token_hash=...&type=recovery  (ลืมรหัสผ่าน)
 *   แอปเรียก verifyOtp(token_hash) → ได้ session → พาไปหน้าตั้งรหัสผ่าน
 * กติกาสำคัญ: รหัสผ่านอย่างน้อย 8 ตัว (Blueprint ไม่ระบุ — เลือกค่าที่ปลอดภัยกว่าค่าเริ่มต้น 6 ตัวของ Supabase)
 */

export const RECOVERY_QUERY_KEY = 'flow';
export const RECOVERY_QUERY_VALUE = 'recovery';
export const RESET_PASSWORD_PATH = '/reset-password';
export const MINIMUM_PASSWORD_LENGTH = 8;

/** ตัวอย่าง: origin 'https://evoprime-erp.example.workers.dev' → 'https://evoprime-erp.example.workers.dev/?flow=recovery' */
export function buildRecoveryRedirectUrl(origin) {
  return `${origin}/?${RECOVERY_QUERY_KEY}=${RECOVERY_QUERY_VALUE}`;
}

const AUTH_LINK_FLOWS = [RECOVERY_QUERY_VALUE, 'invite'];

/** ตัวอย่าง: '?flow=recovery&code=abc' → true · '?flow=invite&token_hash=x' → true · '' → false */
export function isRecoveryReturn(search) {
  return AUTH_LINK_FLOWS.includes(new URLSearchParams(search).get(RECOVERY_QUERY_KEY));
}

/**
 * อ่านลิงก์จากอีเมล
 * ตัวอย่าง: '?flow=invite&token_hash=abc&type=invite' → { flow: 'invite', tokenHash: 'abc', type: 'invite' }
 *          '?flow=recovery&code=xyz' (แบบ PKCE เดิม) → { flow: 'recovery', tokenHash: null, type: null }
 */
export function parseAuthLink(search) {
  const parameters = new URLSearchParams(search);
  const flow = parameters.get(RECOVERY_QUERY_KEY);
  if (!AUTH_LINK_FLOWS.includes(flow)) return null;
  const type = parameters.get('type');
  return {
    flow,
    tokenHash: parameters.get('token_hash'),
    type: ['invite', 'recovery', 'signup', 'email', 'magiclink'].includes(type) ? type : null,
  };
}

/** @returns {string|null} ข้อความไทยถ้าผิด, null ถ้าใช้ได้ */
export function validateNewPassword(newPassword, confirmPassword) {
  if (!newPassword || newPassword.length < MINIMUM_PASSWORD_LENGTH) {
    return `รหัสผ่านต้องมีอย่างน้อย ${MINIMUM_PASSWORD_LENGTH} ตัวอักษร`;
  }
  if (newPassword !== confirmPassword) {
    return 'รหัสผ่านทั้งสองช่องไม่ตรงกัน';
  }
  return null;
}
