/**
 * ของที่ทุกหน้าใช้ร่วมกัน (บริการ login, profile, สถานะผู้ใช้)
 * ทำอะไร: สร้างครั้งเดียวตอนเปิดแอป แล้วส่งให้ฟังก์ชันวาดหน้าเป็นพารามิเตอร์ตัวที่ 3: render(container, params, context)
 * กติกาสำคัญ: หน้าไม่ควร import supabase client ตรง ๆ — ใช้ผ่าน context เพื่อเทสต์ง่ายและเปลี่ยนที่เดียว
 */
import { createAuthService } from '../shared/api/auth-service.js';
import { createDataService } from '../shared/api/data-service.js';
import { configureNotifications } from '../shared/api/notification-hooks.js';
import { createProfileService } from '../shared/api/profile-service.js';
import { isReadOnlyProfile } from '../shared/api/read-only.js';
import { setSecretsLocked } from '../shared/constants/formula-visibility.js';
import { getSupabaseClient } from '../shared/api/supabase-client.js';
import { setMoneyMasked } from '../shared/utils/thai-format.js';
import { createSessionStore } from './auth/session-store.js';

export function createAppContext() {
  const client = getSupabaseClient();
  const authService = createAuthService(client);
  const profileService = createProfileService(client);
  const sessionStore = createSessionStore({ authService, profileService });
  // บัญชีผู้พัฒนาระบบ (ชุด 28) = อ่านอย่างเดียว — ดูจากตำแหน่งจริงของคนที่ login อยู่ทุกครั้งที่เรียก
  const dataService = createDataService(client, {
    isReadOnly: () => isReadOnlyProfile(sessionStore.getState().profile),
  });
  // ผู้พัฒนาระบบ: ล็อกช่องความลับสูตรบนหน้าจอ (ลงทะเบียนก่อนหน้าอื่น → ทำงานก่อนวาดหน้าใหม่)
  // ชุด 29: + ยอดเงินทุกจุดเป็น ••• (ฐานข้อมูลไม่ส่งแถวเงินมาอยู่แล้ว)
  sessionStore.subscribe((state) => {
    setSecretsLocked(isReadOnlyProfile(state.profile));
    setMoneyMasked(isReadOnlyProfile(state.profile));
  });
  // แจ้งเตือน LINE ใช้สิทธิ์ของคนที่ login อยู่ (เฟส 4)
  configureNotifications(dataService);
  return { client, authService, profileService, sessionStore, dataService };
}
