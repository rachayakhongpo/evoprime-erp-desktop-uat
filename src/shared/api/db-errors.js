/**
 * แปลง error จากฐานข้อมูล (Supabase / PostgREST) เป็นข้อความไทย
 * กติกาสำคัญ:
 *  - error ที่ฐานข้อมูลของเราเขียนข้อความไทยไว้เอง (raise exception ใน migration) → แสดงข้อความนั้นเลย
 *    เช่น "ห้ามแก้ Code สาร" · "SKU นี้ยังตั้งหน่วยบรรจุไม่ครบ..."
 *  - error ทั่วไป → ข้อความกลางตามรหัส (ไม่แสดงข้อความภาษาอังกฤษดิบให้พนักงาน)
 */
import { NETWORK_ERROR_MESSAGE, UNKNOWN_ERROR_MESSAGE } from './auth-errors.js';

const THAI_CHARACTER = /[฀-๿]/;

const MESSAGES_BY_CODE = {
  42501: 'ตำแหน่งของคุณไม่มีสิทธิ์ทำรายการนี้',
  23505: 'ข้อมูลนี้มีอยู่แล้ว (ซ้ำ) กรุณาตรวจชื่อหรือรหัส',
  23503: 'ข้อมูลที่อ้างถึงไม่มีอยู่ หรือถูกใช้อยู่ที่อื่น',
  23502: 'กรอกข้อมูลที่จำเป็นให้ครบ',
  23514: 'ข้อมูลไม่ผ่านเงื่อนไขของระบบ กรุณาตรวจค่าที่กรอก',
  '22P02': 'รูปแบบข้อมูลไม่ถูกต้อง',
  PGRST116: 'ไม่พบข้อมูล หรือไม่มีสิทธิ์เห็นข้อมูลนี้',
};

export function translateDatabaseError(error) {
  if (!error) return null;
  if (error.name === 'TypeError' || /Failed to fetch|NetworkError/i.test(error.message ?? '')) {
    return NETWORK_ERROR_MESSAGE;
  }
  if (error.message && THAI_CHARACTER.test(error.message)) return error.message;
  return MESSAGES_BY_CODE[error.code] ?? UNKNOWN_ERROR_MESSAGE;
}
