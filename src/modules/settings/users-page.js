/**
 * จัดการผู้ใช้/ตำแหน่ง (เฉพาะผู้บริหาร)
 * route: #/settings/users (รายการ) · #/settings/users/:id (แก้)
 * ตารางที่ใช้: profiles, positions
 * กติกาสำคัญ:
 *  - ตำแหน่งกำหนดสิทธิ์ทั้งหมด · เปลี่ยนได้เฉพาะผู้บริหาร (ฐานข้อมูลบังคับ)
 *  - ไม่มีการลบผู้ใช้ ใช้ "ปิดใช้งาน" แทน (ประวัติ "ใครทำ" ยังอ่านได้)
 *  - เพิ่มพนักงาน: เรียก Edge Function invite-employee (key ระดับผู้ดูแลอยู่ในฟังก์ชันเท่านั้น ไม่อยู่ในหน้าเว็บ)
 *    → พนักงานได้อีเมลลิงก์ตั้งรหัสผ่านเอง · ตำแหน่งตั้งให้ทันที
 *    ยังเพิ่มทาง Supabase Dashboard ได้เหมือนเดิม (ขึ้นในรายการแบบ "รอกำหนดตำแหน่ง")
 */
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';

/** เรียง: รอกำหนดตำแหน่งก่อน → ใช้งาน → ปิดใช้งาน แล้วตามชื่อ */
export function sortProfilesForAdmin(profiles) {
  const rank = (profile) => (!profile.is_active ? 2 : profile.position_code ? 1 : 0);
  return [...profiles].sort(
    (first, second) =>
      rank(first) - rank(second) || first.full_name.localeCompare(second.full_name, 'th')
  );
}

export function profileChip(profile) {
  if (!profile.is_active) return statusChip('ปิดใช้งาน', 'red');
  if (!profile.position_code) return statusChip('รอกำหนดตำแหน่ง', 'gold');
  const name = profile.positions?.name_th ?? profile.position_code;
  return statusChip(profile.can_switch_role ? `${name} · สลับมุมมองได้` : name, 'purple');
}

export async function renderUsersPage(container, _params, context) {
  const result = await context.dataService.list('profiles', { select: '*, positions(name_th)' });
  const profiles = sortProfilesForAdmin(result.data ?? []);
  container.append(
    subHeader({ title: 'ผู้ใช้และตำแหน่ง', eyebrow: 'ตั้งค่า', backHref: '#/settings' }),
    pageBody([
      await renderInviteSection(context, () => {
        container.replaceChildren();
        renderUsersPage(container, {}, context);
      }),
      result.ok ? null : emptyState(result.errorMessage),
      element(
        'div',
        { className: 'list' },
        profiles.map((profile) =>
          element(
            'a',
            { className: 'card list-item', attributes: { href: `#/settings/users/${profile.id}` } },
            [
              element('div', { className: 'card-row' }, [
                element('div', { className: 'list-item-main' }, [
                  element('span', { className: 'list-item-title', text: profile.full_name }),
                  element('span', {
                    className: 'list-item-meta',
                    text: [profile.nickname, profile.phone].filter(Boolean).join(' · '),
                  }),
                ]),
                profileChip(profile),
              ]),
            ]
          )
        )
      ),
    ])
  );
}

