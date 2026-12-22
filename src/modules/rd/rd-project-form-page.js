/**
 * ทำ/แก้งาน R&D — R&D/ผู้บริหาร
 * route: #/rd/new · #/rd/:id/edit
 * ช่อง: ลูกค้า (ว่างได้) · ชื่องาน · ชนิดสินค้า · โจทย์ลูกค้า · กำหนดเสร็จ → save_rd_project()
 */
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { field, input, select } from './rd-form-ui.js';

export async function renderRdProjectFormPage(container, { id }, context) {
  const { dataService } = context;
  const [customerResult, existingResult, flowResult] = await Promise.all([
    dataService.list('customers', {
      filters: [['is_active', 'eq', true]],
      order: [['name', true]],
    }),
    id ? dataService.getById('rd_projects', id) : null,
    id ? dataService.list('rd_handoffs', { filters: [['project_id', 'eq', id]], limit: 1 }) : null,
  ]);
  const existing = existingResult?.data;
  const backHref = id ? `#/rd/${id}` : '#/rd';
  if (id && (!existing || existing.status === 'closed')) {
    container.append(
      subHeader({ title: 'แก้งาน R&D', backHref }),
      pageBody([emptyState(existing ? 'งานนี้ปิดแล้ว แก้ไม่ได้' : 'ไม่พบงาน R&D')])
    );
    return;
  }
  const customerSelect = select(
    [
      { value: '', label: 'ยังไม่ระบุลูกค้า (พัฒนาสูตรกลาง)' },
      ...(customerResult.data ?? []).map((customer) => ({
        value: customer.id,
        label: `${customer.contact_code ?? ''} ${customer.name}`.trim(),
      })),
    ],
    existing?.customer_id,
    { 'aria-label': 'ลูกค้า' }
  );
  const nameInput = input('text', existing?.project_name, {
    placeholder: 'เช่น เครื่องดื่มผงรสส้ม วิตามินซี',
    'aria-label': 'ชื่องาน',
  });
  const typeInput = input('text', existing?.product_type, {
    placeholder: 'เช่น ผงชง · แคปซูล · เม็ด',
    'aria-label': 'ชนิดสินค้า',
  });
  const targetInput = element('textarea', { attributes: { rows: '3', 'aria-label': 'โจทย์' } });
  targetInput.value = existing?.target_notes ?? '';
  const requirementLocked = Boolean(id && flowResult?.data?.[0]?.stage !== 'intake');
  const dueInput = input('date', existing?.due_date, { 'aria-label': 'กำหนดเสร็จ' });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึก',
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'card form' }, [
    field('ลูกค้า', customerSelect),
    field('ชื่องาน/โปรเจกต์ *', nameInput),
    field('ชนิดสินค้า', typeInput),
    requirementLocked
      ? null
      : field(
          'Requirement ลูกค้า',
          targetInput,
          'ความต้องการ รสชาติ รูปแบบแพ็คเกจ ราคาเป้าหมาย และข้อจำกัด'
        ),
    field('กำหนดเสร็จ', dueInput),
    message.element,
    saveButton,
  ]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    message.clear();
    if (!nameInput.value.trim()) return message.showError('ใส่ชื่องาน/โปรเจกต์');
    setBusy(saveButton, true);
    const result = await dataService.rpc('save_rd_project', {
      target_project_id: id ?? null,
      customer_id: customerSelect.value || null,
      project_name: nameInput.value,
      product_type: typeInput.value,
      target_notes: requirementLocked ? existing.target_notes : targetInput.value,
      due_date: dueInput.value || null,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (context.onEditSaved) return context.onEditSaved();
    window.location.hash = `#/rd/${result.data.id}`;
  });
  container.append(
    subHeader({ title: id ? `แก้ ${existing.document_number}` : 'งาน R&D ใหม่', backHref }),
    pageBody([form])
  );
}
