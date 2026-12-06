/**
 * ทำ/แก้ใบเสนอราคา (ร่าง) — ผู้บริหาร/การเงิน
 * route: #/quotations/new · #/quotations/:id/edit
 * ทำอะไร: เลือกลูกค้า → รายการ SKU × จำนวน × หน่วย × ราคาต่อซอง (เติมราคาตกลงให้) → ยอดรวม + VAT
 *         ราคาต่ำกว่าราคาตกลง/ยังไม่มีราคาตกลง = ป้ายเตือน (ตอนส่งต้องให้ผู้บริหารอนุมัติ)
 * ตารางที่ใช้: customers · skus · sku_packaging_levels · quotation_sku_prices() · quotation_item_lines() · save_quotation()
 * ชุด 26 (คำตอบข้อ 1): วางแผนกรอกจำนวน/หน่วย/กำหนดส่งอย่างเดียว — ไม่เห็นราคา/VAT/เงื่อนไขชำระ
 *   → การเงิน/ผู้บริหารเปิดร่างมาใส่ราคาแล้วส่ง (ฐานข้อมูลไม่ส่งราคาให้วางแผน และไม่รับราคาที่วางแผนส่งมา)
 */
import { canSeeQuotationPrices } from './quotation-helpers.js';
import { element, emptyState } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { baseUnitsPerLevel } from '../../shared/utils/packaging-units.js';
import { formatMoney, formatNumber } from '../../shared/utils/thai-format.js';
import { loadSkuOptions } from '../customers/customer-po-item-rows.js';
import {
  checkPrice,
  defaultValidUntil,
  lineTotals,
  quotationTotals,
  readQuotationRows,
  salesDocumentKind,
} from './quotation-helpers.js';

const todayKey = () => new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);

function field(label, control, hint) {
  return element('label', { className: 'field' }, [
    element('span', { className: 'field-label', text: label }),
    control,
    hint ? element('span', { className: 'field-hint', text: hint }) : null,
  ]);
}

