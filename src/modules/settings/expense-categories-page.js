/**
 * หมวดค่าใช้จ่ายโรงงาน → รหัสผังบัญชี FlowAccount (ตั้งค่าได้ · เฟส 3.5)
 * route: #/settings/expense-categories (ผู้บริหาร + การเงิน แก้ได้ · ตำแหน่งอื่นดูได้)
 * ตารางที่ใช้: expense_categories + flowaccount_accounts (ผังบัญชีจริง 121 บัญชีจากแม่แบบ Template-Import-Expense.xlsx)
 * กติกาสำคัญ: ไฟล์ค่าใช้จ่ายส่งผังบัญชีรูปแบบ "รหัส / ชื่อบัญชี" เช่น "53031.01 / ค่าไฟฟ้า" → ต้องเลือกจากผังบัญชีเท่านั้น
 *             ปิดใช้งานแทนการลบ (รายการเก่าที่ใช้หมวดนี้ยังอ้างได้)
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { createAction, pageBody, subHeader } from '../../shared/ui/page-header.js';

export async function renderExpenseCategoriesPage(container, _params, context) {
  const { dataService } = context;
  const writable = canWrite(
    context.sessionStore.getState().profile.positionCode,
    'accounting_export'
  );
  const reload = () => {
    container.replaceChildren();
    renderExpenseCategoriesPage(container, _params, context);
  };
  const [categoryResult, accountResult] = await Promise.all([
    dataService.list('expense_categories', {
      order: [
        ['sort_order', true],
        ['name', true],
      ],
    }),
    dataService.list('flowaccount_accounts', { order: [['sort_order', true]] }),
  ]);
  const accounts = accountResult.data ?? [];
  // บัญชีค่าใช้จ่ายขึ้นก่อน (เลือกบ่อย) แล้วตามด้วยประเภทอื่น
  const sortedAccounts = [
    ...accounts.filter((account) => account.account_type === 'ค่าใช้จ่าย'),
    ...accounts.filter((account) => account.account_type !== 'ค่าใช้จ่าย'),
  ];
  const accountSelect = (value) => {
    const select = element(
      'select',
      { attributes: { 'aria-label': 'ผังบัญชี', disabled: !writable } },
      sortedAccounts.map((account) =>
        element('option', {
          text: `${account.code} / ${account.name}`,
          attributes: { value: account.code },
        })
      )
    );
    select.value = value ?? '59910';
    return select;
  };
  const message = createMessage();

  const categoryRow = (category) => {
    const name = element('input', {
      attributes: { type: 'text', 'aria-label': 'ชื่อหมวด', disabled: !writable },
    });
    name.value = category.name;
    const account = accountSelect(category.account_code);
    const active = element('input', {
      attributes: { type: 'checkbox', 'aria-label': 'ใช้งาน', disabled: !writable },
    });
    active.checked = category.is_active;
    const save = element('button', {
      className: 'button is-compact',
      text: 'บันทึก',
      attributes: { type: 'button' },
    });
    save.addEventListener('click', async () => {
      if (!name.value.trim()) return message.showError('ใส่ชื่อหมวด');
      setBusy(save, true);
      const result = await dataService.update('expense_categories', category.id, {
        name: name.value.trim(),
        account_code: account.value,
        is_active: active.checked,
      });
      setBusy(save, false);
      if (!result.ok) return message.showError(result.errorMessage);
      message.showSuccess(`บันทึก "${name.value.trim()}" แล้ว`);
    });
    return element(
      'div',
      {
        className: 'card',
        dataset: {
          pageSearchText: [category.name, category.account_code].filter(Boolean).join(' '),
        },
        style: { gap: '8px', opacity: category.is_active ? '1' : '0.6' },
      },
      [
        name,
        account,
        element(
          'label',
          { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
          [
            element('span', { className: 'checkbox-target' }, [active]),
            element('span', { text: 'ใช้งาน' }),
          ]
        ),
        writable ? save : null,
      ]
    );
  };

  const newName = element('input', {
    attributes: {
      type: 'text',
      'aria-label': 'ชื่อหมวดใหม่',
      placeholder: 'ชื่อหมวดใหม่ เช่น ค่าตรวจวิเคราะห์แล็บ',
    },
  });
  const newAccount = accountSelect('59910');
  const addButton = element('button', {
    className: 'button is-primary',
    text: '+ เพิ่มหมวด',
    attributes: { type: 'button' },
  });
  addButton.addEventListener('click', async () => {
    if (!newName.value.trim()) return message.showError('ใส่ชื่อหมวด');
    setBusy(addButton, true);
    const result = await dataService.insert('expense_categories', {
      name: newName.value.trim(),
      account_code: newAccount.value,
      sort_order: (categoryResult.data?.length ?? 0) + 1,
    });
    setBusy(addButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    reload();
  });

  const createSection = writable
    ? element('section', { className: 'card page-create-section', attributes: { hidden: true } }, [
        newName,
        newAccount,
        addButton,
      ])
    : null;
  container.append(
    subHeader({
      title: 'หมวดค่าใช้จ่าย',
      eyebrow: 'ตั้งค่า · ผังบัญชี FlowAccount',
      backHref: '#/settings',
      actions: [createSection && createAction('+ เพิ่มหมวด', createSection)],
    }),
    pageBody([
      element('div', {
        className: 'muted',
        text: 'แต่ละหมวดผูกรหัสผังบัญชีของบริษัทใน FlowAccount — ไฟล์ค่าใช้จ่ายจะส่ง "รหัส / ชื่อบัญชี" ตามหมวดที่เลือก',
      }),
      ...(categoryResult.data ?? []).map(categoryRow),
      createSection,
      writable
        ? null
        : element('div', { className: 'muted', text: 'แก้ได้เฉพาะผู้บริหาร/การเงิน' }),
      message.element,
    ])
  );
}
