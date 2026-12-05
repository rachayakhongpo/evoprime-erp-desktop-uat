/**
 * ส่วน "สารที่ขาด → ใบขอซื้อ" บนหน้าแผนจองสาร
 * ทำอะไร: แสดงสารที่ขาดจาก v_material_shortages · ติ๊กเลือก · ระบบใส่จำนวนขาดให้ (แก้ได้) → สร้างใบขอซื้อ
 * สูตร (ตัวอย่าง): M-0001 กันไว้ 734.4 kg − สั่งซื้อแล้ว 300 − ขอซื้อแล้ว 100 = ขาด 334.4 kg
 * กติกาสำคัญ:
 *  - ยังไม่หักสต็อกในคลัง (เฟส 2) → เตือนให้ตรวจคลังก่อนสั่ง
 *  - สารแสดงเป็น Code (วางแผนไม่เห็นชื่อจริง — Blueprint 11.2)
 *  - สร้างได้: วางแผน จัดซื้อ ผู้บริหาร (create_purchase_request ตรวจสิทธิ์ซ้ำที่ฐานข้อมูล)
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import { buildRequestItemsFromShortages } from '../purchasing/purchasing-helpers.js';

export async function renderShortageRequestSection(context) {
  const position = context.sessionStore.getState().profile.positionCode;
  const result = await context.dataService.list('v_material_shortages', {
    filters: [['shortage_quantity', 'gt', 0]],
    order: [['earliest_needed_by', true]],
  });
  const shortages = result.data ?? [];
  const writable = canWrite(position, 'purchase_requests');
  const section = element('section', { className: 'card' }, [
    element('h2', {
      className: 'card-section-title',
      text: 'สารที่ขาด (ยังไม่ได้สั่งซื้อ/ขอซื้อ)',
    }),
    element('div', {
      className: 'callout tone-gold',
      text: 'ยังไม่หักสต็อกในคลัง (เปิดเฟส 2) — ตรวจคลังก่อนขอซื้อ',
    }),
  ]);
  if (shortages.length === 0) {
    section.append(
      element('div', {
        className: 'card-subtitle',
        text: result.ok ? 'ไม่มีสารที่ขาด' : result.errorMessage,
      })
    );
    return section;
  }
  const rows = shortages.map((shortage) => {
    const checkbox = element('input', {
      attributes: { type: 'checkbox', 'aria-label': `เลือก ${shortage.material_code}` },
    });
    checkbox.checked = true;
    const quantityInput = element('input', {
      attributes: {
        type: 'number',
        inputmode: 'decimal',
        step: 'any',
        min: '0',
        'aria-label': `จำนวนขอซื้อ ${shortage.material_code}`,
      },
    });
    quantityInput.value = String(Number(shortage.shortage_quantity));
    const line = element(
      'div',
      {
        className: 'formula-row',
        style: {
          'grid-template-columns': writable ? '44px minmax(0, 1fr) 110px' : 'minmax(0, 1fr)',
        },
      },
      [
        writable ? element('label', { className: 'checkbox-target' }, [checkbox]) : null,
        element('div', { className: 'list-item-main' }, [
          element('span', {
            className: 'list-item-title',
            text: `${shortage.material_code} · ขาด ${formatNumber(shortage.shortage_quantity, 4)} ${shortage.stock_unit}`,
          }),
          element('span', {
            className: 'list-item-meta',
            text: [
              `กันไว้ ${formatNumber(shortage.total_committed_quantity, 4)}`,
              `สั่งแล้ว ${formatNumber(shortage.on_order_quantity, 4)}`,
              `ขอแล้ว ${formatNumber(shortage.requested_quantity, 4)}`,
              shortage.earliest_needed_by
                ? `ใช้ ${formatThaiShortDate(shortage.earliest_needed_by)}`
                : null,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
        ]),
        writable ? quantityInput : null,
      ]
    );
    section.append(line);
    return { shortage, checkbox, quantityInput };
  });
  if (!writable) return section;

  const message = createMessage();
  const button = element('button', {
    className: 'button is-accent',
    text: 'สร้างใบขอซื้อจากที่เลือก',
    attributes: { type: 'button' },
  });
  button.addEventListener('click', async () => {
    message.clear();
    const items = buildRequestItemsFromShortages(
      rows.map((row) => ({
        materialId: row.shortage.material_id,
        selected: row.checkbox.checked,
        quantity: row.quantityInput.value,
      }))
    );
    if (items.length === 0) return message.showError('เลือกสารอย่างน้อย 1 รายการ (จำนวน > 0)');
    // วันที่ต้องการของ = วันที่ต้องใช้เร็วสุดของสารที่เลือก
    const neededDates = rows
      .filter((row) => row.checkbox.checked && row.shortage.earliest_needed_by)
      .map((row) => row.shortage.earliest_needed_by)
      .sort();
    setBusy(button, true);
    const created = await context.dataService.rpc('create_purchase_request', {
      items,
      needed_by: neededDates[0] ?? null,
      source: 'reservation_shortage',
    });
    setBusy(button, false);
    if (!created.ok) return message.showError(created.errorMessage);
    window.location.hash = `#/purchasing/requests/${created.data.id}`;
  });
  section.append(button, message.element);
  return section;
}
