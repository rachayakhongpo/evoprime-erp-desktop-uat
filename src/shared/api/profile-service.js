import { POSITION_NAMES_TH } from '../constants/positions.js';

const PROFILE_COLUMNS = 'id, full_name, nickname, position_code, is_active, positions(name_th)';

export function toProfile(row) {
  if (!row) return null;
  const realPositionCode = row.position_code ?? null;
  const isReadOnly = realPositionCode === 'developer';
  const positionName = row.positions?.name_th ?? POSITION_NAMES_TH[realPositionCode] ?? null;
  return {
    id: row.id,
    fullName: row.full_name,
    nickname: row.nickname ?? null,
    positionCode: isReadOnly ? 'executive' : realPositionCode,
    positionName,
    realPositionCode,
    realPositionName: positionName,
    isReadOnly,
    ...(row.must_change_password === true ? { mustChangePassword: true } : {}),
    isActive: row.is_active === true,
  };
}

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
        let { data, error } = await query(`${PROFILE_COLUMNS}, must_change_password`);
        if (error?.code === '42703') ({ data, error } = await query(PROFILE_COLUMNS));
        if (error) throw error;
        return { profile: toProfile(data), errorMessage: null };
      } catch (error) {
        console.error(error);
        return { profile: null, errorMessage: 'โหลดข้อมูลผู้ใช้ไม่สำเร็จ กรุณาลองใหม่' };
      }
    },
  };
}
