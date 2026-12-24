import { renderIndividualPermissions } from './individual-permissions.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { POSITION_NAMES_TH } from '../../shared/constants/positions.js';
import { RD_ACTION_PERMISSIONS } from '../rd/rd-requirements.js';
import { menuGroups } from '../../app/menu-groups.js';

const master = {
  '/settings/data/customers': 'customers',
  '/settings/data/suppliers': 'suppliers',
  '/settings/data/skus': 'skus',
  '/settings/company': 'company_profile',
};
const operations = [
  ['view', 'ดู'],
  ['add', 'เพิ่ม'],
  ['edit', 'แก้ไข'],
];

export async function renderPermissionsPage(container, _params, { sessionStore, dataService }) {
  if (sessionStore.getState().profile?.realPositionCode !== 'developer') return;
  const [results, masterResults] = await Promise.all([
    dataService.list('uat_role_menu_settings'),
    dataService.list('uat_role_master_permissions'),
  ]);
  if (!results.ok || !masterResults.ok) {
    container.append(
      subHeader({ title: 'จัดการสิทธิ์', search: false }),
      pageBody([emptyState('โหลดการตั้งค่าสิทธิ์ไม่ได้ กรุณาตรวจ SQL ของ Build 21')])
    );
    return;
  }
  const settings = new Map((results.data ?? []).map((row) => [row.position_code, row.rules]));
  const masterRows = new Map(
    (masterResults.data ?? []).map((row) => [row.position_code + ':' + row.resource, row])
  );
  const roles = Object.entries(POSITION_NAMES_TH).filter(([code]) => code !== 'developer');
  let selectedRole = roles[0][0];
  const positionPicker = element(
    'select',
    { attributes: { id: 'permission-position' } },
    roles.map(([code, label]) => element('option', { text: label, attributes: { value: code } }))
  );
  const positionField = element('div', { className: 'field permission-position-picker' }, [
    element('label', {
      className: 'field-label',
      text: 'ตำแหน่ง',
      attributes: { for: 'permission-position' },
    }),
    element('div', { className: 'permission-position-control' }, [positionPicker]),
  ]);
  const sections = element('div', { className: 'permission-sections' });
  const message = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกสิทธิ์',
    attributes: { type: 'submit', form: 'role-permissions-form' },
  });
  const form = element(
    'form',
    {
      className: 'form',
      attributes: { id: 'role-permissions-form' },
    },
    [message.element, sections]
  );

  function checkbox(name, label, checked) {
    const input = element('input', { attributes: { type: 'checkbox', name, 'aria-label': label } });
    input.checked = checked;
    return input;
  }
  function draw() {
    const rules = settings.get(selectedRole) ?? {};
    sections.replaceChildren(
      ...menuGroups.map(([title, subtitle, , items], group) =>
        element('section', { className: 'card permission-group' }, [
          element('header', { className: 'permission-summary' }, [
            element('h2', { text: title }),
            element('span', { className: 'muted', text: subtitle }),
          ]),
          element('label', { className: 'permission-switch' }, [
            checkbox('group:' + group, 'แสดงหมวด ' + title, rules['group:' + group] !== false),
            'แสดงหมวดนี้',
          ]),
          element('table', { className: 'permission-table' }, [
            element('thead', {}, [
              element(
                'tr',
                {},
                ['เมนู', ...operations.map(([, label]) => label)].map((text) =>
                  element('th', { text, attributes: { scope: 'col' } })
                )
              ),
            ]),
            element(
              'tbody',
              {},
              items
                .filter(([, path]) => path !== '/settings/permissions')
                .map(([label, path]) => {
                  const old = masterRows.get(selectedRole + ':' + master[path]);
                  return element('tr', {}, [
                    element('th', { text: label, attributes: { scope: 'row' } }),
                    ...operations.map(([operation, caption]) =>
                      element('td', {}, [
                        (path === '/' || path === '/tasks') && operation !== 'view'
                          ? '—'
                          : checkbox(
                              path + ':' + operation,
                              caption + ' ' + label,
                              (rules[path]?.[operation] ?? old?.['can_' + operation]) !== false
                            ),
                      ])
                    ),
                  ]);
                })
            ),
          ]),
        ])
      ),
      element('section', { className: 'card permission-group' }, [
        element('header', { className: 'permission-summary' }, [
          element('h2', { text: 'สิทธิ์ย่อย R&D และงานส่งต่อ' }),
          element('span', { className: 'muted', text: 'เปิดหรือปิดได้ภายในหน้าที่ของตำแหน่งเดิม' }),
        ]),
        element(
          'div',
          { className: 'rd-permission-groups' },
          [
            ['Requirement', ['intake', 'requirement_request', 'requirement_decide']],
            [
              'ทดลองและชิม',
              ['trial_write', 'submit_trial', 'trial_fail', 'taste', 'executive_approve', 'revise'],
            ],
            [
              'ยืนยันสูตรและแผนผลิต',
              ['send_sample', 'customer_confirm', 'handoff', 'plan', 'plan_approve', 'plan_revise'],
            ],
            [
              'คลัง จัดซื้อ และเริ่มผลิต',
              ['stock_ready', 'shortage', 'ordered', 'received', 'start'],
            ],
          ].map(([title, keys]) =>
            element('fieldset', { className: 'rd-permission-set' }, [
              element('legend', { text: title }),
              ...keys.map((key) => {
                const label = RD_ACTION_PERMISSIONS[key];
                return element('label', { className: 'rd-permission-row' }, [
                  checkbox(`rd-action:${key}`, label, rules['/rd-actions']?.[key] !== false),
                  element('span', { text: label }),
                ]);
              }),
            ])
          )
        ),
      ])
    );
  }

  positionPicker.addEventListener('change', (event) => {
    selectedRole = event.target.value;
    message.clear();
    draw();
  });
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const position = selectedRole;
    const rules = {};
    const masters = [];
    const read = (name) => form.elements.namedItem(name).checked;
    menuGroups.forEach(([, , , items], group) => {
      const enabled = read('group:' + group);
      rules['group:' + group] = enabled;
      for (const [, path] of items) {
        if (path === '/settings/permissions') continue;
        const item = Object.fromEntries(
          operations
            .filter(([key]) => (path !== '/' && path !== '/tasks') || key === 'view')
            .map(([key]) => [key, read(path + ':' + key)])
        );
        rules[path] = item;
        if (master[path])
          masters.push({
            resource: master[path],
            can_view: enabled && item.view,
            can_add: item.add,
            can_edit: item.edit,
          });
      }
    });
    rules['/rd-actions'] = Object.fromEntries(
      Object.keys(RD_ACTION_PERMISSIONS).map((key) => [key, read(`rd-action:${key}`)])
    );
    setBusy(save, true);
    positionPicker.disabled = true;
    const result = await dataService.rpc('save_uat_role_menu', {
      target_position: position,
      menu_rules: rules,
      master_rules: masters,
    });
    positionPicker.disabled = false;
    setBusy(save, false);
    if (!result.ok) return message.showError(result.errorMessage);
    settings.set(position, rules);
    message.clear();
    if (!container.isConnected) return;
    const ok = element('button', {
      className: 'button is-primary is-compact',
      text: 'ตกลง',
      on: { click: () => dialog.close() },
    });
    const dialog = element(
      'dialog',
      {
        className: 'permissions-saved-dialog',
        attributes: { 'aria-labelledby': 'permissions-saved-title' },
        on: {
          close: () => {
            dialog.remove();
            save.focus();
          },
        },
      },
      [
        element('h2', {
          text: 'บันทึกสิทธิ์สำเร็จแล้ว',
          attributes: { id: 'permissions-saved-title' },
        }),
        ok,
      ]
    );
    container.append(dialog);
    dialog.showModal();
  });
  const individual = element('div', { attributes: { hidden: true } });
  let individualLoaded = false;
  const modeButtons = [
    ['role', 'ตามตำแหน่ง', 'ตั้งสิทธิ์มาตรฐานให้ทั้งตำแหน่ง'],
    ['individual', 'รายบุคคล', 'เลือกฝ่ายที่พนักงานแต่ละคนเข้าใช้ได้'],
  ].map(([mode, label, description]) =>
    element(
      'button',
      {
        className: 'permission-mode-option',
        attributes: { type: 'button', 'aria-pressed': String(mode === 'role') },
        on: { click: () => setMode(mode) },
      },
      [element('strong', { text: label }), element('span', { text: description })]
    )
  );
  const roleActions = element('div', { className: 'permission-header-actions' }, [
    positionField,
    save,
  ]);
  function setMode(mode) {
    const byRole = mode === 'role';
    form.hidden = roleActions.hidden = !byRole;
    individual.hidden = byRole;
    modeButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(index === (byRole ? 0 : 1)))
    );
    if (!byRole && !individualLoaded) {
      individualLoaded = true;
      individual.append(emptyState('กำลังโหลดบัญชีพนักงาน'));
      void renderIndividualPermissions(individual, dataService);
    }
  }
  draw();
  container.append(
    subHeader({
      title: 'จัดการสิทธิ์',
      search: false,
      actions: [roleActions],
      below: [
        element(
          'div',
          {
            className: 'permission-mode-picker',
            attributes: { role: 'group', 'aria-label': 'รูปแบบการตั้งสิทธิ์' },
          },
          modeButtons
        ),
      ],
    }),
    pageBody([form, individual])
  );
}
