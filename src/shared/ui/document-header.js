/**
 * หัวเอกสาร A4 (ใบส่งของ ใบวางบิล) — ยกแบบจาก docHead ของระบบเดิม v1.11
 * ทำอะไร: โลโก้ + ชื่อบริษัท ที่อยู่ เลขผู้เสียภาษี โทร (จาก company_profile) + ชนิดเอกสาร + เลขที่
 * ตารางที่ใช้: company_profile (แก้ที่ ตั้งค่า → ข้อมูลบริษัท) · โลโก้อยู่ Storage (ลิงก์ชั่วคราว)
 */
import { ATTACHMENT_BUCKET } from '../api/attachments.js';
import { element } from './dom.js';

export async function loadCompanyProfile(dataService) {
  const result = await dataService.list('company_profile', {
    filters: [['singleton', 'eq', true]],
    limit: 1,
  });
  const company = result.data?.[0] ?? { name: 'Evoprime' };
  let logoUrl = null;
  if (company.logo_path) {
    const signed = await dataService.signedUrls(ATTACHMENT_BUCKET, [company.logo_path]);
    logoUrl = signed.data?.[0]?.signedUrl ?? null;
  }
  return { ...company, logoUrl };
}

/** ตัวอย่าง: documentHeader(company, 'ใบส่งสินค้า Delivery Note', 'DN-2026-0012') */
export function documentHeader(company, documentTypeText, documentNumber) {
  return element('div', { className: 'a4-head' }, [
    element('div', { className: 'a4-company' }, [
      company.logoUrl
        ? element('img', {
            className: 'a4-logo',
            attributes: { src: company.logoUrl, alt: 'โลโก้บริษัท' },
          })
        : null,
      element('div', { className: 'a4-company-details' }, [
        element('strong', { text: company.name }),
        company.address
          ? element('div', { className: 'a4-company-address', text: company.address })
          : null,
        company.tax_id
          ? element('div', { text: `เลขประจำตัวผู้เสียภาษี ${company.tax_id}` })
          : null,
        company.phone || company.email
          ? element('div', { className: 'a4-company-contact' }, [
              company.phone ? element('span', { text: `โทร ${company.phone}` }) : null,
              company.email ? element('span', { text: company.email }) : null,
            ])
          : null,
      ]),
    ]),
    element('div', { className: 'a4-doctype' }, [
      element('strong', { text: documentTypeText }),
      element('div', { text: documentNumber ?? '' }),
    ]),
  ]);
}

/** ช่องลายเซ็น 2 ช่อง · ตัวอย่าง: signatureRow(['ผู้ส่งสินค้า / วันที่', 'ผู้รับสินค้า / วันที่']) */
export function signatureRow(labels) {
  return element(
    'div',
    { className: 'a4-sign' },
    labels.map((label) =>
      element('div', { className: 'a4-sign-box' }, [
        element('div', { className: 'a4-sign-line' }),
        element('span', { text: label }),
      ])
    )
  );
}