export async function renderQuotationFormPage(container, { id }, context) {
  const { dataService } = context;
  const showPrices = canSeeQuotationPrices(context.sessionStore.getState().profile.positionCode);
  const [customerResult, { skus, packagingBySku }, priceResult, existingResult, itemResult] =
    await Promise.all([
      dataService.list('customers', {
        filters: [['is_active', 'eq', true]],
        order: [['name', true]],
      }),
      loadSkuOptions(context),
      showPrices
        ? dataService.rpc('quotation_sku_prices')
        : Promise.resolve({ ok: true, data: [] }),
      id ? dataService.getById('v_quotations', id) : Promise.resolve({ ok: true, data: null }),
      id
        ? dataService.rpc('quotation_item_lines', { target_quotation_id: id })
        : Promise.resolve({ ok: true, data: [] }),
    ]);
  const existing = existingResult.data;
  if (
    id &&
    (!existing || existing.status !== 'draft' || existing.price_approval_status === 'pending')
  ) {
    container.append(
      subHeader({ title: 'แก้ใบเสนอราคา', backHref: id ? `#/quotations/${id}` : '#/quotations' }),
      pageBody([emptyState(existing ? 'แก้ได้เฉพาะฉบับร่างที่ไม่ได้รอพิจารณา' : 'ไม่พบใบเสนอราคา')])
    );
    return;
  }
  const agreedBySku = Object.fromEntries(
    (priceResult.data ?? []).map((row) => [row.sku_id, row.agreed_unit_price])
  );
  const message = createMessage();
  if (!priceResult.ok) message.showError(priceResult.errorMessage);

  // ---------- หัวใบ ----------
  const customerSelect = element('select', { attributes: { 'aria-label': 'ลูกค้า' } }, [
    element('option', { text: 'เลือกลูกค้า...', attributes: { value: '' } }),
    ...(customerResult.data ?? []).map((customer) =>
      element('option', {
        text: `${customer.contact_code ?? ''} ${customer.name}`.trim(),
        attributes: { value: customer.id },
      })
    ),
  ]);
  customerSelect.value = existing?.customer_id ?? '';
  const input = (type, value, attributes = {}) => {
    const node = element('input', { attributes: { type, ...attributes } });
    node.value = value ?? '';
    return node;
  };
  const documentKind = element('select', { attributes: { disabled: Boolean(id) } }, [
    element('option', { text: 'ใบเสนอราคา (QT)', attributes: { value: 'qt' } }),
    element('option', { text: 'Pro Forma Invoice (PI)', attributes: { value: 'pi' } }),
  ]);
  documentKind.value = salesDocumentKind(existing);
  const validUntil = input('date', existing?.valid_until ?? defaultValidUntil(todayKey()), {
    'aria-label': 'ยืนราคาถึง',
  });
  const deliveryDate = input('date', existing?.requested_delivery_date, {
    'aria-label': 'กำหนดส่ง',
  });
  const vatInput = input('number', existing?.vat_percent ?? 7, {
    min: '0',
    max: '30',
    step: 'any',
    inputmode: 'decimal',
    'aria-label': 'VAT %',
  });
  const termsInput = element('textarea', {
    attributes: {
      rows: '4',
      placeholder:
        'ตัวอย่าง: มัดจำ 30% เมื่อยืนยันคำสั่งซื้อ\nชำระส่วนที่เหลือภายใน 30 วันหลังส่งมอบ',
    },
  });
  termsInput.value = existing?.payment_terms ?? '';
  const notesInput = element('textarea', { attributes: { rows: '2', 'aria-label': 'หมายเหตุ' } });
  notesInput.value = existing?.notes ?? '';

  // ---------- รายการ ----------
  const rows = [];
  const rowList = element('div', { className: 'list' });
  const totalValues = ['ก่อน VAT', 'VAT', 'ยอดรวม (บาท)'].map((label) => ({
    label,
    value: element('dd', { text: '0.00' }),
  }));
  const approvalNotice = element('p', { className: 'callout tone-gold' });
  approvalNotice.hidden = true;
  const totalsLine = element('div', {}, [
    element(
      'dl',
      { className: 'sales-totals', attributes: { 'aria-live': 'polite' } },
      totalValues.map(({ label, value }) =>
        element('div', {}, [element('dt', { text: label }), value])
      )
    ),
    approvalNotice,
  ]);

  const skuOptionsFor = (customerId) => {
    // SKU ของลูกค้ารายนี้ขึ้นก่อน
    const sorted = [...skus].sort(
      (first, second) =>
        Number(second.customer_id === customerId) - Number(first.customer_id === customerId) ||
        first.code.localeCompare(second.code)
    );
    return [
      element('option', { text: 'เลือก SKU...', attributes: { value: '' } }),
      ...sorted.map((sku) =>
        element('option', {
          text: `${sku.code} · ${sku.name}${packagingBySku[sku.id] ? '' : ' (ยังไม่ตั้งหน่วยบรรจุ)'}`,
          attributes: { value: sku.id, disabled: !packagingBySku[sku.id] },
        })
      ),
    ];
  };

  const recompute = () => {
    if (!showPrices) return;
    const amounts = rows.map((row) => {
      const levels = packagingBySku[row.skuSelect.value];
      if (
        !levels ||
        !row.levelSelect.value ||
        !row.quantityInput.value ||
        row.priceInput.value === ''
      ) {
        row.info.textContent = '';
        row.warning.textContent = '';
        return 0;
      }
      const perLevel = baseUnitsPerLevel(levels, Number(row.levelSelect.value));
      const totals = lineTotals({
        quantity: row.quantityInput.value,
        baseUnitsPerLevel: perLevel,
        unitPrice: row.priceInput.value,
      });
      const unitName = levels.find(
        (level) => level.level === Number(row.levelSelect.value)
      )?.unitName;
      row.info.textContent = `= ${formatNumber(totals.baseUnits, 0)} ${levels[0].unitName} · ${formatMoney(totals.pricePerLevel)} บาท/${unitName} · ${formatMoney(totals.amount)} บาท`;
      const check = checkPrice(row.priceInput.value, agreedBySku[row.skuSelect.value]);
      row.warning.textContent = check.text ?? '';
      return totals.amount;
    });
    const totals = quotationTotals(amounts, vatInput.value || 0);
    const needsApproval = rows.some(
      (row) =>
        row.skuSelect.value &&
        row.priceInput.value !== '' &&
        checkPrice(row.priceInput.value, agreedBySku[row.skuSelect.value]).needsApproval
    );
    [totals.subtotal, totals.vat, totals.total].forEach((amount, index) => {
      totalValues[index].value.textContent = formatMoney(amount);
    });
    approvalNotice.hidden = !needsApproval;
    approvalNotice.textContent = needsApproval
      ? 'มีรายการที่ต้องให้ผู้บริหารอนุมัติราคาก่อนส่ง'
      : '';
  };

  const addRow = (item = {}) => {
    const skuSelect = element(
      'select',
      { attributes: { 'aria-label': 'SKU' } },
      skuOptionsFor(customerSelect.value)
    );
    skuSelect.value = item.sku_id ?? '';
    const quantityInput = input('number', item.quantity, {
      min: '1',
      step: '1',
      inputmode: 'numeric',
      'aria-label': 'จำนวน',
    });
    const levelSelect = element('select', { attributes: { 'aria-label': 'หน่วย' } });
    const priceInput = input('number', item.unit_price, {
      min: '0',
      step: 'any',
      inputmode: 'decimal',
      'aria-label': 'ราคา/ซอง',
      placeholder: 'บาท/ซอง',
    });
    const lineNotes = element('textarea', { attributes: { rows: '2' } });
    lineNotes.value = item.notes ?? '';
    const info = element('div', { className: 'card-subtitle' });
    const warning = element('div', {
      style: { color: 'var(--color-gold-dark)', 'font-size': '13px' },
    });
    const refreshLevels = () => {
      const levels = packagingBySku[skuSelect.value] ?? [];
      levelSelect.replaceChildren(
        ...[...levels]
          .reverse()
          .map((level) =>
            element('option', { text: level.unitName, attributes: { value: String(level.level) } })
          )
      );
    };
    refreshLevels();
    if (item.packaging_level) levelSelect.value = String(item.packaging_level);
    const row = { skuSelect, quantityInput, levelSelect, priceInput, lineNotes, info, warning };
    skuSelect.addEventListener('change', () => {
      refreshLevels();
      // เติมราคาตกลงต่อซองให้ (แก้ได้)
      const agreed = agreedBySku[skuSelect.value];
      priceInput.value = agreed === null || agreed === undefined ? '' : String(Number(agreed));
      recompute();
    });
    [quantityInput, levelSelect, priceInput].forEach((control) =>
      control.addEventListener('input', recompute)
    );
    const deliveryInput = input('date', item.requested_delivery_date, {
      'aria-label': 'กำหนดส่งรายการนี้',
    });
    row.deliveryInput = deliveryInput;
    const removeButton = element('button', {
      className: 'icon-button',
      text: '✕',
      attributes: { type: 'button', 'aria-label': 'ลบรายการ' },
    });
    const rowElement = element('div', { className: 'card sales-line' }, [
      field('SKU', skuSelect),
      element('div', { className: 'quotation-row-grid' }, [
        field('จำนวน', quantityInput),
        field('หน่วย', levelSelect),
        showPrices ? field('ราคา/ซอง (บาท)', priceInput) : null,
      ]),
      field('กำหนดส่งรายการนี้', deliveryInput),
      field('รายละเอียดที่เสนอ', lineNotes, 'เช่น ขนาดบรรจุ สเปก หรือขอบเขตงานของรายการนี้'),
      info,
      warning,
      removeButton,
    ]);
    removeButton.addEventListener('click', () => {
      rows.splice(rows.indexOf(row), 1);
      rowElement.remove();
      recompute();
    });
    rows.push(row);
    rowList.append(rowElement);
    recompute();
  };

  customerSelect.addEventListener('change', () => {
    rows.forEach((row) => {
      const current = row.skuSelect.value;
      row.skuSelect.replaceChildren(...skuOptionsFor(customerSelect.value));
      row.skuSelect.value = current;
    });
  });
  vatInput.addEventListener('input', recompute);
  (itemResult.data?.length ? itemResult.data : [{}]).forEach(addRow);

  const addButton = element('button', {
    className: 'button is-compact',
    text: '+ เพิ่มรายการ',
    attributes: { type: 'button' },
    on: { click: () => addRow() },
  });
  const saveButton = element('button', {
    className: 'button is-primary',
    text: 'บันทึกร่าง',
    attributes: { type: 'button' },
  });
  saveButton.addEventListener('click', async () => {
    message.clear();
    if (!customerSelect.value) return message.showError('เลือกลูกค้า');
    if (!validUntil.value) return message.showError('กรอกวันยืนราคา');
    const { items, errorMessage } = readQuotationRows(
      rows.map((row) => ({
        skuId: row.skuSelect.value,
        quantity: row.quantityInput.value,
        level: row.levelSelect.value,
        unitPrice: row.priceInput.value,
        deliveryDate: row.deliveryInput.value,
        notes: row.lineNotes.value,
      })),
      { withPrice: showPrices }
    );
    if (errorMessage) return message.showError(errorMessage);
    setBusy(saveButton, true);
    const result = await dataService.rpc('save_sales_document', {
      document_kind: documentKind.value,
      target_quotation_id: id ?? null,
      customer_id: customerSelect.value,
      valid_until: validUntil.value,
      items,
      requested_delivery_date: deliveryDate.value || null,
      vat_percent: Number(vatInput.value || 0),
      payment_terms: termsInput.value,
      notes: notesInput.value,
    });
    setBusy(saveButton, false);
    if (!result.ok) return message.showError(result.errorMessage);
    if (context.onEditSaved) return context.onEditSaved();
    window.location.hash = `#/quotations/${result.data.id}`;
  });

  container.append(
    subHeader({
      title: id ? `แก้ ${existing.document_number}` : 'ใบเสนอราคาใหม่',
      eyebrow: 'ใบเสนอราคา / PI',
      backHref: id ? `#/quotations/${id}` : '#/quotations',
    }),
    pageBody([
      element('div', { className: 'sales-editor' }, [
        element('div', { className: 'sales-editor-main' }, [
          element('section', { className: 'card form record-editor' }, [
            element('h2', { className: 'card-section-title', text: 'ข้อมูลเอกสาร' }),
            element('div', { className: 'field-grid' }, [
              field('ประเภทเอกสาร', documentKind),
              field('ลูกค้า', customerSelect),
              field('ยืนราคาถึง', validUntil),
              field('กำหนดส่ง', deliveryDate),
              showPrices ? field('VAT (%)', vatInput) : null,
            ]),
            showPrices ? field('เงื่อนไขการชำระเงิน', termsInput) : null,
            field('หมายเหตุ', notesInput),
          ]),
          element('section', { className: 'card record-editor' }, [
            element('div', { className: 'sales-line-heading' }, [
              element('h2', { className: 'card-section-title', text: 'รายการสินค้า' }),
              addButton,
            ]),
            rowList,
          ]),
        ]),
        element('aside', { className: 'card record-editor sales-summary' }, [
          element('h2', { className: 'card-section-title', text: 'สรุปเอกสาร' }),
          showPrices
            ? totalsLine
            : element('p', {
                className: 'muted',
                text: 'การเงินหรือผู้บริหารจะระบุราคาและเงื่อนไขก่อนส่งเอกสาร',
              }),
          message.element,
          element('div', { className: 'sales-summary-actions' }, [
            element('a', {
              className: 'button',
              text: 'ยกเลิก',
              attributes: { href: id ? `#/quotations/${id}` : '#/quotations' },
            }),
            saveButton,
          ]),
        ]),
      ]),
    ])
  );
}
