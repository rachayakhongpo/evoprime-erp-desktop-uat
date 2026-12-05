/**
 * ข้อมูลพนักงานที่ login อยู่ (profile + ตำแหน่ง)
 * ทำอะไร: โหลดแถวของตัวเองจากตาราง profiles พร้อมชื่อตำแหน่งภาษาไทย
 * ตารางที่ใช้: profiles, positions
 * กติกาสำคัญ:
 *  - สลับมุมมองตำแหน่ง (ชุด 20): positionCode = ตำแหน่งที่กำลังดู (ตรงกับ current_position_code() ในฐานข้อมูล)
 *    realPositionCode = ตำแหน่งจริง · ยังไม่ได้รัน SQL ชุด 20 → คอลัมน์ไม่มี → โหลดแบบเดิม
 *  - RLS อนุญาตให้ทุกคนอ่าน profile ตัวเองเสมอ (แม้ยังไม่มีตำแหน่งหรือถูกปิดใช้งาน)
 *    จึงใช้บอกผู้ใช้ได้ว่า "รอผู้บริหารกำหนดตำแหน่ง" หรือ "บัญชีถูกปิด"
 *  - ตำแหน่งที่ได้จากไฟล์นี้ใช้ "แสดงผล/เลือกเมนู" เท่านั้น สิทธิ์จริงฐานข้อมูลตรวจเองทุกครั้ง
 */

import { POSITION_NAMES_TH } from '../constants/positions.js';

const PROFILE_COLUMNS =
  'id, full_name, nickname, position_code, is_active, can_switch_role, view_as_position, positions(name_th)';

/**
 * แปลงแถวจากฐานข้อมูล (snake_case) เป็น object ที่หน้าจอใช้
 * ตัวอย่าง: ผู้จัดการโรงงาน (can_switch_role) ดูในฐานะ 'warehouse'
 *   → positionCode 'warehouse' · positionName 'คลังสินค้า' · realPositionCode 'factory_manager' · viewingAs 'warehouse'
 */
export function toProfile(row) {
  if (!row) return null;
  const realPositionCode = row.position_code ?? null;
  // สลับมุมมองได้เฉพาะบัญชีผู้บริหาร + ผู้พัฒนาระบบ (ชุด 21/28 · ฐานข้อมูลบังคับด้วย constraint)
  const canSwitchRole =
    row.can_switch_role === true &&
    (realPositionCode === 'executive' || realPositionCode === 'developer');
  const viewingAs =
    canSwitchRole &&
    realPositionCode &&
    row.view_as_position &&
    row.view_as_position !== realPositionCode
      ? row.view_as_position
      : null;
  const positionCode = viewingAs ?? realPositionCode;
  return {
    id: row.id,
    fullName: row.full_name,
    nickname: row.nickname ?? null,
    positionCode,
    positionName: viewingAs
      ? (POSITION_NAMES_TH[viewingAs] ?? viewingAs)
      : (row.positions?.name_th ?? null),
    realPositionCode,
    realPositionName: row.positions?.name_th ?? POSITION_NAMES_TH[realPositionCode] ?? null,
    canSwitchRole,
    viewingAs,
    // ผู้พัฒนาระบบ = อ่านอย่างเดียวเสมอ แม้สลับดูในฐานะผู้บริหาร (ชุด 28)
    isReadOnly: realPositionCode === 'developer',
    isActive: row.is_active === true,
  };
}

// ก่อนรัน SQL ชุด 20 ยังไม่มีคอลัมน์สลับมุมมอง
const LEGACY_PROFILE_COLUMNS =
  'id, full_name, nickname, position_code, is_active, positions(name_th)';

export function createProfileService(client) {
  return {
    /**
     * @returns {Promise<{ profile: object|null, errorMessage: string|null }>}
     * profile = null และ errorMessage = null หมายถึง "ไม่พบแถว" (เช่น login ที่สร้างก่อนรัน migration)
     */
    async loadProfile(userId) {
      try {
        const query = (columns) =>
          client.from('profiles').select(columns).eq('id', userId).maybeSingle();
        let { data, error } = await query(PROFILE_COLUMNS);
        // 42703 = ไม่มีคอลัมน์ (ยังไม่ได้รัน SQL ชุด 20) → ใช้แบบเดิม
        if (error?.code === '42703') ({ data, error } = await query(LEGACY_PROFILE_COLUMNS));
        if (error) throw error;
        return { profile: toProfile(data), errorMessage: null };
      } catch (error) {
        console.error(error);
        return { profile: null, errorMessage: 'โหลดข้อมูลผู้ใช้ไม่สำเร็จ กรุณาลองใหม่' };
      }
    },
  };
}
