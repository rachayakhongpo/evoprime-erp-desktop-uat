import { POSITION_NAMES_TH } from '../constants/positions.js';

const PROFILE_COLUMNS = 'id, full_name, nickname, position_code, is_active';

export function toProfile(row) {
  if (!row) return null;
  const realPositionCode = row.position_code ?? null;
  const positionName = row.positions?.name_th ?? POSITION_NAMES_TH[realPositionCode] ?? null;
  return {
    id: row.id,
    fullName: row.full_name,
    nickname: row.nickname ?? null,
    positionCode: realPositionCode === 'developer' ? 'executive' : realPositionCode,
    positionName,
    realPositionCode,
    realPositionName: positionName,
    isReadOnly: false,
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
        if (typeof client.rpc === 'function') {
          const { data, error } = await client.rpc('get_session_profile');
          if (!error) {
            const row = data?.[0] ?? null;
            if (row && row.id !== userId)
              return {
                profile: null,
                errorMessage: 'บัญชีที่เข้าสู่ระบบเปลี่ยนแล้ว กรุณาตรวจสอบอีกครั้ง',
              };
            return { profile: toProfile(row), errorMessage: null };
          }
        }
        const query = (columns) =>
          client.from('profiles').select(columns).eq('id', userId).maybeSingle();
        let { data, error } = await query(`${PROFILE_COLUMNS}, must_change_password`);
        if (['42703', 'PGRST204'].includes(error?.code))
          ({ data, error } = await query(PROFILE_COLUMNS));
        if (error) throw error;
        return { profile: toProfile(data), errorMessage: null };
      } catch (error) {
        console.error(error);
        return { profile: null, errorMessage: 'โหลดข้อมูลผู้ใช้ไม่สำเร็จ กรุณาลองใหม่' };
      }
    },
  };
}
