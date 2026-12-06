/**
 * แปลง error จาก Supabase Auth เป็นข้อความไทยที่พนักงานเข้าใจ
 * ทำอะไร: รับ error object (มี code / name / status) คืนข้อความไทย 1 ประโยค
 * กติกาสำคัญ:
 *  - ห้ามบอกว่า "ไม่มีอีเมลนี้" หรือ "รหัสผ่านผิด" แยกกัน (กันคนนอกเดาอีเมลพนักงาน)
 *    → ใช้ข้อความรวม "อีเมลหรือรหัสผ่านไม่ถูกต้อง"
 *  - error ที่ไม่รู้จัก → ข้อความกลาง + ให้ติดต่อผู้ดูแล (รายละเอียดจริงอยู่ใน console)
 */

const MESSAGES_BY_CODE = {
  invalid_credentials: 'อีเมลหรือรหัสผ่านไม่ถูกต้อง',
  user_not_found: 'ไม่พบอีเมลนี้ในระบบ กรุณาตรวจอีเมลที่ใช้เข้าสู่ระบบหรือแจ้งผู้ดูแลบัญชี',
  email_not_confirmed: 'บัญชีนี้ยังไม่ได้ยืนยันอีเมล กรุณาแจ้งผู้บริหาร',
  user_banned: 'บัญชีนี้ถูกระงับ กรุณาแจ้งผู้บริหาร',
  over_request_rate_limit: 'ลองหลายครั้งเกินไป กรุณารอสักครู่แล้วลองใหม่',
  over_email_send_rate_limit: 'ส่งอีเมลบ่อยเกินไป กรุณารอสักครู่แล้วลองใหม่',
  weak_password: 'รหัสผ่านง่ายเกินไป กรุณาตั้งให้ยาวขึ้นหรือผสมตัวเลข/ตัวอักษร',
  same_password: 'รหัสผ่านใหม่ต้องไม่ซ้ำกับรหัสเดิม',
  session_not_found: 'หมดเวลาการเข้าสู่ระบบ กรุณาเข้าสู่ระบบใหม่',
  refresh_token_not_found: 'หมดเวลาการเข้าสู่ระบบ กรุณาเข้าสู่ระบบใหม่',
};

export const NETWORK_ERROR_MESSAGE = 'เชื่อมต่ออินเทอร์เน็ตไม่ได้ กรุณาตรวจ Wi-Fi แล้วลองใหม่';
export const UNKNOWN_ERROR_MESSAGE = 'เกิดข้อผิดพลาด กรุณาลองใหม่ หรือแจ้งผู้ดูแลระบบ';

// HTTP 429 = ถูกจำกัดจำนวนครั้ง (บางเวอร์ชันไม่ส่ง code มา)
const HTTP_TOO_MANY_REQUESTS = 429;

export function translateAuthError(error) {
  if (!error) return null;
  if (error.code && MESSAGES_BY_CODE[error.code]) return MESSAGES_BY_CODE[error.code];
  if (error.name === 'AuthRetryableFetchError' && error.status >= 500) {
    return 'ระบบยืนยันตัวตนขัดข้องชั่วคราว กรุณาลองใหม่ หรือติดต่อผู้ดูแลระบบ';
  }
  if (error.name === 'AuthRetryableFetchError' || error.name === 'TypeError') {
    return NETWORK_ERROR_MESSAGE;
  }
  if (error.status === HTTP_TOO_MANY_REQUESTS) return MESSAGES_BY_CODE.over_request_rate_limit;
  return UNKNOWN_ERROR_MESSAGE;
}
