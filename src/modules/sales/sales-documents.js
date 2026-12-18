import { element } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';

const bucket = 'sales-documents';
const extensions = { 'application/pdf': 'pdf', 'image/jpeg': 'jpg', 'image/png': 'png' };

export function salesDocumentUpload({ context, targetId, kind, label, reload }) {
  const input = element('input', {
    attributes: { type: 'file', accept: Object.keys(extensions).join(','), required: true },
  });
  const reference =
    kind === 'po' ? element('input', { attributes: { type: 'text', maxlength: '160' } }) : null;
  const message = createMessage();
  const save = element('button', {
    className: 'button is-primary is-compact',
    text: label,
    attributes: { type: 'submit' },
  });
  const form = element('form', { className: 'form sales-document-upload' }, [
    reference
      ? element('label', { className: 'field' }, ['เลข PO ที่ลูกค้าระบุ (ถ้ามี)', reference])
      : null,
    element('label', { className: 'field' }, ['ไฟล์ PDF, JPG หรือ PNG ขนาดไม่เกิน 10 MB', input]),
    message.element,
    save,
  ]);
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    const file = input.files?.[0];
    const extension = file && extensions[file.type];
    if (!extension || file.size === 0 || file.size > 10485760) {
      return message.showError('กรุณาเลือกไฟล์ PDF, JPG หรือ PNG ขนาดไม่เกิน 10 MB');
    }
    const userId = context.sessionStore.getState().session.user.id;
    const path = `${userId}/${kind}/${targetId}/${crypto.randomUUID()}.${extension}`;
    setBusy(save, true);
    message.clear();
    try {
      const { dataService } = context;
      const upload = await dataService.uploadFile(bucket, path, file, file.type);
      if (!upload.ok) return message.showError(upload.errorMessage);
      const saved = await dataService.rpc('record_sales_document', {
        target_id: targetId,
        kind,
        file_path: path,
        po_reference: reference?.value ?? null,
      });
      if (!saved.ok) return message.showError(saved.errorMessage);
      reload();
    } finally {
      setBusy(save, false);
    }
  });
  return form;
}

export function salesFileLink(context, path, label) {
  const message = createMessage();
  const button = element('button', {
    className: 'button is-compact',
    text: label,
    attributes: { type: 'button' },
    on: {
      click: async () => {
        setBusy(button, true);
        try {
          const result = await context.dataService.signedUrls(bucket, [path], 300);
          const url = result.data?.[0]?.signedUrl;
          if (!url) return message.showError('เปิดไฟล์ไม่ได้ กรุณาตรวจสิทธิ์หรือโหลดใหม่');
          const link = element('a', {
            text: label,
            attributes: { href: url, target: '_blank', rel: 'noopener' },
          });
          button.replaceWith(link);
          link.click();
        } finally {
          setBusy(button, false);
        }
      },
    },
  });
  return element('div', { className: 'sales-file-link' }, [button, message.element]);
}

export function customerPoDocumentStatus(followup) {
  if (!followup) return null;
  if (!followup.customer_po_path) return { label: 'รอ PO ลูกค้า', tone: 'gold' };
  if (!followup.signed_so_path) return { label: 'รอ SO ที่ลูกค้าเซ็น', tone: 'purple' };
  return { label: 'ได้รับ SO ที่ลูกค้าเซ็นแล้ว', tone: 'teal' };
}

export function downloadSalesOrder(snapshot) {
  const documentBody = element('main', {}, [
    element('h1', { text: 'ใบสั่งขาย (Sales Order)' }),
    element('p', { text: `เลขที่ ${snapshot.number} · วันที่ ${snapshot.issued_on}` }),
    element('p', { text: `ลูกค้า ${snapshot.customer}` }),
    element('p', {
      text: `ใบเสนอราคา ${snapshot.quotation} · PO ลูกค้า ${snapshot.reference ?? '—'}`,
    }),
    element('p', { text: `กำหนดส่ง ${snapshot.delivery ?? '—'}` }),
    element('table', {}, [
      element('thead', {}, [
        element(
          'tr',
          {},
          ['รหัสสินค้า', 'สินค้า', 'จำนวน', 'หน่วย'].map((text) => element('th', { text }))
        ),
      ]),
      element(
        'tbody',
        {},
        snapshot.items.map((item) =>
          element(
            'tr',
            {},
            [item.code, item.name, item.quantity, item.unit].map((text) => element('td', { text }))
          )
        )
      ),
    ]),
    element('p', {
      text: 'ผู้ยืนยันคำสั่งซื้อ ....................................... วันที่ ........................',
    }),
  ]);
  const style =
    '<style>body{font:16px system-ui;margin:2.5rem}table{border-collapse:collapse;width:100%}th,td{border:1px solid #ccc;padding:.6rem;text-align:left}main>p:last-child{margin-top:3rem}</style>';
  const file = new Blob(
    [
      `<!doctype html><html lang="th"><meta charset="utf-8"><title>Sales Order</title>${style}${documentBody.outerHTML}</html>`,
    ],
    { type: 'text/html' }
  );
  const url = URL.createObjectURL(file);
  element('a', { attributes: { href: url, download: `${snapshot.number}.html` } }).click();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}
