import {
  documentHeader,
  loadCompanyProfile,
  signatureRow,
} from '../../shared/ui/document-header.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatDocumentDate } from '../../shared/utils/thai-format.js';

export async function renderSalesOrderPage(container, { id }, context) {
  const { dataService, sessionStore } = context;
  const backHref = `#/customer-pos/${id}/view`;
  const [followupResult, poResult, company] = await Promise.all([
    dataService.list('sales_document_followups', {
      filters: [['customer_po_id', 'eq', id]],
      limit: 1,
    }),
    dataService.getById('customer_purchase_orders', id),
    loadCompanyProfile(dataService),
  ]);
  const followup = followupResult.data?.[0];
  const po = poResult.data;
  const state = sessionStore.getState();
  const user = state.session?.user?.id;
  const canManage =
    Boolean(user) &&
    ([po?.created_by, followup?.quotation_created_by].includes(user) ||
      (state.profile?.positionCode === 'sales' && followup?.assigned_sales_id === user) ||
      ['executive', 'chief_accountant', 'planner'].includes(state.profile?.positionCode));
  const snapshot = followup?.so_snapshot;
  if (!po || !snapshot || !canManage) {
    container.append(
      subHeader({ title: 'ใบสั่งขาย (SO)', backHref, search: false }),
      pageBody([emptyState('ไม่พบใบสั่งขาย หรือบัญชีนี้ไม่มีสิทธิ์เปิดเอกสาร')])
    );
    return;
  }
  const mode = new URLSearchParams(window.location.hash.split('?')[1]);
  const canEdit = !mode.has('view') && !followup.signed_so_path && po.status === 'open';
  const editing = canEdit && mode.has('edit');
  const viewHref = `#/customer-pos/${id}/so`;
  const field = (tag, label, value, attributes = {}) => {
    const control = element(tag, { attributes });
    control.value = value ?? '';
    return [
      control,
      element('label', { className: 'field' }, [
        element('span', { className: 'field-label', text: label }),
        control,
      ]),
    ];
  };
  const [address, addressField] = field('textarea', 'ที่อยู่ลูกค้า', snapshot.address, {
    maxlength: '2000',
  });
  const [delivery, deliveryField] = field(
    'input',
    'กำหนดส่ง',
    Object.hasOwn(snapshot, 'document_delivery') ? snapshot.document_delivery : snapshot.delivery,
    { type: 'date' }
  );
  const [note, noteField] = field('textarea', 'หมายเหตุ', snapshot.note, {
    maxlength: '3000',
  });
  const message = createMessage();
  const save = element('button', {
    className: 'button is-primary is-compact',
    text: 'บันทึก SO',
    attributes: { type: 'submit' },
  });
  const form = element(
    'form',
    { className: 'card form commercial-editor sales-edit-card so-edit-card' },
    [
      element('header', { className: 'sales-edit-identity' }, [
        element('span', { className: 'muted', text: 'ลูกค้า' }),
        element('strong', { text: snapshot.customer || '—' }),
      ]),
      element('div', { className: 'so-edit-reference' }, [
        element('div', { className: 'field' }, [
          element('span', { className: 'field-label', text: 'เลข PO ลูกค้า' }),
          element('strong', { text: snapshot.reference || '—' }),
        ]),
        deliveryField,
      ]),
      element('div', { className: 'so-edit-notes' }, [addressField, noteField]),
      message.element,
      element('div', { className: 'commercial-editor-actions' }, [
        element('a', {
          className: 'button is-compact',
          text: 'ยกเลิก',
          attributes: { href: viewHref },
        }),
        save,
      ]),
    ]
  );
  form.addEventListener('submit', async (event) => {
    event.preventDefault();
    setBusy(save, true);
    const result = await dataService.rpc('save_sales_order_presentation', {
      target_po: id,
      expected_version: snapshot.version ?? 0,
      customer_address: address.value,
      delivery_date: delivery.value || null,
      document_note: note.value,
    });
    setBusy(save, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (container.isConnected) window.location.hash = viewHref;
  });
  if (editing) {
    container.append(
      subHeader({
        title: 'แก้ไขใบสั่งขาย',
        eyebrow: snapshot.number,
        backHref: viewHref,
        search: false,
      }),
      pageBody([element('div', { className: 'sales-edit-workspace' }, [form])])
    );
    return;
  }
  const print = element('button', {
    className: 'button is-compact',
    text: 'พิมพ์ / บันทึก PDF',
    attributes: { type: 'button' },
    on: { click: () => window.print() },
  });
  const date = Object.hasOwn(snapshot, 'document_delivery')
    ? snapshot.document_delivery
    : snapshot.delivery;
  const line = (label, value) => element('p', { text: `${label} ${value || '—'}` });
  container.append(
    subHeader({
      title: snapshot.number,
      eyebrow: 'ใบสั่งขาย (SO)',
      backHref,
      search: false,
      actions: [print],
    }),
    pageBody([
      element('div', { className: 'sales-order-tools no-print' }, [
        statusChip(
          followup.signed_so_path ? 'ได้รับ SO ที่เซ็นแล้ว' : 'รอ SO ที่ลูกค้าเซ็น',
          'purple'
        ),
        canEdit
          ? element('a', {
              className: 'button is-compact',
              text: 'แก้ไขรายละเอียด SO',
              attributes: { href: `${viewHref}?edit=1` },
            })
          : null,
      ]),
      element('article', { className: 'a4-document quotation-paper' }, [
        documentHeader(company, 'ใบสั่งขาย / Sales Order', snapshot.number),
        element('div', { className: 'a4-meta' }, [
          line('ลูกค้า', snapshot.customer),
          snapshot.address ? line('ที่อยู่', snapshot.address) : null,
          line('อ้างอิงใบเสนอราคา', snapshot.quotation),
          line('เลข PO ลูกค้า', snapshot.reference),
          line('วันที่ออกเอกสาร', formatDocumentDate(snapshot.issued_on)),
          line('กำหนดส่ง', date ? formatDocumentDate(date) : null),
        ]),
        element('table', { className: 'a4-table' }, [
          element('thead', {}, [
            element(
              'tr',
              {},
              ['รหัสสินค้า', 'สินค้า', 'จำนวน', 'หน่วย'].map((text) =>
                element('th', { text, attributes: { scope: 'col' } })
              )
            ),
          ]),
          element(
            'tbody',
            {},
            (snapshot.items ?? []).map((item) =>
              element(
                'tr',
                {},
                [item.code, item.name, item.quantity, item.unit].map((text) =>
                  element('td', { text })
                )
              )
            )
          ),
        ]),
        snapshot.note
          ? element('p', { className: 'commercial-multiline', text: `หมายเหตุ ${snapshot.note}` })
          : null,
        signatureRow(['ผู้จัดทำ / วันที่', 'ลูกค้ายืนยัน / วันที่']),
      ]),
    ])
  );
}
