import { POSITION_NAMES_TH } from '../../shared/constants/positions.js';
import { createListPagination, listAllRows } from '../../shared/ui/list-pagination.js';
import { editIcon, viewIcon } from '../../shared/ui/icon-actions.js';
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
import { searchTerms } from '../../shared/ui/page-search.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';

const EMPLOYEE_COLUMNS = 'id, full_name, nickname, phone, position_code, is_active';
const positionLabel = (profile) =>
  POSITION_NAMES_TH[profile.position_code] ?? profile.positions?.name_th ?? profile.position_code;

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
  const name = positionLabel(profile);
  return statusChip(profile.must_change_password ? `${name} · รอตั้งรหัสผ่าน` : name, 'purple');
}

export async function renderUsersPage(container, _params, context) {
  const { profile } = context.sessionStore.getState();
  const canCreate = profile.realPositionCode === 'developer';
  const list = element('div');
  const search = element('input', {
    attributes: {
      type: 'search',
      'aria-label': 'ค้นหาชื่อ นามสกุล หรือชื่อเล่น',
      placeholder: 'ค้นหาชื่อ นามสกุล หรือชื่อเล่น',
    },
  });
  let profiles = [];
  const pagination = createListPagination(renderList);
  function renderList() {
    const terms = searchTerms(search.value);
    const visible = profiles.filter(({ full_name, nickname }) => {
      const words = searchTerms([full_name, nickname].filter(Boolean).join(' '));
      return terms.every((term) => words.some((word) => word.includes(term)));
    });
    const page = pagination.slice(visible);
    if (!visible.length) {
      list.replaceChildren(
        emptyState(terms.length ? 'ไม่พบพนักงานตามชื่อที่ค้นหา' : 'ยังไม่มีพนักงาน')
      );
      return;
    }
    list.replaceChildren(
      element(
        'div',
        { className: 'list' },
        page.map((profile) =>
          element('article', { className: 'card list-item' }, [
            element('div', { className: 'card-row' }, [
              element('div', { className: 'list-item-main' }, [
                element('span', { className: 'list-item-title', text: profile.full_name }),
                element('span', {
                  className: 'list-item-meta',
                  text: [profile.nickname, profile.phone].filter(Boolean).join(' · '),
                }),
              ]),
              profileChip(profile),
              viewIcon(`#/settings/users/${profile.id}/view`, `ดูข้อมูล ${profile.full_name}`),
              canCreate
                ? editIcon(`#/settings/users/${profile.id}`, `แก้ไข ${profile.full_name}`)
                : null,
            ]),
          ])
        )
      )
    );
  }
  async function refreshList() {
    const result = await listAllRows(context.dataService, 'profiles', {
      select: `${EMPLOYEE_COLUMNS}, must_change_password`,
      order: [['id', true]],
    });
    if (!result.ok) {
      profiles = [];
      pagination.footer.hidden = true;
      list.replaceChildren(emptyState(`โหลดรายชื่อพนักงานไม่ได้ · ${result.errorMessage}`));
      return;
    }
    profiles = sortProfilesForAdmin(result.data ?? []);
    renderList();
  }
  search.addEventListener('input', () => {
    pagination.reset();
    renderList();
  });
  const createButton = canCreate
    ? element('button', {
        className: 'button is-primary',
        text: '+ สร้างบัญชีพนักงาน',
        attributes: { type: 'button' },
        on: {
          click: async () => {
            setBusy(createButton, true);
            const dialog = await renderCreateEmployeeSection(context, async (savedDialog) => {
              search.value = '';
              pagination.reset();
              await refreshList();
              if (savedDialog.open) savedDialog.close();
            });
            setBusy(createButton, false);
            if (!container.contains(createButton)) return;
            container.append(dialog);
            dialog.addEventListener(
              'close',
              () => {
                dialog.remove();
                createButton.focus();
              },
              { once: true }
            );
            dialog.showModal();
          },
        },
      })
    : null;
  container.append(
    subHeader({
      title: 'บัญชีพนักงาน',
      backHref: '#/settings',
      search,
      actions: [createButton],
    }),
    pageBody([list, pagination.footer])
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
          text: positionLabel(profile) ?? 'รอกำหนดตำแหน่ง',
        }),
      ])
    );
    return;
  }
  const protectedAccess = profile.id === actor.id;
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
      readOnly: protectedAccess,
    },
    {
      name: 'is_active',
      label: 'อนุญาตให้เข้าใช้งาน',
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
              text: 'เพื่อให้ยังเข้าจัดการบัญชีได้ ระบบป้องกันการปิดหรือเปลี่ยนตำแหน่งบัญชีของตัวเอง',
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
    if (context.onEditSaved) await context.onEditSaved();
    if (profile.id === actor.id) await context.sessionStore.reloadProfile();
    if (context.onEditSaved) return;
    window.location.hash = '#/settings/users';
  });
}

export async function renderUserViewPage(container, { id }, context) {
  const result = await context.dataService.getById('profiles', id, EMPLOYEE_COLUMNS);
  const profile = result.data;
  container.append(
    subHeader({
      title: profile?.full_name ?? 'บัญชีพนักงาน',
      backHref: '#/settings/users',
      search: false,
    }),
    pageBody([
      profile
        ? element(
            'dl',
            { className: 'card record-readout' },
            [
              ['ชื่อ–นามสกุล', profile.full_name],
              ['ชื่อเล่น', profile.nickname],
              ['โทรศัพท์', profile.phone],
              ['ตำแหน่ง', positionLabel(profile)],
              ['สถานะ', profile.is_active ? 'ใช้งาน' : 'ปิดใช้งาน'],
            ].map(([label, value]) =>
              element('div', {}, [
                element('dt', { text: label }),
                element('dd', { text: value ?? '—' }),
              ])
            )
          )
        : emptyState(result.errorMessage ?? 'ไม่พบข้อมูลพนักงาน'),
    ])
  );
}
