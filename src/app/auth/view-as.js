/**
 * สลับมุมมองตำแหน่ง ("ดูในฐานะ…") — บัญชีพิเศษที่ผู้บริหารเปิด can_switch_role ให้
 * ทำอะไร: เรียก set_view_as_position() ในฐานข้อมูล → โหลด profile ใหม่ → กลับหน้าแรก (เมนู/งาน/การ์ดเปลี่ยนตามตำแหน่ง)
 * กติกาสำคัญ:
 *  - สิทธิ์จริงเปลี่ยนที่ฐานข้อมูล (current_position_code) ไม่ใช่แค่หน้าจอ — RLS ความลับสูตร/ต้นทุน/การเงินตามตำแหน่งที่เลือก
 *  - ทุกการกระทำตอนสลับ audit บันทึก "ชื่อจริง (ในฐานะ X)" · ผู้อนุมัติเอกสาร = ชื่อจริงเสมอ
 *  - สลับได้เฉพาะบัญชีผู้บริหาร (คำตอบ PR #26 ข้อ 1 · ฐานข้อมูลบังคับ: ชุด 21)
 *    + ผู้พัฒนาระบบ (ชุด 28): สลับได้ทุกตำแหน่งรวมผู้บริหาร แต่ "อ่านอย่างเดียว" ทุกกรณี
 *      และชื่อสารจริง/% สูตร/ต้นทุน ยังถูกปิด (ฐานข้อมูลดูตำแหน่งจริง ไม่ใช่ตำแหน่งที่สลับ)
 */
import { POSITION_NAMES_TH, POSITIONS } from '../../shared/constants/positions.js';

const SWITCHING_POSITIONS = new Set([POSITIONS.EXECUTIVE, POSITIONS.DEVELOPER]);

/**
 * เปิดเมนู "ดูในฐานะ…" ได้ไหม
 * ตัวอย่าง: ผู้บริหาร + เปิดสิทธิ์ → true · ผู้พัฒนาระบบ → true (เปิดเสมอ) · ผู้จัดการโรงงาน → false เสมอ
 */
export const canUseViewAs = (profile) =>
  Boolean(profile?.canSwitchRole) && SWITCHING_POSITIONS.has(profile?.realPositionCode);

/**
 * ตำแหน่งที่เลือกได้ในเมนู "ดูในฐานะ…" = ทุกตำแหน่งยกเว้นตัวเอง
 * ตัวอย่าง: 'executive' → ผู้จัดการโรงงาน วางแผน … หัวหน้าบัญชี (ไม่มีผู้พัฒนาระบบ — ไม่มีหน้าของตัวเอง)
 *           'developer' → ผู้บริหาร ผู้จัดการโรงงาน … หัวหน้าบัญชี (ทุกตำแหน่ง รวมผู้บริหาร)
 *           ตำแหน่งอื่น → []
 */
export function viewAsChoices(realPositionCode) {
  if (!SWITCHING_POSITIONS.has(realPositionCode)) return [];
  return Object.values(POSITIONS)
    .filter((code) => code !== realPositionCode && code !== POSITIONS.DEVELOPER)
    .map((code) => ({ value: code, label: POSITION_NAMES_TH[code] ?? code }));
}

/**
 * ข้อความแถบเตือน
 * ตัวอย่าง: ผู้บริหารดูในฐานะคลัง → "กำลังดูในฐานะ: คลังสินค้า"
 *           ผู้พัฒนาระบบดูในฐานะผู้บริหาร → "กำลังดูในฐานะ: ผู้บริหาร (อ่านอย่างเดียว)"
 *           ผู้พัฒนาระบบยังไม่สลับ → "บัญชีผู้พัฒนาระบบ (อ่านอย่างเดียว)"
 */
export function viewAsBannerText(profile) {
  const readOnly = profile?.realPositionCode === POSITIONS.DEVELOPER;
  if (profile?.viewingAs) {
    const text = `กำลังดูในฐานะ: ${profile.positionName ?? profile.viewingAs}`;
    return readOnly ? `${text} (อ่านอย่างเดียว)` : text;
  }
  return readOnly ? 'บัญชีผู้พัฒนาระบบ (อ่านอย่างเดียว)' : null;
}

/**
 * @param {object} context
 * @param {string|null} positionCode null = กลับเป็นตัวเอง
 * @returns {Promise<{ ok: boolean, errorMessage?: string }>}
 */
export async function switchViewAs(context, positionCode) {
  const result = await context.dataService.rpc('set_view_as_position', {
    target_position: positionCode,
  });
  if (!result.ok) return result;
  await context.sessionStore.reloadProfile();
  window.location.hash = '#/';
  return { ok: true };
}
