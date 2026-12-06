/**
 * รูปแนบ — ย่อรูปในเครื่อง → อัปโหลดเข้า Storage → ได้ path ส่งให้ฟังก์ชันฐานข้อมูลบันทึกในตาราง attachments
 * กติกาสำคัญ (Blueprint 11.2):
 *  - รูปที่อาจเห็นชื่อสารจริง (ถุง ใบส่งของ COA ผล QC วัตถุดิบ) ต้องอยู่ restricted/ → ผลิต/แพ็ค/ผู้ช่วย/วางแผนเปิดไม่ได้
 *  - รูป FG (ลัง ป้าย FG) อยู่ general/ ทุกตำแหน่งเห็น
 *  - ย่อรูปด้านยาวสุด 1600px JPEG คุณภาพ 0.8 (รูปมือถือ ~4MB → ~300KB) ประหยัดเน็ตหน้างาน
 * ตัวอย่าง path: restricted/lot/2026-11/1f0c2b9e-….jpg
 */
export const ATTACHMENT_BUCKET = 'erp-attachments';
const MAX_DIMENSION = 1600;

/** path ของไฟล์ใหม่ ตัวอย่าง: buildAttachmentPath('lot', true, new Date('2026-11-27')) → 'restricted/lot/2026-11/<uuid>.jpg' */
export function buildAttachmentPath(
  entityType,
  restricted,
  date = new Date(),
  id = crypto.randomUUID(),
  extension = 'jpg'
) {
  const month = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}`;
  return `${restricted ? 'restricted' : 'general'}/${entityType}/${month}/${id}.${extension}`;
}

/** ย่อรูป → Blob JPEG (ถ้าย่อไม่ได้ เช่นเบราว์เซอร์เก่า ส่งไฟล์เดิม) */
export async function compressImage(file) {
  try {
    const bitmap = await createImageBitmap(file);
    const scale = Math.min(1, MAX_DIMENSION / Math.max(bitmap.width, bitmap.height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(bitmap.width * scale);
    canvas.height = Math.round(bitmap.height * scale);
    canvas.getContext('2d').drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    return await new Promise((resolve) =>
      canvas.toBlob((blob) => resolve(blob ?? file), 'image/jpeg', 0.8)
    );
  } catch {
    return file;
  }
}

/**
 * อัปโหลดหลายรูป คืน { ok, paths, errorMessage }
 * @param {object} dataService
 * @param {File[]} files
 * @param {{ entityType: string, restricted: boolean }} options
 */
export async function uploadPhotos(dataService, files, { entityType, restricted }) {
  const paths = [];
  for (const file of files) {
    const keepAlpha = entityType === 'company' && ['image/png', 'image/webp'].includes(file.type);
    const extension = keepAlpha ? (file.type === 'image/webp' ? 'webp' : 'png') : 'jpg';
    const path = buildAttachmentPath(entityType, restricted, undefined, undefined, extension);
    const result = keepAlpha
      ? await dataService.uploadFile(ATTACHMENT_BUCKET, path, file, file.type)
      : await dataService.uploadFile(ATTACHMENT_BUCKET, path, await compressImage(file));
    if (!result.ok)
      return { ok: false, paths, errorMessage: `อัปโหลดรูปไม่สำเร็จ: ${result.errorMessage}` };
    paths.push(path);
  }
  return { ok: true, paths, errorMessage: null };
}

/** รูปของเอกสาร → [{ url, caption }] (เฉพาะที่ตำแหน่งนี้มีสิทธิ์เห็น — RLS กรองให้) */
export async function loadAttachmentUrls(dataService, entityType, entityIds) {
  if (!entityIds.length) return [];
  const rows = await dataService.list('attachments', {
    filters: [
      ['entity_type', 'eq', entityType],
      ['entity_id', 'in', `(${entityIds.join(',')})`],
    ],
    order: [['created_at', true]],
  });
  const paths = (rows.data ?? []).map((row) => row.storage_path);
  if (!paths.length) return [];
  const signed = await dataService.signedUrls(ATTACHMENT_BUCKET, paths);
  const urlByPath = Object.fromEntries(
    (signed.data ?? []).map((item) => [item.path, item.signedUrl])
  );
  return (rows.data ?? [])
    .map((row) => ({
      url: urlByPath[row.storage_path],
      caption: row.caption,
      entityId: row.entity_id,
    }))
    .filter((item) => item.url);
}
