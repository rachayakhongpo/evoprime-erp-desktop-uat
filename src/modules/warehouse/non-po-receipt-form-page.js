/**
 * รับเข้าโดยไม่มี PO (เฟส 2 ชุด B ข้อ A) — คลัง ผู้จัดการ ผู้บริหาร
 * route: #/warehouse/non-po/new
 * ตารางที่ใช้: v_materials, suppliers + create_non_po_receipt()
 * ทำอะไร: เลือกเหตุผล → รายการ (สาร Code · ถุง · น้ำหนัก/จำนวนจริง · Lot Supplier · หมดอายุ · ต้นทุน/หน่วย · รูป) → บันทึก
 *         → ระบบออก Lot + QR เข้ากักกัน QC → รอผู้จัดการ/ผู้บริหารอนุมัติ → QC ตรวจ
 * กติกาสำคัญ:
 *  - "ยกยอดตั้งต้นจากระบบเดิม" รับได้หลายรายการในใบเดียว (วันเริ่มใช้จริง) · เหตุผลอื่น = 1 รายการ
 *  - รูปบังคับทุกรายการ (เก็บ restricted/ เพราะอาจเห็นชื่อสาร) · ต้นทุนต่อหน่วยไม่บังคับ (กรอกได้เฉพาะผู้เห็นต้นทุน)
 */
import { uploadPhotos } from '../../shared/api/attachments.js';
import { notifyEvent } from '../../shared/api/notification-hooks.js';
import { canSeeCosts } from '../../shared/constants/formula-visibility.js';
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';
import { allowsMultipleItems, NON_PO_REASONS } from './requisition-helpers.js';

