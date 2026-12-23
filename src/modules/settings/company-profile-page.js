import { showSaveConfirmation } from '../../shared/ui/save-confirmation.js';
import { makeBlackLogoBackgroundTransparent } from '../../shared/ui/logo-transparency.js';
import { ATTACHMENT_BUCKET, uploadPhotos } from '../../shared/api/attachments.js';
import { canWrite } from '../../shared/constants/write-permissions.js';
import { documentHeader } from '../../shared/ui/document-header.js';
import { element, emptyState } from '../../shared/ui/dom.js';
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
  { name: 'name', label: 'ชื่อบริษัท' },
  { name: 'tax_id', label: 'เลขประจำตัวผู้เสียภาษี', hint: '13 หลัก หากระบุ' },
  { name: 'phone', label: 'โทรศัพท์', type: 'tel' },
  { name: 'email', label: 'อีเมล', type: 'email' },
  { name: 'address', label: 'ที่อยู่', type: 'textarea' },
];

export async function renderCompanyProfilePage(container, _params, context) {
  const { dataService } = context;
  const writable = canWrite(
    context.sessionStore.getState().profile.positionCode,
    'company_profile'
  );
  const result = await dataService.list('company_profile', {
    filters: [['singleton', 'eq', true]],
    limit: 1,
  });
  const company = result.data?.[0];
  const header = subHeader({ title: 'ข้อมูลบริษัท', eyebrow: 'หัวเอกสาร', search: false });
  if (!result.ok || !company?.id) {
    container.append(
      header,
      pageBody([
        emptyState(
          result.errorMessage ?? 'ไม่พบรายการตั้งค่าบริษัท กรุณาให้ผู้ดูแลตรวจสอบฐานข้อมูล'
        ),
      ])
    );
    return;
  }

  async function getLogoUrl(path) {
    if (!path) return null;
    const signed = await dataService.signedUrls(ATTACHMENT_BUCKET, [path]);
    return signed.data?.[0]?.signedUrl ?? null;
  }

  let logoPath = company.logo_path;
  let logoUrl = await getLogoUrl(logoPath);
  const fields = FIELDS.map((field) =>
    createFormField({ ...field, readOnly: !writable }, company[field.name])
  );
  const form = element('form', { className: 'form' }, [
    element('div', { className: 'field-grid' }, fields.slice(0, -1)),
    fields.at(-1),
  ]);
  const logo = writable
    ? createPhotoInput({ label: 'อัปโหลดโลโก้ (PNG หรือ WebP พื้นโปร่งใส)', multiple: false })
    : null;
  const showLogo = element('input', {
    attributes: { type: 'checkbox', disabled: !writable },
  });
  showLogo.checked = Boolean(logoPath);
  const removeBlack = element('input', { attributes: { type: 'checkbox' } });
  const cleanupOption = element('label', { className: 'field-check' }, [
    removeBlack,
    'ทำพื้นสีดำที่ติดขอบภาพให้โปร่งใส',
  ]);
  const logoSetting = element('label', { className: 'card-row' }, ['แสดงโลโก้บนเอกสาร', showLogo]);
  logoSetting.hidden = !logoPath;
  const preview = element('div', { className: 'company-profile-preview' });
  const message = createMessage();
  const save = element('button', {
    className: 'button is-primary',
    text: 'บันทึกข้อมูลบริษัท',
    attributes: { type: 'submit' },
  });
  const renderPreview = () => {
    preview.replaceChildren(
      documentHeader(
        {
          ...readFormValues(form, FIELDS),
          logoUrl: showLogo.checked ? logoUrl : null,
        },
        'ใบส่งสินค้า',
        ''
      )
    );
  };
  form.addEventListener('input', renderPreview);
  showLogo.addEventListener('change', renderPreview);
  if (writable) {
    form.append(logo.element, cleanupOption, logoSetting, message.element, save);
    form.addEventListener('submit', async (event) => {
      event.preventDefault();
      message.clear();
      const values = readFormValues(form, FIELDS);
      const error = validateFieldValues(FIELDS, values);
      if (error) return message.showError(error);
      // Existing databases require a non-null name. An empty string displays as blank on documents.
      values.name ??= '';
      values.logo_path = showLogo.checked ? logoPath : null;
      let files = logo.getFiles();
      setBusy(save, true);
      try {
        if (removeBlack.checked) {
          try {
            let source = files[0];
            if (!source && logoUrl) {
              const response = await fetch(logoUrl);
              if (response.ok) source = await response.blob();
            }
            if (!source) return message.showError('เลือกไฟล์โลโก้ก่อนตัดพื้นสีดำ');
            files = [await makeBlackLogoBackgroundTransparent(source)];
          } catch {
            return message.showError('ทำพื้นโลโก้ให้โปร่งใสไม่ได้ กรุณาอัปโหลด PNG พื้นโปร่งใส');
          }
        }
        if (files.length) {
          const uploaded = await uploadPhotos(dataService, files, {
            entityType: 'company',
            restricted: false,
          });
          if (!uploaded.ok) return message.showError(uploaded.errorMessage);
          values.logo_path = uploaded.paths[0];
        }
        const saved = await dataService.update('company_profile', company.id, values);
        if (!saved.ok || !saved.data) {
          return message.showError(
            saved.errorMessage ?? 'บันทึกไม่ได้ กรุณาตรวจสอบสิทธิ์แก้ไขข้อมูลบริษัท'
          );
        }
        logoPath = saved.data.logo_path;
        logoUrl = await getLogoUrl(logoPath);
        showLogo.checked = Boolean(logoPath);
        logoSetting.hidden = !logoPath;
        removeBlack.checked = false;
        logo.clear();
        renderPreview();
        if (container.isConnected)
          showSaveConfirmation(container, 'บันทึกข้อมูลบริษัทแล้ว', () => save.focus());
      } finally {
        setBusy(save, false);
      }
    });
  }
  renderPreview();
  container.append(
    header,
    pageBody([
      element('div', { className: 'company-profile-layout' }, [
        element('section', { className: 'card company-profile-panel' }, [
          element('h2', { className: 'card-section-title', text: 'ข้อมูลที่แสดงบนเอกสาร' }),
          element('p', { className: 'muted', text: 'เว้นช่องที่ไม่ต้องการแสดงได้' }),
          form,
        ]),
        element('section', { className: 'card company-profile-panel' }, [
          element('h2', { className: 'card-section-title', text: 'ตัวอย่างหัวเอกสาร' }),
          preview,
          element('p', {
            className: 'muted',
            text: 'ใช้กับใบเสนอราคา ใบส่งสินค้า ใบแจ้งหนี้ ใบวางบิล ใบเสร็จ และเอกสารย้อนรอย Lot',
          }),
        ]),
      ]),
    ])
  );
}
