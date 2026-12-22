/**
 * ช่องเลือกไฟล์ภาพ
 * ใช้: const photos = createPhotoInput({ label: 'รูปถุง/ป้าย Lot', required: true })
 *      container.append(photos.element) · ตอนบันทึก: photos.getFiles() → uploadPhotos(...)
 * ปุ่มสูง ≥44px (CLAUDE.md ข้อ 6)
 */
import { element } from './dom.js';
import { createFileChooser } from './file-chooser.js';

export function createPhotoInput({
  label = 'รูปถ่าย',
  required = false,
  multiple = true,
  showSelection = false,
} = {}) {
  let files = [];
  const chooser = createFileChooser({
    label: required ? `${label} (บังคับ)` : label,
    accept: 'image/*',
    multiple,
  });
  const names = element('div', {
    className: 'muted',
    attributes: { role: 'status', hidden: true },
  });
  chooser.input.addEventListener('change', () => {
    const selected = Array.from(chooser.input.files ?? []);
    files = multiple ? [...files, ...selected] : selected.slice(0, 1);
    chooser.input.value = '';
    chooser.displaySelection(files);
    names.hidden = !files.length;
    names.textContent = files.length
      ? `เลือกแล้ว ${files.length} รูป · ${files.map(({ name }) => name).join(', ')}`
      : '';
  });
  return {
    element: element('div', { className: 'file-chooser-field' }, [
      element('span', { className: 'field-label', text: required ? `${label} *` : label }),
      chooser.element,
      showSelection ? names : null,
    ]),
    getFiles: () => files,
    clear: () => {
      files = [];
      chooser.input.value = '';
      chooser.displaySelection([]);
      names.hidden = true;
      names.textContent = '';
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