export async function renderNonPoReceiptFormPage(container, _params, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const showCost = canSeeCosts(position);
  const [materialResult, supplierResult] = await Promise.all([
    dataService.list('v_materials', {
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
    dataService.list('suppliers', {
      filters: [['is_active', 'eq', true]],
      order: [['name', true]],
    }),
  ]);
  const materials = materialResult.data ?? [];
  let reason = 'opening_balance';
  const reasonButtons = NON_PO_REASONS.map((option) =>
    element('button', {
      className: 'chip-choice',
      text: option.label,
      attributes: { type: 'button' },
    })
  );
  const reasonNote = element('input', {
    attributes: { type: 'text', placeholder: 'ระบุเหตุผล', 'aria-label': 'ระบุเหตุผล' },
  });
  const supplierSelect = element('select', { attributes: { 'aria-label': 'Supplier' } }, [
    element('option', { text: 'ไม่ระบุ', attributes: { value: '' } }),
    ...(supplierResult.data ?? []).map((supplier) =>
      element('option', { text: supplier.name, attributes: { value: supplier.id } })
    ),
  ]);
  const notesInput = element('input', {
    attributes: {
      type: 'text',
      placeholder: 'เช่น ยกยอดวันเริ่มใช้ 1 ธ.ค.',
      'aria-label': 'หมายเหตุ',
    },
  });
  const rows = [];
  const list = element('div', { className: 'list' });
  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มรายการ',
    attributes: { type: 'button' },
  });
  const field = (label, control) =>
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: label }),
      control,
    ]);

  const addRow = () => {
    const material = element('select', { attributes: { 'aria-label': 'สาร' } }, [
      element('option', { text: 'เลือกสาร...', attributes: { value: '' } }),
      ...materials.map((row) =>
        element('option', {
          text: `${row.code}${row.material_name ? ` · ${row.material_name}` : ''} (${row.stock_unit})`,
          attributes: { value: row.id },
        })
      ),
    ]);
    const containers = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'numeric',
        min: '0',
        step: '1',
        'aria-label': 'จำนวนถุง',
      },
    });
    const quantity = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        min: '0',
        step: 'any',
        'aria-label': 'น้ำหนัก/จำนวนจริง',
      },
    });
    const supplierLot = element('input', {
      attributes: { type: 'text', 'aria-label': 'Lot Supplier' },
    });
    const expiry = element('input', { attributes: { type: 'date', 'aria-label': 'วันหมดอายุ' } });
    const cost = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        min: '0',
        step: 'any',
        'aria-label': 'ต้นทุนต่อหน่วย',
      },
    });
    const photos = createPhotoInput({ label: 'รูปถุง/ป้าย', required: true });
    const removeButton = element('button', {
      className: 'button is-link',
      text: 'ลบรายการ',
      attributes: { type: 'button' },
    });
    const row = { material, containers, quantity, supplierLot, expiry, cost, photos };
    const card = element('div', { className: 'card' }, [
      field('สาร', material),
      element('div', { className: 'field-grid' }, [
        field('จำนวนถุง/ภาชนะ', containers),
        field('น้ำหนัก/จำนวนจริง', quantity),
      ]),
      element('div', { className: 'field-grid' }, [
        field('Lot Supplier', supplierLot),
        field('วันหมดอายุ', expiry),
      ]),
      showCost ? field('ต้นทุนต่อหน่วย (บาท/หน่วยสต็อก · ไม่บังคับ)', cost) : null,
      photos.element,
      removeButton,
    ]);
    removeButton.addEventListener('click', () => {
      if (rows.length === 1) return;
      rows.splice(rows.indexOf(row), 1);
      card.remove();
    });
    rows.push(row);
    list.append(card);
  };
  const render = () => {
    reasonButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(NON_PO_REASONS[index].value === reason))
    );
    reasonNote.hidden = reason !== 'other';
    addButton.hidden = !allowsMultipleItems(reason);
    // เหตุผลอื่นนอกจากยกยอด = 1 รายการ
    while (!allowsMultipleItems(reason) && rows.length > 1) {
      rows.pop();
      list.lastElementChild.remove();
    }
  };
  reasonButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      reason = NON_PO_REASONS[index].value;
      render();
    })
  );
  addButton.addEventListener('click', addRow);
  addRow();
  render();

  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary is-large',
    text: 'บันทึก → ส่งผู้จัดการอนุมัติ',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    message.clear();
    if (reason === 'other' && !reasonNote.value.trim()) return message.showError('ระบุเหตุผล');
    const invalid = rows.findIndex(
      (row) =>
        !row.material.value || !(Number(row.quantity.value) > 0) || !row.photos.getFiles().length
    );
    if (invalid >= 0)
      return message.showError(`รายการที่ ${invalid + 1}: เลือกสาร กรอกจำนวน และถ่ายรูป`);
    setBusy(saveButton, true);
    const items = [];
    for (const row of rows) {
      const uploaded = await uploadPhotos(dataService, row.photos.getFiles(), {
        entityType: 'lot',
        restricted: true,
      });
      if (!uploaded.ok) {
        setBusy(saveButton, false);
        return message.showError(uploaded.errorMessage);
      }
      items.push({
        material_id: row.material.value,
        quantity: Number(row.quantity.value),
        container_count: row.containers.value === '' ? null : Number(row.containers.value),
        supplier_lot_number: row.supplierLot.value.trim() || null,
        expiry_date: row.expiry.value || null,
        unit_cost: showCost && row.cost.value !== '' ? Number(row.cost.value) : null,
        photo_paths: uploaded.paths,
      });
    }
    const result = await dataService.rpc('create_non_po_receipt', {
      reason_code: reason,
      items,
      reason_note: reasonNote.value.trim() || null,
      supplier_id: supplierSelect.value || null,
      notes: notesInput.value.trim() || null,
      device: navigator.userAgent,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    await notifyEvent('non_po_receipt_pending', {
      documentNumber: result.data.document_number,
      link: `#/warehouse/non-po/${result.data.id}`,
    });
    window.location.hash = `#/warehouse/non-po/${result.data.id}`;
  });

  container.append(
    subHeader({
      title: 'รับเข้าไม่มี PO',
      eyebrow: 'รับของเข้า',
      backHref: '#/warehouse/receiving',
    }),
    pageBody([
      element('section', { className: 'card' }, [
        element('div', { className: 'field' }, [
          element('span', { className: 'field-label', text: 'เหตุผล *' }),
          element('div', { className: 'chip-choices' }, reasonButtons),
        ]),
        reasonNote,
        field('Supplier (ไม่บังคับ)', supplierSelect),
        field('หมายเหตุ', notesInput),
      ]),
      list,
      addButton,
      element('div', {
        className: 'callout tone-gold',
        text: 'บันทึกแล้วระบบออก Lot + QR เข้ากักกัน QC · ต้องผู้จัดการ/ผู้บริหารอนุมัติก่อน QC ตรวจ',
      }),
      message.element,
    ]),
    element('div', { className: 'action-bar' }, [saveButton])
  );
}
