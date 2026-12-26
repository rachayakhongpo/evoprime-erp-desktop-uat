/**
 * บริการเข้าสู่ระบบ (Login / Logout / ลืมรหัสผ่าน)
 * ทำอะไร: ห่อคำสั่ง supabase.auth ให้คืนผลแบบเดียวกันทุกตัว { ok, data, errorMessage }
 *         หน้าจอจึงไม่ต้องรู้รายละเอียด Supabase และแสดง errorMessage (ไทย) ได้ทันที
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ:
 *  - ส่ง client เข้ามา (createAuthService(client)) เพื่อเทสต์ด้วย client ปลอมได้
 *  - เซสชันเก็บตามตัวเลือกจดจำการเข้าสู่ระบบ
 *  - ลิงก์รีเซ็ตรหัสผ่านพากลับมาที่ <เว็บ>/?flow=recovery แล้วแอปพาไปหน้า #/reset-password
 *    (ดู src/app/auth/password-recovery.js) — ต้องเพิ่ม URL นี้ใน Supabase Auth → URL Configuration
 */
import { translateAuthError } from './auth-errors.js';

function success(data = null) {
  return { ok: true, data, errorMessage: null };
}

function failure(error, translate = translateAuthError) {
  console.error(error);
  return {
    ok: false,
    data: null,
    errorMessage: translate(error),
    ...(error?.code ? { errorCode: error.code } : {}),
  };
}

// supabase-js คืน { data, error } เกือบทุกคำสั่ง แต่ถ้าเน็ตหลุดบางครั้ง throw → จับให้เหมือนกัน
async function callSafely(action, translate) {
  try {
    const { data, error } = await action();
    return error ? failure(error, translate) : success(data);
  } catch (error) {
    return failure(error, translate);
  }
}

export function createAuthService(client, choosePersistence = () => {}) {
  return {
    signIn(email, password, remember = false) {
      choosePersistence(remember);
      return callSafely(
        () => client.auth.signInWithPassword({ email: email.trim(), password }),
        (error) =>
          error?.code === 'user_not_found'
            ? 'ไม่พบข้อมูลการลงทะเบียน กรุณาติดต่อเจ้าหน้าที่ไอที'
            : translateAuthError(error)
      );
    },

    signOut() {
      return callSafely(() => client.auth.signOut());
    },

    /** session ปัจจุบัน (null = ยังไม่ได้ login) */
    async getSession() {
      const result = await callSafely(() => client.auth.getSession());
      return result.ok ? (result.data?.session ?? null) : null;
    },

    sendPasswordResetEmail(email, redirectTo) {
      return callSafely(() => client.auth.resetPasswordForEmail(email.trim(), { redirectTo }));
    },

    /** ลิงก์ในอีเมลแบบ token_hash (เชิญพนักงาน/ลืมรหัสผ่าน) → ได้ session ของเจ้าของลิงก์ */
    verifyEmailLink(tokenHash, type) {
      return callSafely(() => client.auth.verifyOtp({ token_hash: tokenHash, type }));
    },

    exchangeRecoveryCode(code) {
      return callSafely(() => client.auth.exchangeCodeForSession(code));
    },

    updatePassword(newPassword) {
      return callSafely(() => client.auth.updateUser({ password: newPassword }));
    },

    /**
     * ฟังการเปลี่ยนสถานะ login (เข้า/ออก/ต่ออายุ token)
     * คืนฟังก์ชันยกเลิกการฟัง
     */
    onAuthStateChange(listener) {
      const { data } = client.auth.onAuthStateChange((event, session) => listener(event, session));
      return () => data.subscription.unsubscribe();
    },
  };
}
