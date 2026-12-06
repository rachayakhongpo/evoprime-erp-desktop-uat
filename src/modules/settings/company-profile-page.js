/**
 * ข้อมูลบริษัท (หัวเอกสาร A4 ใบส่งของ/ใบวางบิล)
 * route: #/settings/company
 * ตารางที่ใช้: company_profile (1 แถว · แก้ได้เฉพาะผู้บริหาร — RLS) · โลโก้เก็บ Storage general/company/...
 */
import { uploadPhotos } from '../../shared/api/attachments.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { loadCompanyProfile } from '../../shared/ui/document-header.js';
import { element } from '../../shared/ui/dom.js';
import {
  createFormField,
  createMessage,
  readFormValues,
  setBusy,
  validateFieldValues,
} from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { createPhotoInput } from '../../shared/ui/photo-input.js';

const FIELDS = [
  { name: 'name', label: 'ชื่อบริษัท', required: true },
  { name: 'address', label: 'ที่อยู่', type: 'textarea' },
  { name: 'tax_id', label: 'เลขประจำตัวผู้เสียภาษี (13 หลัก)' },
  { name: 'phone', label: 'โทรศัพท์' },
  { name: 'email', label: 'อีเมล', type: 'email' },
];

export async function renderCompanyProfilePage(container, _params, context) {
  const { dataService } = context;
  const writable = canWrite(
    context.sessionStore.getState().profile.positionCode,
    'company_profile'
  );
  const company = await loadCompanyProfile(dataService);
  const form = element(
    'form',
    { className: 'form' },
    FIELDS.map((field) => createFormField({ ...field, readOnly: !writable }, company[field.name]))
  );
  const logo = createPhotoInput({ label: 'โลโก้ (เปลี่ยนใหม่)', multiple: false });
  const message = createMessage();
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึก',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    const values = readFormValues(form, FIELDS);
    const error = validateFieldValues(FIELDS, values);
    if (error) return message.showError(error);
    setBusy(saveButton, true);
    const files = logo.getFiles();
    if (files.length) {
      const uploaded = await uploadPhotos(dataService, files, {
        entityType: 'company',
        restricted: false,
      });
      if (!uploaded.ok) {
        setBusy(saveButton, false);
        return message.showError(uploaded.errorMessage);
      }
      values.logo_path = uploaded.paths[0];
    }
    const saved = await dataService.update('company_profile', company.id, values);
    setBusy(saveButton, false);
    if (!saved.ok) return message.showError(saved.errorMessage);
    message.showSuccess('บันทึกแล้ว');
  });
  container.append(
    subHeader({ title: 'ข้อมูลบริษัท', eyebrow: 'ตั้งค่า · หัวเอกสาร A4', backHref: '#/settings' }),
    pageBody([
      element('section', { className: 'card' }, [
        company.logoUrl
          ? element('img', {
              className: 'a4-logo',
              attributes: { src: company.logoUrl, alt: 'โลโก้ปัจจุบัน' },
            })
          : element('div', { className: 'muted', text: 'ยังไม่มีโลโก้' }),
        form,
        writable ? logo.element : null,
      ]),
      writable ? null : element('div', { className: 'muted', text: 'แก้ได้เฉพาะผู้บริหาร' }),
      message.element,
    ]),
    writable ? element('div', { className: 'action-bar' }, [saveButton]) : ''
  );
}
