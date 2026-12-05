/**
 * แท็กเอกสาร (เฟส 4) — ชิปแท็ก + เพิ่ม/ลบ บนหน้ารายละเอียดเอกสาร/Lot
 * ตารางที่ใช้: document_tags (ฐานข้อมูลตรวจว่าเห็นเอกสารนี้ได้ก่อนติด/อ่านแท็ก)
 * กติกาสำคัญ: แท็กตั้งเองได้ ≤ 30 ตัวอักษร ไม่มี # หรือ , · กดแท็ก → หน้าค้นหา #แท็ก (เอกสารทั้งหมดที่ติดแท็กนี้)
 *             ลบได้: คนติดแท็กเอง หรือผู้บริหาร
 */
import { element } from './dom.js';
import { setBusy } from './form-helpers.js';

/** ทำแท็กให้สะอาด · ตัวอย่าง: '  #ด่วน  มาก ' → 'ด่วน มาก' · ผิดกติกา → null */
export function normalizeTag(value) {
  const tag = String(value ?? '')
    .replace(/[#,]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  return tag && [...tag].length <= 30 ? tag : null;
}

/**
 * @param {{ dataService: object, entityType: string, entityId: string, profile: { id: string, positionCode: string } }} options
 */
export function createTagEditor({ dataService, entityType, entityId, profile }) {
  const chips = element('div', { className: 'chip-choices' });
  const status = element('div', { className: 'muted', style: { 'font-size': '13px' } });
  const input = element('input', {
    attributes: {
      type: 'text',
      maxlength: '30',
      'aria-label': 'แท็กใหม่',
      placeholder: 'เพิ่มแท็ก เช่น ด่วน, รอ COA',
    },
  });
  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ แท็ก',
    attributes: { type: 'button' },
  });
  const render = (tags) => {
    chips.replaceChildren(
      ...tags.map((row) => {
        const removable = row.created_by === profile.id || profile.positionCode === 'executive';
        const link = element('a', {
          className: 'chip-choice',
          text: `#${row.tag}`,
          attributes: { href: `#/search/${encodeURIComponent(`#${row.tag}`)}` },
        });
        if (!removable) return link;
        const remove = element('button', {
          className: 'chip-choice',
          text: '✕',
          attributes: { type: 'button', 'aria-label': `ลบแท็ก ${row.tag}` },
        });
        remove.addEventListener('click', async () => {
          const result = await dataService.remove('document_tags', row.id);
          if (!result.ok) return (status.textContent = result.errorMessage);
          load();
        });
        return element('span', { style: { display: 'inline-flex', gap: '2px' } }, [link, remove]);
      })
    );
  };
  const load = async () => {
    const result = await dataService.list('document_tags', {
      filters: [
        ['entity_type', 'eq', entityType],
        ['entity_id', 'eq', entityId],
      ],
      order: [['created_at', true]],
    });
    status.textContent = result.ok ? '' : result.errorMessage;
    render(result.data ?? []);
  };
  const add = async () => {
    const tag = normalizeTag(input.value);
    if (!tag) return (status.textContent = 'แท็กต้องมี 1-30 ตัวอักษร');
    setBusy(addButton, true, '…');
    const result = await dataService.insert('document_tags', {
      entity_type: entityType,
      entity_id: entityId,
      tag,
    });
    setBusy(addButton, false);
    if (!result.ok)
      return (status.textContent = /duplicate|ซ้ำ/i.test(result.errorMessage)
        ? 'มีแท็กนี้แล้ว'
        : result.errorMessage);
    input.value = '';
    load();
  };
  addButton.addEventListener('click', add);
  input.addEventListener('keydown', (event) => {
    if (event.key === 'Enter') add();
  });
  load();
  return element('section', { className: 'card no-print', style: { gap: '6px' } }, [
    element('div', { className: 'card-section-title', text: 'แท็ก' }),
    chips,
    element('div', { className: 'card-row', style: { gap: '8px' } }, [input, addButton]),
    status,
  ]);
}
