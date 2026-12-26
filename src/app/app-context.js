/**
 * ของที่ทุกหน้าใช้ร่วมกัน (บริการ login, profile, สถานะผู้ใช้)
 * ทำอะไร: สร้างครั้งเดียวตอนเปิดแอป แล้วส่งให้ฟังก์ชันวาดหน้าเป็นพารามิเตอร์ตัวที่ 3: render(container, params, context)
 * กติกาสำคัญ: หน้าไม่ควร import supabase client ตรง ๆ — ใช้ผ่าน context เพื่อเทสต์ง่ายและเปลี่ยนที่เดียว
 */
import { createAuthService } from '../shared/api/auth-service.js';
import { createDataService } from '../shared/api/data-service.js';
import { configureNotifications } from '../shared/api/notification-hooks.js';
import { createProfileService } from '../shared/api/profile-service.js';
import { chooseSessionPersistence, getSupabaseClient } from '../shared/api/supabase-client.js';
import { createSessionStore } from './auth/session-store.js';

export function createAppContext() {
  const client = getSupabaseClient();
  const authService = createAuthService(client, chooseSessionPersistence);
  const profiles = createProfileService(client);
  const dataService = createDataService(client);
  const sessionStore = createSessionStore({
    authService,
    profileService: {
      async loadProfile(id) {
        const result = await profiles.loadProfile(id);
        const profile = result.profile;
        if (
          !profile?.isActive ||
          profile.mustChangePassword ||
          !profile.realPositionCode ||
          profile.realPositionCode === 'developer'
        )
          return result;
        const grants = await dataService.list('staff_secondary_positions', {
          filters: [['employee_id', 'eq', id]],
          order: [['position_code', true]],
        });
        const positions = [
          ...new Set([
            profile.realPositionCode,
            ...(grants.data ?? []).map(({ position_code }) => position_code),
          ]),
        ];
        const settings = await dataService.list('uat_role_menu_settings', {
          filters: [['position_code', 'in', `(${positions.join(',')})`]],
        });
        if (settings.ok) {
          profile.positionRules = Object.fromEntries(
            (settings.data ?? []).map(({ position_code, rules }) => [position_code, rules])
          );
          profile.menuRules = profile.positionRules[profile.realPositionCode] ?? {};
        } else if (grants.ok) {
          profile.positionRules = Object.fromEntries(positions.map((position) => [position, {}]));
        }
        profile.availablePositions = positions;
        return result;
      },
    },
  });
  // แจ้งเตือน LINE ใช้สิทธิ์ของคนที่ login อยู่ (เฟส 4)
  configureNotifications(dataService);
  return { client, authService, profileService: profiles, sessionStore, dataService };
}
