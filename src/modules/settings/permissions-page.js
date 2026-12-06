import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { POSITION_NAMES_TH } from '../../shared/constants/positions.js';

const resources = [
  ['customers', 'ลูกค้า'],
  ['suppliers', 'Supplier'],
  ['skus', 'SKU สินค้า'],
  ['company_profile', 'ข้อมูลบริษัท'],
];
const operations = [
  ['can_view', 'ดู'],
  ['can_add', 'เพิ่ม'],
  ['can_edit', 'แก้ไข'],
];

export async function renderPermissionsPage(container, _params, { sessionStore, dataService }) {
  if (sessionStore.getState().profile?.realPositionCode !== 'developer') return;
  const header = subHeader({ title: 'จัดการสิทธิ์', search: false });
  const result = await dataService.list('uat_role_master_permissions');
  if (!result.ok) {
    container.append(
      header,
      pageBody([emptyState('โหลดการตั้งค่าสิทธิ์ไม่ได้ กรุณาตรวจ SQL ของ Build 20')])
    );
    return;
  }
  const rules = new Map(
    (result.data ?? []).map((rule) => [rule.position_code + ':' + rule.resource, rule])
  );
  const select = element(
    'select',
    { attributes: { 'aria-label': 'ตำแหน่ง' } },
    Object.entries(POSITION_NAMES_TH)
      .filter(([code]) => code !== 'developer')
      .map(([code, name]) => element('option', { text: name, attributes: { value: code } }))
  );
  const message = createMessage();
  const tbody = element('tbody');
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกสิทธิ์',
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'form card' }, [
    element('label', { className: 'field' }, ['ตำแหน่ง', select]),
    element('p', {
      className: 'muted',
      text: 'กำหนดได้เฉพาะข้อมูลหลักด้านล่าง การเปิดใช้ยังขึ้นกับสิทธิ์เดิมของตำแหน่ง',
    }),
    element('table', { className: 'a4-table' }, [
      element('thead', {}, [
        element(
          'tr',
          {},
          ['ฟังก์ชัน', ...operations.map(([, label]) => label)].map((text) =>
            element('th', { text })
          )
        ),
      ]),
      tbody,
    ]),
    message.element,
    save,
  ]);
  const draw = () => {
    tbody.replaceChildren(
      ...resources.map(([resource, label]) => {
        const rule = rules.get(select.value + ':' + resource);
        return element('tr', {}, [
          element('th', { text: label }),
          ...operations.map(([operation, caption]) => {
            const input = element('input', {
              attributes: {
                type: 'checkbox',
                name: resource + ':' + operation,
                'aria-label': caption + ' ' + label,
              },
            });
            input.checked = rule?.[operation] ?? true;
            if (resource === 'company_profile' && operation === 'can_add') input.disabled = true;
            return element('td', {}, [input]);
          }),
        ]);
      })
    );
  };
  select.addEventListener('change', () => {
    message.clear();
    draw();
  });
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const position = select.value;
    const updates = resources.map(([resource]) => ({
      resource,
      ...Object.fromEntries(
        operations.map(([operation]) => [
          operation,
          form.elements.namedItem(resource + ':' + operation).checked,
        ])
      ),
    }));
    setBusy(save, true);
    select.disabled = true;
    const saved = await dataService.rpc('save_uat_master_permissions', {
      target_position: position,
      rules: updates,
    });
    select.disabled = false;
    setBusy(save, false);
    if (!saved.ok) return message.showError(saved.errorMessage);
    for (const rule of updates) rules.set(position + ':' + rule.resource, rule);
    message.showSuccess('บันทึกสิทธิ์แล้ว');
  });
  draw();
  container.append(header, pageBody([form]));
}
