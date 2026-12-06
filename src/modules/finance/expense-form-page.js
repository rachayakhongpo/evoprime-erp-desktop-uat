import { bindTaxIdField, taxIdError } from '../../shared/utils/tax-id.js';
/**
 * บันทึกค่าใช้จ่ายโรงงาน — เฟส 3.5 ชุด B
 * route: #/expenses/new (ผู้บริหาร · การเงิน · ผู้จัดการโรงงาน)
 * ตารางที่ใช้: suppliers · expense_categories · accounting_settings → record_expense()
 *              (เพิ่มผู้รับเงินทั่วไปได้ในหน้านี้ — suppliers.supplier_kind = general_payee)
 * กติกาสำคัญ:
 *  - ทุกรายการ: หมวด (→ ผังบัญชี FlowAccount) · รายละเอียด · จำนวน หน่วย ราคา ส่วนลด · VAT 7% / 0% / ยกเว้นภาษี
 *    · หัก ณ ที่จ่าย (ภงด 3/53 + ประเภทเงินได้ + อัตรา) ใส่ครบหรือไม่ใส่เลย
 *  - รูปใบเสร็จ/ใบกำกับบังคับอย่างน้อย 1 รูป
 *  - จ่ายแล้ว (วันที่+วิธี) หรือค้างจ่าย (เครดิต/วันครบกำหนด)
 *  - ยอดรวมเกินวงเงิน (ตั้งค่า เริ่มต้น 5,000 บาท) → รอผู้จัดการ/ผู้บริหารอนุมัติก่อนจ่าย
 *    ตัวอย่าง: ค่าซ่อมเครื่อง 48,500 + VAT 3,395 = 51,895 → รออนุมัติ
 */
import { uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { element, emptyState, replaceChildren } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import { formatMoney } from '../../shared/utils/thai-format.js';
import { PAYMENT_METHODS } from './billing-helpers.js';
import {
  computeExpenseTotals,
  EXPENSE_VAT_TYPES,
  INCOME_TYPES,
  needsIncomeDescription,
  validateExpenseLine,
  WITHHOLDING_FORMS,
  WITHHOLDING_RATES,
} from './expense-helpers.js';

const today = () => new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
const field = (label, input) =>
  element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    input,
  ]);
const input = (attributes) => element('input', { attributes });
const select = (label, options, emptyLabel) =>
  element('select', { attributes: { 'aria-label': label } }, [
    emptyLabel !== undefined
      ? element('option', { text: emptyLabel, attributes: { value: '' } })
      : null,
    ...options.map(([value, text]) => element('option', { text, attributes: { value } })),
  ]);

/** ตัวเลือกแบบชิป (เลือกได้ 1) */
function chipChoice(items, initial, onChange) {
  let value = initial;
  const buttons = items.map(([, label]) =>
    element('button', { className: 'chip-choice', text: label, attributes: { type: 'button' } })
  );
  const refresh = () =>
    buttons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(items[index][0] === value))
    );
  buttons.forEach((button, index) =>
    button.addEventListener('click', () => {
      value = items[index][0];
      refresh();
      onChange?.(value);
    })
  );
  refresh();
  return { element: element('div', { className: 'chip-choices' }, buttons), getValue: () => value };
}

