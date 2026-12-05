/**
 * ช่องถ่ายรูป/เลือกรูป (มือถือเปิดกล้องหลังทันที) + รูปย่อพรีวิว + ลบรูปที่ถ่ายผิด
 * ใช้: const photos = createPhotoInput({ label: 'รูปถุง/ป้าย Lot', required: true })
 *      container.append(photos.element) · ตอนบันทึก: photos.getFiles() → uploadPhotos(...)
 * ปุ่มสูง ≥44px (CLAUDE.md ข้อ 6)
 */
import { element } from './dom.js';

export function createPhotoInput({ label = 'รูปถ่าย', required = false, multiple = true } = {}) {
  let files = [];
  const input = element('input', {
    attributes: {
      type: 'file',
      accept: 'image/*',
      capture: 'environment',
      hidden: true,
      ...(multiple ? { multiple: true } : {}),
    },
  });
  const previews = element('div', { className: 'photo-previews' });
  const countText = element('span', { className: 'muted' });
  const button = element('button', {
    className: 'button is-compact',
    text: '📷 ถ่าย/เลือกรูป',
    attributes: { type: 'button' },
    on: { click: () => input.click() },
  });
  const render = () => {
    previews.replaceChildren(
      ...files.map((file, index) => {
        const url = URL.createObjectURL(file);
        return element('div', { className: 'photo-preview' }, [
          element('img', { attributes: { src: url, alt: `รูปที่ ${index + 1}` } }),
          element('button', {
            className: 'photo-remove',
            text: '✕',
            attributes: { type: 'button', 'aria-label': `ลบรูปที่ ${index + 1}` },
            on: {
              click: () => {
                files = files.filter((_, fileIndex) => fileIndex !== index);
                render();
              },
            },
          }),
        ]);
      })
    );
    countText.textContent = files.length
      ? `${files.length} รูป`
      : required
        ? 'ยังไม่มีรูป (บังคับ)'
        : '';
  };
  input.addEventListener('change', () => {
    files = multiple ? [...files, ...input.files] : [...input.files].slice(0, 1);
    input.value = '';
    render();
  });
  render();
  return {
    element: element('div', { className: 'field' }, [
      element('span', { className: 'field-label', text: required ? `${label} *` : label }),
      element(
        'div',
        { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '10px' } },
        [button, countText]
      ),
      previews,
      input,
    ]),
    getFiles: () => files,
    clear: () => {
      files = [];
      render();
    },
  };
}

/** แสดงรูปที่บันทึกแล้ว (ลิงก์ชั่วคราวจาก loadAttachmentUrls) แตะเพื่อเปิดเต็ม */
export function photoGallery(photos) {
  if (!photos.length) return null;
  return element(
    'div',
    { className: 'photo-previews' },
    photos.map((photo) =>
      element(
        'a',
        {
          className: 'photo-preview',
          attributes: { href: photo.url, target: '_blank', rel: 'noopener' },
        },
        [
          element('img', {
            attributes: { src: photo.url, alt: photo.caption ?? 'รูปแนบ', loading: 'lazy' },
          }),
        ]
      )
    )
  );
}
