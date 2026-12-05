/** รายชื่อพนักงานและการกำหนดตำแหน่งโดยผู้พัฒนาระบบ */
import { renderCreateEmployeeSection } from './create-employee-section.js';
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
  return statusChip(profile.must_change_password ? `${name} · รอตั้งรหัสผ่าน` : name, 'purple');
}

export async function renderUsersPage(container, _params, context) {
  const list = element('div');
  async function refreshList() {
    const result = await context.dataService.list('profiles', { select: '*, positions(name_th)' });
    if (!result.ok) {
      list.replaceChildren(emptyState(result.errorMessage));
      return;
    }
    const profiles = sortProfilesForAdmin(result.data ?? []);
    list.replaceChildren(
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
      )
    );
  }
  const { profile } = context.sessionStore.getState();
  const createSection =
    profile.realPositionCode === 'developer'
      ? await renderCreateEmployeeSection(context, refreshList)
      : null;
  container.append(
    subHeader({ title: 'บัญชีพนักงานและสิทธิ์', backHref: '#/settings' }),
    pageBody([createSection, list])
  );
  await refreshList();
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
  const actor = context.sessionStore.getState().profile;
  if (actor.realPositionCode !== 'developer') {
    container.append(
      subHeader({ title: profile.full_name, backHref: '#/settings/users' }),
      pageBody([
        element('p', {
          text: profile.positions?.name_th ?? profile.position_code ?? 'รอกำหนดตำแหน่ง',
        }),
      ])
    );
    return;
  }
  const privileged = ['executive', 'developer'];
  const protectedAccess = profile.id === actor.id || privileged.includes(profile.position_code);
  const fields = [
    { name: 'full_name', label: 'ชื่อ-นามสกุล', required: true },
    { name: 'nickname', label: 'ชื่อเล่น' },
    { name: 'phone', label: 'โทรศัพท์', type: 'tel' },
    {
      name: 'position_code',
      label: 'ตำแหน่ง (กำหนดสิทธิ์ทั้งหมด)',
      type: 'select',
      options: (positionResult.data ?? [])
        .filter(
          (position) =>
            !privileged.includes(position.code) || position.code === profile.position_code
        )
        .map((position) => ({
          value: position.code,
          label: position.name_th,
        })),
      readOnly: protectedAccess,
    },
    {
      name: 'is_active',
      label: 'ใช้งานได้ (ไม่ติ๊ก = ปิดบัญชี เข้าระบบแล้วไม่เห็นข้อมูล)',
      type: 'checkbox',
      readOnly: protectedAccess,
    },
  ];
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
        protectedAccess
          ? element('p', {
              className: 'muted',
              text: 'การเปลี่ยนตำแหน่งหรือสถานะของบัญชีผู้ดูแลระบบทำผ่าน Supabase',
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
    const result = await context.dataService.rpc('update_employee_access', {
      target_user_id: id,
      employee_full_name: values.full_name,
      employee_nickname: values.nickname || null,
      employee_phone: values.phone || null,
      employee_position: protectedAccess ? profile.position_code : values.position_code || null,
      employee_active: protectedAccess ? profile.is_active : values.is_active,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (!result.data) return message.showError('ไม่ได้บันทึก — ตำแหน่งของคุณไม่มีสิทธิ์แก้ผู้ใช้');
    if (profile.id === actor.id) await context.sessionStore.reloadProfile();
    window.location.hash = '#/settings/users';
  });
}
