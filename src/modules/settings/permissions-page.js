import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { POSITION_NAMES_TH } from '../../shared/constants/positions.js';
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
  const header = subHeader({ title: 'จัดการสิทธิ์', search: false });
  const [results, masterResults] = await Promise.all([
    dataService.list('uat_role_menu_settings'),
    dataService.list('uat_role_master_permissions'),
  ]);
  if (!results.ok || !masterResults.ok) {
    container.append(
      header,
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
  const roleInputs = roles.map(([code], index) => {
    const input = element('input', {
      attributes: { type: 'radio', name: 'permission-position', value: code },
    });
    input.checked = index === 0;
    return input;
  });
  const positionPicker = element('fieldset', { className: 'permission-position-grid' }, [
    element('legend', { text: 'เลือกตำแหน่ง' }),
    ...roles.map(([, label], index) =>
      element('label', { className: 'permission-position-option' }, [
        roleInputs[index],
        element('span', { text: label }),
      ])
    ),
  ]);
  const sections = element('div', { className: 'permission-sections' });
  const message = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกสิทธิ์',
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'form' }, [
    element('div', { className: 'card permission-toolbar' }, [positionPicker, save]),
    message.element,
    sections,
  ]);

  function checkbox(name, label, checked) {
    const input = element('input', { attributes: { type: 'checkbox', name, 'aria-label': label } });
    input.checked = checked;
    return input;
  }
  function draw() {
    const rules = settings.get(selectedRole) ?? {};
    sections.replaceChildren(
      ...menuGroups.map(([title, subtitle, , items], group) =>
        element(
          'details',
          { className: 'card permission-group', attributes: { open: group === 0 } },
          [
            element('summary', { className: 'permission-summary' }, [
              element('strong', { text: title }),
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
                    element('th', { text })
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
                          checkbox(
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
          ]
        )
      )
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
        const item = Object.fromEntries(operations.map(([key]) => [key, read(path + ':' + key)]));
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
    message.showSuccess('บันทึกสิทธิ์แล้ว');
  });
  draw();
  container.append(header, pageBody([form]));
}
