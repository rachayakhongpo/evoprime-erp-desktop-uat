/**
 * สถานะการเข้าสู่ระบบของทั้งแอป (ใครกำลังใช้อยู่ ตำแหน่งอะไร)
 * ทำอะไร: เก็บ session + profile ไว้ที่เดียว โหลดใหม่เมื่อ login/logout แล้วแจ้งหน้าจอให้วาดใหม่
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ:
 *  - ห้ามเรียกคำสั่ง Supabase อื่นภายใน callback ของ onAuthStateChange ตรง ๆ (supabase-js ค้างได้)
 *    → เลื่อนไปทำหลัง callback จบด้วย setTimeout(..., 0) ตามคำแนะนำของ Supabase
 *  - ต่ออายุ token (TOKEN_REFRESHED) ไม่ต้องโหลด profile ใหม่ — คนเดิม ตำแหน่งเดิม
 */

const EVENTS_WITHOUT_PROFILE_RELOAD = new Set(['TOKEN_REFRESHED', 'INITIAL_SESSION']);

export function createSessionStore({
  authService,
  profileService,
  defer = (task) => setTimeout(task, 0),
}) {
  const state = { isReady: false, session: null, profile: null, profileErrorMessage: null };
  const listeners = new Set();

  const notify = () => listeners.forEach((listener) => listener(state));

  async function applySession(session) {
    state.session = session;
    state.profile = null;
    state.profileErrorMessage = null;
    if (session) {
      const result = await profileService.loadProfile(session.user.id);
      state.profile = result.profile;
      state.profileErrorMessage = result.errorMessage;
    }
  }

  return {
    getState: () => state,

    /** ฟังการเปลี่ยนแปลง คืนฟังก์ชันยกเลิก */
    subscribe(listener) {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },

    /** เรียกครั้งเดียวตอนเปิดแอป */
    async initialize() {
      await applySession(await authService.getSession());
      state.isReady = true;
      authService.onAuthStateChange((event, session) => {
        if (
          EVENTS_WITHOUT_PROFILE_RELOAD.has(event) &&
          session?.user.id === state.session?.user.id
        ) {
          state.session = session;
          return;
        }
        defer(async () => {
          await applySession(session);
          notify();
        });
      });
      notify();
    },

    /** โหลด profile ใหม่ (เช่น หลังผู้บริหารเพิ่งให้ตำแหน่ง) */
    async reloadProfile() {
      await applySession(state.session);
      notify();
    },
  };
}
