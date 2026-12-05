/**
 * ใบขอซื้อแบบกรอกเอง — จัดซื้อ/วางแผน/ผู้บริหาร
 * route: #/purchasing/requests/new
 * ฟังก์ชันฐานข้อมูล: create_purchase_request(items, needed_by, 'manual') → เลข PR-2569-0001 ระบบออกให้
 * (ใบขอซื้อจากสารที่ขาด สร้างที่หน้าแผนจอง #/planning/reservations)
 * ตัวอย่าง: M-0017 200 kg ต้องการภายใน 5 ธ.ค. → PR-2569-0003 สถานะ "รอทำ PO"
 */
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { thaiDateKey } from '../../shared/utils/thai-format.js';

export async function renderPurchaseRequestFormPage(container, _params, context) {
  const { dataService } = context;
  const materialResult = await dataService.list('v_materials', {
    filters: [['is_active', 'eq', true]],
    order: [['code', true]],
  });
  const materials = materialResult.data ?? [];

  const neededByInput = element('input', {
    attributes: { type: 'date', 'aria-label': 'ต้องการของภายใน' },
  });
  neededByInput.value = thaiDateKey(new Date());
  const notesInput = element('textarea', { attributes: { 'aria-label': 'หมายเหตุ', rows: '2' } });
  const rows = [];
  const rowList = element('div', { className: 'list' });
  const addRow = () => {
    const select = element('select', { attributes: { 'aria-label': 'สาร' } }, [
      element('option', { text: 'เลือกสาร...', attributes: { value: '' } }),
      // ชื่อจริงมาจาก v_materials เฉพาะตำแหน่งที่เห็นได้ (ตำแหน่งอื่นเห็นแค่ Code)
      ...materials.map((material) =>
        element('option', {
          text: `${material.code}${material.material_name ? ` · ${material.material_name}` : ''} (${material.stock_unit})`,
          attributes: { value: material.id },
        })
      ),
    ]);
    const quantityInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: 'any',
        min: '0',
        placeholder: 'จำนวน (หน่วยสต็อก)',
        'aria-label': 'จำนวน',
      },
    });
    const removeButton = element('button', {
      className: 'icon-button',
      text: '✕',
      attributes: { type: 'button', 'aria-label': 'ลบแถว' },
    });
    const row = { select, quantityInput };
    const rowElement = element(
      'div',
      { className: 'formula-row', style: { 'grid-template-columns': 'minmax(0, 1fr) 120px 44px' } },
      [select, quantityInput, removeButton]
    );
    removeButton.addEventListener('click', () => {
      rows.splice(rows.indexOf(row), 1);
      rowElement.remove();
    });
    rows.push(row);
    rowList.append(rowElement);
  };
  addRow();
  const addRowButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มแถว',
    attributes: { type: 'button' },
  });
  addRowButton.addEventListener('click', addRow);

  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึกใบขอซื้อ',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    message.clear();
    const items = rows
      .filter((row) => row.select.value || row.quantityInput.value)
      .map((row) => ({ material_id: row.select.value, quantity: Number(row.quantityInput.value) }));
    if (items.length === 0) return message.showError('เพิ่มสารอย่างน้อย 1 รายการ');
    const invalid = items.findIndex((item) => !item.material_id || !(item.quantity > 0));
    if (invalid >= 0) return message.showError(`แถวที่ ${invalid + 1}: เลือกสารและกรอกจำนวน > 0`);
    setBusy(saveButton, true);
    const result = await dataService.rpc('create_purchase_request', {
      items,
      needed_by: neededByInput.value || null,
      source: 'manual',
      notes: notesInput.value.trim() || null,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    window.location.hash = `#/purchasing/requests/${result.data.id}`;
  });

  container.append(
    subHeader({ title: 'ใบขอซื้อใหม่', eyebrow: 'จัดซื้อ', backHref: '#/purchasing' }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', { className: 'form' }, [
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: 'ต้องการของภายใน' }),
            neededByInput,
          ]),
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: 'หมายเหตุ' }),
            notesInput,
          ]),
        ]),
      ]),
      element('section', { className: 'card' }, [
        element('h2', { className: 'card-section-title', text: 'รายการสาร' }),
        rowList,
        addRowButton,
      ]),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [saveButton])
  );
}
