import { POSITION_NAMES_TH } from '../../shared/constants/positions.js';
import { element, emptyState, replaceChildren } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { listAllRows } from '../../shared/ui/list-pagination.js';
import { showSaveConfirmation } from '../../shared/ui/save-confirmation.js';

export async function renderIndividualPermissions(container, dataService) {
  const [staff, grants] = await Promise.all([
    listAllRows(dataService, 'profiles', {
      select: 'id,full_name,position_code',
      filters: [
        ['is_active', 'eq', true],
        ['position_code', 'neq', 'developer'],
      ],
      order: [
        ['full_name', true],
        ['id', true],
      ],
    }),
    listAllRows(dataService, 'staff_secondary_positions', {
      order: [
        ['employee_id', true],
        ['position_code', true],
      ],
    }),
  ]);
  const employees = (staff.data ?? []).filter(({ position_code }) => position_code);
  if (!staff.ok || !grants.ok || !employees.length) {
    replaceChildren(container, [
      emptyState(staff.errorMessage ?? grants.errorMessage ?? 'ไม่มีบัญชีพนักงานให้ตั้งสิทธิ์'),
    ]);
    return;
  }
  const message = createMessage();
  const choices = element('div', { className: 'rd-workflow-grid' });
  const picker = element(
    'select',
    { attributes: { 'aria-label': 'บัญชีพนักงาน' } },
    employees.map((person) =>
      element('option', {
        text: `${person.full_name || 'ไม่ระบุชื่อ'} · ${POSITION_NAMES_TH[person.position_code]}`,
        attributes: { value: person.id },
      })
    )
  );
  const primary = element('p', { className: 'muted' });
  const assignments = new Map();
  for (const { employee_id, position_code } of grants.data ?? []) {
    if (!assignments.has(employee_id)) assignments.set(employee_id, new Set());
    assignments.get(employee_id).add(position_code);
  }
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกสิทธิ์รายบุคคล',
    attributes: { type: 'submit' },
  });
  function draw() {
    const employee = employees.find(({ id }) => id === picker.value);
    primary.textContent = `ตำแหน่งหลัก ${POSITION_NAMES_TH[employee.position_code]}`;
    const checked = assignments.get(employee.id) ?? new Set();
    replaceChildren(
      choices,
      Object.entries(POSITION_NAMES_TH)
        .filter(([code]) => !['executive', 'developer', employee.position_code].includes(code))
        .map(([code, label]) => {
          const control = element('input', {
            attributes: { type: 'checkbox', name: 'position', value: code },
          });
          control.checked = checked.has(code);
          return element('label', { className: 'permission-switch' }, [control, label]);
        })
    );
  }
  picker.addEventListener('change', () => {
    message.clear();
    draw();
  });
  const form = element('form', { className: 'card form permission-group' }, [
    element('header', { className: 'permission-summary' }, [
      element('h2', { text: 'ฝ่ายที่บัญชีนี้เข้าใช้ได้' }),
      element('span', {
        className: 'muted',
        text: 'บัญชีนี้ใช้เมนูของทุกฝ่ายที่เลือกได้ทันทีหลังเข้าสู่ระบบ',
      }),
    ]),
    element('label', { className: 'field permission-position-picker' }, [
      element('span', { className: 'field-label', text: 'บัญชีพนักงาน' }),
      picker,
    ]),
    primary,
    choices,
    message.element,
    element('div', { className: 'button-row' }, [save]),
  ]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const id = picker.value;
    const positions = new FormData(form).getAll('position');
    setBusy(save, true);
    picker.disabled = true;
    for (const input of choices.querySelectorAll('input')) input.disabled = true;
    const result = await dataService.rpc('save_staff_secondary_positions', {
      target_employee: id,
      positions,
    });
    setBusy(save, false);
    picker.disabled = false;
    for (const input of choices.querySelectorAll('input')) input.disabled = false;
    if (!result.ok) return message.showError(result.errorMessage);
    assignments.set(id, new Set(positions));
    message.clear();
    if (container.isConnected)
      showSaveConfirmation(container, 'บันทึกสิทธิ์รายบุคคลสำเร็จแล้ว', () => save.focus());
  });
  draw();
  replaceChildren(container, [form]);
}
