/**
 * สถานะการเข้าสู่ระบบของทั้งแอป (ใครกำลังใช้อยู่ ตำแหน่งอะไร)
 * ทำอะไร: เก็บ session + profile ไว้ที่เดียว โหลดใหม่เมื่อ login/logout แล้วแจ้งหน้าจอให้วาดใหม่
 * เกี่ยวกับใคร: ทุกคน
 * กติกาสำคัญ:
 *  - ห้ามเรียกคำสั่ง Supabase อื่นภายใน callback ของ onAuthStateChange ตรง ๆ (supabase-js ค้างได้)
 *    → เลื่อนไปทำหลัง callback จบด้วย setTimeout(..., 0) ตามคำแนะนำของ Supabase
 *  - ต่ออายุ token (TOKEN_REFRESHED) ไม่ต้องโหลด profile ใหม่ — คนเดิม ตำแหน่งเดิม
 */

export function createSessionStore({
  authService,
  profileService,
  defer = (task) => setTimeout(task, 0),
}) {
  const state = { isReady: false, session: null, profile: null, profileErrorMessage: null };
  const listeners = new Set();

  const notify = (change) => listeners.forEach((listener) => listener(state, change));

  let observedUserId = null;
  let revision = 0;

  async function applySession(session, expectedRevision) {
    const result = session
      ? await profileService.loadProfile(session.user.id)
      : { profile: null, errorMessage: null };
    if (revision !== expectedRevision) return false;
    // Keep the newest token delivered while the profile request was in flight.
    if (state.session?.user.id !== session?.user.id) state.session = session;
    state.profile = result.profile;
    state.profileErrorMessage = result.errorMessage;
    return true;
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
      const session = await authService.getSession();
      observedUserId = session?.user.id ?? null;
      await applySession(session, revision);
      state.isReady = true;
      authService.onAuthStateChange((_event, nextSession) => {
        const nextUserId = nextSession?.user.id ?? null;
        if (nextUserId === observedUserId) {
          if (state.session?.user.id === nextUserId && nextSession) state.session = nextSession;
          return;
        }
        observedUserId = nextUserId;
        const expectedRevision = ++revision;
        state.session = nextSession;
        state.profile = null;
        defer(async () => {
          if (revision !== expectedRevision) return;
          if (await applySession(nextSession, expectedRevision)) notify();
        });
      });
      notify();
    },

    updateProfileName(name, userId) {
      if (!state.profile || !userId || state.session?.user.id !== userId) return;
      state.profile = { ...state.profile, fullName: name };
      notify('name');
    },

    async reloadProfile() {
      if (await applySession(state.session, ++revision)) notify();
    },
  };
}