export async function renderExpenseFormPage(container, _params, context) {
  const { dataService } = context;
  const [supplierResult, categoryResult, settingResult] = await Promise.all([
    dataService.list('suppliers', {
      select: 'id, name, contact_code, payment_terms_days, is_active',
      order: [['name', true]],
    }),
    dataService.list('expense_categories', {
      filters: [['is_active', 'eq', true]],
      order: [
        ['sort_order', true],
        ['name', true],
      ],
    }),
    dataService.list('accounting_settings', { limit: 1 }),
  ]);
  const suppliers = (supplierResult.data ?? []).filter((row) => row.is_active !== false);
  const categories = categoryResult.data ?? [];
  const approvalLimit = Number(settingResult.data?.[0]?.expense_approval_limit ?? 5000);
  if (!supplierResult.ok || !categoryResult.ok) {
    container.append(
      subHeader({ title: 'บันทึกค่าใช้จ่าย', backHref: '#/expenses' }),
      pageBody([emptyState(supplierResult.errorMessage ?? categoryResult.errorMessage)])
    );
    return;
  }
  const message = createMessage();

  // ---------------- หัวเอกสาร ----------------
  const supplierSelect = select(
    'ผู้จำหน่าย/ผู้รับเงิน',
    suppliers.map((row) => [
      row.id,
      `${row.name}${row.contact_code ? ` (${row.contact_code})` : ''}`,
    ]),
    '— เลือกผู้จำหน่าย/ผู้รับเงิน —'
  );
  const dateInput = input({ type: 'date', 'aria-label': 'วันที่เอกสาร' });
  dateInput.value = today();
  const descriptionInput = input({
    type: 'text',
    'aria-label': 'รายละเอียดเอกสาร',
    placeholder: 'รายละเอียดเอกสาร (ถ้ามี) เช่น ค่าไฟเดือน พ.ย.',
  });
  const notesInput = input({
    type: 'text',
    'aria-label': 'หมายเหตุ',
    placeholder: 'หมายเหตุ (ส่งไป FlowAccount)',
  });
  const internalInput = input({
    type: 'text',
    'aria-label': 'โน้ตภายใน',
    placeholder: 'โน้ตภายในบริษัท (ถ้ามี)',
  });

  // ผู้รับเงินใหม่ (ชุด 15): เพิ่มเป็น "ผู้รับเงินทั่วไป" — ผู้จัดการโรงงานเพิ่มได้เฉพาะประเภทนี้ (RLS)
  //   Supplier วัตถุดิบเพิ่มที่ ตั้งค่า → ข้อมูลหลัก → Supplier (จัดซื้อ/การเงิน)
  const newPayeeName = input({
    type: 'text',
    'aria-label': 'ชื่อผู้รับเงินใหม่',
    placeholder: 'ชื่อ เช่น การไฟฟ้าส่วนภูมิภาค สาขา…',
  });
  const newPayeeTaxId = input({
    type: 'text',
    inputmode: 'numeric',
    'aria-label': 'เลขผู้เสียภาษีผู้รับเงินใหม่',
    placeholder: 'เลขผู้เสียภาษี 13 หลัก (ถ้ามี)',
  });
  const newPayeeTaxError = element('span', {
    className: 'field-validation',
    attributes: { role: 'status' },
  });
  bindTaxIdField(newPayeeTaxId, newPayeeTaxError);
  const newPayeeButton = element('button', {
    className: 'button is-compact',
    text: 'เพิ่มผู้รับเงิน',
    attributes: { type: 'button' },
  });
  newPayeeButton.addEventListener('click', async () => {
    const name = newPayeeName.value.trim();
    const taxId = newPayeeTaxId.value;
    if (!name) return message.showError('ใส่ชื่อผู้รับเงิน');
    const taxError = taxIdError(taxId);
    if (taxError) return message.showError(taxError);
    setBusy(newPayeeButton, true);
    const result = await dataService.insert('suppliers', {
      name,
      tax_id: taxId || null,
      branch_code: taxId ? '00000' : null,
      supplier_kind: 'general_payee',
    });
    setBusy(newPayeeButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    const saved = result.data;
    suppliers.push(saved);
    supplierSelect.append(
      element('option', {
        text: `${saved.name}${saved.contact_code ? ` (${saved.contact_code})` : ''}`,
        attributes: { value: saved.id },
      })
    );
    supplierSelect.value = saved.id;
    newPayeeBox.open = false;
    message.showSuccess(`เพิ่มผู้รับเงิน "${saved.name}" แล้ว`);
  });
  const newPayeeBox = element('details', {}, [
    element('summary', { text: '+ ผู้รับเงินใหม่ (ค่าไฟ ค่าซ่อม ฯลฯ)' }),
    newPayeeName,
    newPayeeTaxId,
    newPayeeTaxError,
    newPayeeButton,
    element('div', {
      className: 'muted',
      text: 'Supplier วัตถุดิบ/บรรจุภัณฑ์ ให้จัดซื้อ/การเงินเพิ่มที่ ตั้งค่า → ข้อมูลหลัก',
    }),
  ]);

  // ---------------- รายการ ----------------
  const lines = [];
  const linesBox = element('div', { className: 'list' });
  const totalsBox = element('div', { className: 'callout tone-gold' });
  const refreshTotals = () => {
    const totals = computeExpenseTotals(lines.map((line) => line.read()));
    totalsBox.textContent = [
      `ก่อน VAT ${formatMoney(totals.subtotal)}`,
      `VAT ${formatMoney(totals.vat)}`,
      `รวม ${formatMoney(totals.total)}`,
      totals.withholding ? `หัก ณ ที่จ่าย ${formatMoney(totals.withholding)}` : null,
      `จ่ายจริง ${formatMoney(totals.net)} บาท`,
      totals.total > approvalLimit
        ? `เกินวงเงิน ${formatMoney(approvalLimit)} → รออนุมัติก่อนจ่าย`
        : null,
    ]
      .filter(Boolean)
      .join(' · ');
    return totals;
  };
  const addLine = () => {
    const category = select(
      'หมวดค่าใช้จ่าย',
      categories.map((row) => [row.id, `${row.name} (${row.account_code})`]),
      '— หมวด (ผังบัญชี) —'
    );
    const description = input({
      type: 'text',
      'aria-label': 'รายละเอียดค่าใช้จ่าย',
      placeholder: 'รายละเอียด *',
    });
    const quantity = input({
      type: 'number',
      inputmode: 'decimal',
      step: 'any',
      min: '0',
      'aria-label': 'จำนวน',
    });
    quantity.value = '1';
    const unit = input({
      type: 'text',
      maxlength: '10',
      'aria-label': 'หน่วย',
      placeholder: 'หน่วย',
    });
    const unitPrice = input({
      type: 'number',
      inputmode: 'decimal',
      step: '0.01',
      min: '0',
      'aria-label': 'ราคาต่อหน่วย',
      placeholder: 'ราคา/หน่วย *',
    });
    const discount = input({
      type: 'number',
      inputmode: 'decimal',
      step: '0.01',
      min: '0',
      'aria-label': 'ส่วนลด',
      placeholder: 'ส่วนลด (บาท)',
    });
    const vat = chipChoice(
      EXPENSE_VAT_TYPES.map((value) => [
        value,
        value === '7%' ? 'VAT 7%' : value === '0%' ? 'VAT 0%' : value,
      ]),
      '7%',
      refreshTotals
    );
    const form = select(
      'แบบฟอร์มหัก ณ ที่จ่าย',
      WITHHOLDING_FORMS.map((value) => [value, value]),
      'ไม่หัก ณ ที่จ่าย'
    );
    const income = select(
      'ประเภทเงินได้',
      INCOME_TYPES.map((value) => [value, value]),
      '— ประเภทเงินได้ —'
    );
    const incomeDescription = input({
      type: 'text',
      'aria-label': 'คำอธิบายประเภทเงินได้',
      placeholder: 'คำอธิบายประเภทเงินได้ (ข้อ 6 / 4(ข)(1.3) / 4(ข)(2.5))',
    });
    const rate = select(
      'อัตราหัก',
      WITHHOLDING_RATES.map((value) => [String(value), `${value}%`]),
      '— อัตรา —'
    );
    const withholdingBox = element('div', { className: 'field-grid' }, [
      income,
      rate,
      incomeDescription,
    ]);
    const refreshWithholding = () => {
      withholdingBox.hidden = !form.value;
      incomeDescription.hidden = !needsIncomeDescription(income.value);
      refreshTotals();
    };
    form.addEventListener('change', () => {
      // ภงด 53 (นิติบุคคล) ส่วนใหญ่เป็นค่าบริการ 3% · ค่าขนส่ง 1% — ตั้งค่าเริ่มต้นให้ แก้ได้
      if (form.value && !income.value) income.value = INCOME_TYPES[12];
      if (form.value && !rate.value) rate.value = '3';
      refreshWithholding();
    });
    income.addEventListener('change', refreshWithholding);
    const removeButton = element('button', {
      className: 'button is-compact',
      text: 'ลบรายการ',
      attributes: { type: 'button' },
    });
    const card = element('div', { className: 'card', style: { gap: '8px' } }, [
      category,
      description,
      element('div', { className: 'field-grid' }, [quantity, unit, unitPrice, discount]),
      vat.element,
      form,
      withholdingBox,
      removeButton,
    ]);
    const line = {
      card,
      read: () => ({
        category_id: category.value,
        description: description.value.trim(),
        quantity: quantity.value === '' ? 1 : Number(quantity.value),
        unit: unit.value.trim(),
        unit_price: unitPrice.value === '' ? '' : Number(unitPrice.value),
        discount: Number(discount.value || 0),
        vat_type: vat.getValue(),
        withholding_form: form.value || null,
        income_type: form.value ? income.value || null : null,
        income_type_description: form.value ? incomeDescription.value.trim() || null : null,
        withholding_rate: form.value && rate.value ? Number(rate.value) : null,
      }),
    };
    category.addEventListener('change', () => {
      if (!description.value)
        description.value = category.selectedOptions[0]?.text.replace(/ \(.*\)$/, '') ?? '';
    });
    for (const element_ of [quantity, unitPrice, discount])
      element_.addEventListener('input', refreshTotals);
    removeButton.addEventListener('click', () => {
      if (lines.length === 1) return;
      lines.splice(lines.indexOf(line), 1);
      renderLines();
    });
    lines.push(line);
    refreshWithholding();
    renderLines();
  };
  const renderLines = () => {
    replaceChildren(
      linesBox,
      lines.map((line) => line.card)
    );
    refreshTotals();
  };
  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มรายการ',
    attributes: { type: 'button' },
  });
  addButton.addEventListener('click', addLine);
  addLine();

  // ---------------- การจ่าย ----------------
  const creditInput = input({
    type: 'number',
    inputmode: 'numeric',
    min: '0',
    max: '999',
    'aria-label': 'เครดิต (วัน)',
  });
  creditInput.value = '0';
  const dueInput = input({ type: 'date', 'aria-label': 'วันครบกำหนด' });
  const paidOnInput = input({ type: 'date', 'aria-label': 'วันที่จ่าย' });
  paidOnInput.value = today();
  const method = chipChoice(
    PAYMENT_METHODS.map((item) => [item.value, item.label]),
    'transfer'
  );
  const creditBox = element('div', { className: 'field-grid' }, [
    field('เครดิต (วัน)', creditInput),
    field('หรือวันครบกำหนด', dueInput),
  ]);
  const paidBox = element('div', {}, [field('วันที่จ่าย', paidOnInput), method.element]);
  const payMode = chipChoice(
    [
      ['credit', 'ค้างจ่าย (เครดิต)'],
      ['paid', 'จ่ายแล้ว'],
    ],
    'credit',
    (value) => {
      creditBox.hidden = value !== 'credit';
      paidBox.hidden = value !== 'paid';
    }
  );
  paidBox.hidden = true;
  supplierSelect.addEventListener('change', () => {
    const supplier = suppliers.find((row) => row.id === supplierSelect.value);
    if (supplier?.payment_terms_days) creditInput.value = String(supplier.payment_terms_days);
  });

  const photos = createPhotoInput({ label: 'รูปใบเสร็จ/ใบกำกับภาษี', required: true });
  const saveButton = element('button', {
    className: 'button is-primary is-large',
    text: 'บันทึกค่าใช้จ่าย',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    if (!supplierSelect.value) return message.showError('เลือกผู้จำหน่าย/ผู้รับเงิน');
    if (!dateInput.value) return message.showError('ใส่วันที่เอกสาร');
    const lineValues = lines.map((line) => line.read());
    for (const [index, line] of lineValues.entries()) {
      const error = validateExpenseLine(line, index);
      if (error) return message.showError(error);
    }
    if (!photos.getFiles().length)
      return message.showError('ถ่ายรูปใบเสร็จ/ใบกำกับอย่างน้อย 1 รูป (บังคับ)');
    const totals = refreshTotals();
    const paid = payMode.getValue() === 'paid';
    if (paid && totals.total > approvalLimit)
      return message.showError(
        `ยอดเกินวงเงิน ${formatMoney(approvalLimit)} บาท ต้องรออนุมัติก่อน — บันทึกเป็น "ค้างจ่าย" แล้วจ่ายหลังอนุมัติ`
      );
    setBusy(saveButton, true);
    const uploaded = await uploadPhotos(dataService, photos.getFiles(), {
      entityType: 'expense',
      restricted: false,
    });
    if (!uploaded.ok) {
      setBusy(saveButton, false);
      return message.showError(uploaded.errorMessage);
    }
    const result = await dataService.rpc('record_expense', {
      target_supplier_id: supplierSelect.value,
      expense_date: dateInput.value,
      lines: lineValues,
      photo_paths: uploaded.paths,
      credit_days: paid ? 0 : Number(creditInput.value || 0),
      due_date: paid ? null : dueInput.value || null,
      description: descriptionInput.value || null,
      notes: notesInput.value || null,
      internal_note: internalInput.value || null,
      paid_on: paid ? paidOnInput.value : null,
      payment_method: paid ? method.getValue() : null,
      device: navigator.userAgent,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    // ยอดเกินวงเงิน → แจ้งผู้บริหาร/ผู้จัดการอนุมัติ (ข้อความไม่มียอดเงิน — LINE ไม่ใส่ตัวเลขเงิน)
    if (result.data.status === 'pending_approval')
      await notifyEvent('expense_pending_approval', {
        documentNumber: result.data.document_number,
        link: `#/expenses/${result.data.id}`,
        message: 'ค่าใช้จ่ายเกินวงเงิน รออนุมัติ',
      });
    window.location.hash = `#/expenses/${result.data.id}`;
  });

  container.append(
    subHeader({ title: 'บันทึกค่าใช้จ่าย', eyebrow: 'ค่าใช้จ่ายโรงงาน', backHref: '#/expenses' }),
    pageBody([
      element('section', { className: 'card' }, [
        field('ผู้จำหน่าย/ผู้รับเงิน *', supplierSelect),
        newPayeeBox,
        field('วันที่เอกสาร *', dateInput),
        descriptionInput,
      ]),
      element('h2', { className: 'card-section-title', text: 'รายการค่าใช้จ่าย' }),
      linesBox,
      addButton,
      totalsBox,
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'การจ่ายเงิน' }),
        payMode.element,
        creditBox,
        paidBox,
      ]),
      element('section', { className: 'card' }, [photos.element, notesInput, internalInput]),
      saveButton,
      message.element,
    ])
  );
}