export async function renderUserEditPage(container, { id }, context) {
  const [profileResult, positionResult] = await Promise.all([
    context.dataService.getById('profiles', id),
    context.dataService.list('positions', { order: [['sort_order', true]] }),
  ]);
  const profile = profileResult.data;
  if (!profile) {
    container.append(
      subHeader({ title: 'ผู้ใช้', backHref: '#/settings/users' }),
      pageBody([emptyState('ไม่พบผู้ใช้')])
    );
    return;
  }
  const isSelf = profile.id === context.sessionStore.getState().profile.id;
  const fields = [
    { name: 'full_name', label: 'ชื่อ-นามสกุล', required: true },
    { name: 'nickname', label: 'ชื่อเล่น' },
    { name: 'phone', label: 'โทรศัพท์', type: 'tel' },
    {
      name: 'position_code',
      label: 'ตำแหน่ง (กำหนดสิทธิ์ทั้งหมด)',
      type: 'select',
      options: (positionResult.data ?? []).map((position) => ({
        value: position.code,
        label: position.name_th,
      })),
      // ชุด 28: ผู้พัฒนาระบบ = บัญชีผู้ดูแล/ผู้พัฒนา ดูได้ทุกหน้า (สลับ "ดูในฐานะ…" ได้เสมอ) แก้ไขไม่ได้
      hint: 'ว่าง = ยังไม่มีสิทธิ์เห็นข้อมูลใด ๆ · ผู้พัฒนาระบบ = ดูได้ทุกหน้า แก้ไขไม่ได้ ไม่เห็นชื่อสารจริง/% สูตร/ต้นทุน',
      // กันผู้บริหารถอดสิทธิ์ตัวเองโดยไม่ตั้งใจ
      readOnly: isSelf,
    },
    {
      name: 'is_active',
      label: 'ใช้งานได้ (ไม่ติ๊ก = ปิดบัญชี เข้าระบบแล้วไม่เห็นข้อมูล)',
      type: 'checkbox',
      readOnly: isSelf,
    },
    // บัญชีพิเศษ (ชุด 20-21): เมนู "ดูในฐานะ…" — เฉพาะบัญชีผู้บริหาร (คำตอบ PR #26 ข้อ 1 · ฐานข้อมูลบังคับ)
    // ยังไม่ได้รัน SQL ชุด 20 = ไม่มีคอลัมน์ → ไม่แสดงช่องนี้
    'can_switch_role' in profile && profile.position_code === 'executive'
      ? {
          name: 'can_switch_role',
          label: 'สลับมุมมองตำแหน่งได้ ("ดูในฐานะ…" ทุกตำแหน่ง — เฉพาะบัญชีผู้บริหาร)',
          type: 'checkbox',
        }
      : null,
  ].filter(Boolean);
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true, id: 'form-user' } },
    fields.map((field) => createFormField(field, profile[field.name]))
  );
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึก',
    attributes: { type: 'submit', form: 'form-user' },
  });

  container.append(
    subHeader({
      title: profile.full_name,
      eyebrow: 'ผู้ใช้และตำแหน่ง',
      backHref: '#/settings/users',
    }),
    pageBody([
      element('section', { className: 'card' }, [
        isSelf
          ? element('p', {
              className: 'muted',
              text: 'บัญชีของคุณเอง: เปลี่ยนตำแหน่ง/ปิดใช้งานตัวเองไม่ได้ (ให้ผู้บริหารอีกคนทำ)',
            })
          : null,
        form,
        message.element,
      ]),
    ]),
    element('div', { className: 'action-bar' }, [saveButton])
  );

  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const editableFields = fields.filter((field) => !field.readOnly);
    const values = readFormValues(form, editableFields);
    const errorMessage = validateFieldValues(editableFields, values);
    if (errorMessage) return message.showError(errorMessage);
    setBusy(saveButton, true);
    const result = await context.dataService.update('profiles', id, values);
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (!result.data) return message.showError('ไม่ได้บันทึก — ตำแหน่งของคุณไม่มีสิทธิ์แก้ผู้ใช้');
    window.location.hash = '#/settings/users';
  });
}

/** ฟอร์ม "+ เพิ่มพนักงาน" (ชื่อ อีเมล ตำแหน่ง) → อีเมลเชิญตั้งรหัสผ่าน */
async function renderInviteSection(context, reload) {
  const positions = await context.dataService.list('positions', { order: [['sort_order', true]] });
  const fields = [
    { name: 'full_name', label: 'ชื่อ-นามสกุล', required: true },
    { name: 'nickname', label: 'ชื่อเล่น' },
    { name: 'email', label: 'อีเมล (ใช้ login)', type: 'email', required: true },
    {
      name: 'position_code',
      label: 'ตำแหน่ง',
      type: 'select',
      required: true,
      options: (positions.data ?? []).map((position) => ({
        value: position.code,
        label: position.name_th,
      })),
    },
  ];
  const form = element(
    'form',
    { className: 'form', attributes: { novalidate: true } },
    fields.map((field) => createFormField(field))
  );
  const message = createMessage();
  const button = element('button', {
    className: 'button is-primary is-compact',
    text: 'ส่งอีเมลเชิญ',
    attributes: { type: 'submit' },
  });
  form.append(
    element('div', {
      className: 'muted',
      text: 'พนักงานจะได้อีเมลลิงก์ "ตั้งรหัสผ่าน" แล้ว login ได้ทันทีตามตำแหน่งที่เลือก',
    }),
    message.element,
    button
  );
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const values = readFormValues(form, fields);
    const errorMessage = validateFieldValues(fields, values);
    if (errorMessage) return message.showError(errorMessage);
    setBusy(button, true, 'กำลังส่ง...');
    const result = await context.dataService.invokeFunction('invite-employee', values);
    setBusy(button, false);
    if (!result.ok) {
      return message.showError(
        `${result.errorMessage} (ถ้าเพิ่งติดตั้ง ตรวจว่า deploy Edge Function แล้ว — docs/DEPLOY-EDGE-FUNCTIONS.md)`
      );
    }
    window.alert(result.data?.warning ?? `ส่งอีเมลเชิญไปที่ ${values.email} แล้ว`);
    reload();
  });
  return element('details', { className: 'card' }, [
    element('summary', { className: 'button is-primary is-compact', text: '+ เพิ่มพนักงาน' }),
    form,
  ]);
}
