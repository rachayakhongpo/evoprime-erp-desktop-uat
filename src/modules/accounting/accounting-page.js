/**
 * บัญชีโรงงาน — ส่งออกให้ FlowAccount (เฟส 3.5 ชุด A · docs/flowaccount/README.md)
 * route: #/accounting (ผู้บริหาร + การเงิน)
 * ลำดับบนหน้า: ผู้ติดต่อใหม่ (ตรวจกติกา → ส่งออก .xlsx ตรงแม่แบบ) → ลูกค้าที่เป็น Supplier ด้วย (จับคู่)
 *              → ลิงก์ปิดเดือน (ชุด 15) → สินค้า (ส่งออก) → รายการขายรายเดือน (ชุด 15) → ค่าใช้จ่ายรายเดือน (ชุด 14)
 *              → ผู้ติดต่อที่แก้ไขหลังส่ง (รายงาน) → ประวัติการส่ง
 * ตารางที่ใช้: flowaccount_contact_rows() · flowaccount_product_rows() · link_supplier_to_customer()
 *              · record_flowaccount_export() · v_flowaccount_exports · customers · suppliers
 *              · v_expense_export_rows + record_expense_export() (ค่าใช้จ่าย)
 *              · v_sales_export_rows + record_sales_export_documents() (รายการขาย: ใบแจ้งหนี้ IV / ใบวางบิลเดิม)
 * กติกาสำคัญ:
 *  - ERP ไม่ออกเอกสารภาษี — ส่งไฟล์ให้สำนักงานบัญชีนำเข้า FlowAccount (Pro ไม่มี API)
 *  - ผู้ติดต่อ: ส่งเฉพาะรายใหม่ (FlowAccount ไม่อัปเดตรายเดิม) · มีแถวผิด = ห้ามส่ง (ทั้งไฟล์จะไม่เข้า) · ≤ 500 แถว/ไฟล์
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, statusChip } from '../../shared/ui/dom.js';
import { createMessage, setBusy } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatMoney, formatThaiDateTime } from '../../shared/utils/thai-format.js';
import { monthRange } from '../finance/expense-helpers.js';
import { downloadBytes } from '../../shared/utils/xlsx-writer.js';
import {
  buildContactWorkbook,
  chunkRows,
  contactSnapshot,
  diffSnapshot,
  validateContacts,
} from './flowaccount-contacts.js';
import { buildExpenseWorkbook, validateExpenseRows } from './flowaccount-expenses.js';
import { buildSalesWorkbook, splitSalesRows, validateSalesRows } from './flowaccount-sales.js';
import {
  buildContactChangesWorkbook,
  buildProductWorkbook,
  validateProducts,
} from './flowaccount-products.js';

const EXPORT_LABELS = {
  contacts: 'ผู้ติดต่อ',
  products: 'สินค้า',
  contact_changes: 'รายงานแก้ไขหลังส่ง',
  expenses: 'ค่าใช้จ่าย',
  sales: 'รายการขาย',
  reports: 'รายงาน',
};
const today = () => new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 10);
const section = (title, children) =>
  element('section', { className: 'card' }, [
    element('h2', { className: 'card-section-title', text: title }),
    ...children,
  ]);
const MAX_ROWS_PER_FILE = 500;
const editLink = (row) =>
  `#/settings/data/${row.contact_kind === 'customer' ? 'customers' : 'suppliers'}/${row.contact_id}`;

export async function renderAccountingPage(container, _params, context) {
  const { dataService } = context;
  const writable = canWrite(
    context.sessionStore.getState().profile.positionCode,
    'accounting_export'
  );
  const reload = () => {
    container.replaceChildren();
    renderAccountingPage(container, _params, context);
  };
  const [contactResult, productResult, historyResult, customerResult, supplierResult] =
    await Promise.all([
      dataService.rpc('flowaccount_contact_rows'),
      dataService.rpc('flowaccount_product_rows'),
      dataService.list('v_flowaccount_exports', { order: [['created_at', false]], limit: 20 }),
      dataService.list('customers', {
        select: 'id, name, contact_code, tax_id, branch_code',
        order: [['name', true]],
      }),
      dataService.list('suppliers', {
        select: 'id, name, contact_code, tax_id, branch_code, same_as_customer_id',
        order: [['name', true]],
      }),
    ]);
  if (!contactResult.ok) {
    container.append(
      subHeader({ title: 'บัญชี / FlowAccount', backHref: '#/' }),
      pageBody([emptyState(contactResult.errorMessage)])
    );
    return;
  }
  const contacts = contactResult.data ?? [];
  const exported = contacts.filter((row) => row.last_exported_at);
  const fresh = contacts.filter((row) => !row.last_exported_at && row.is_active);
  const errors = validateContacts(fresh, exported);
  const message = createMessage();

  // ---------------- ผู้ติดต่อใหม่ ----------------
  const contactButton = element('button', {
    className: 'button is-primary is-large',
    text: `ส่งออกให้ FlowAccount → ผู้ติดต่อ (${fresh.length} ราย)`,
    attributes: { type: 'button' },
  });
  contactButton.disabled = !writable || !fresh.length || errors.length > 0;
  contactButton.addEventListener('click', async () => {
    setBusy(contactButton, true);
    const chunks = chunkRows(fresh);
    for (const [index, chunk] of chunks.entries()) {
      const fileName = `FlowAccount-Contacts-${today()}${chunks.length > 1 ? `-${index + 1}` : ''}.xlsx`;
      downloadBytes(fileName, buildContactWorkbook(chunk));
      const saved = await dataService.rpc('record_flowaccount_export', {
        export_type: 'contacts',
        file_name: fileName,
        row_count: chunk.length,
        contacts: chunk.map((row) => ({
          contact_kind: row.contact_kind,
          contact_id: row.contact_id,
          contact_code: row.contact_code,
          snapshot: contactSnapshot(row),
        })),
        device: navigator.userAgent,
      });
      if (!saved.ok) {
        setBusy(contactButton, false);
        return message.showError(saved.errorMessage);
      }
    }
    reload();
  });
  const contactSection = section('ผู้ติดต่อใหม่ (ลูกค้า + Supplier ที่ยังไม่เคยส่ง)', [
    element('div', {
      className: 'card-subtitle',
      text: `ส่งแล้ว ${exported.length} ราย · รายใหม่ ${fresh.length} ราย · ไฟล์ตรงชีต "เทมเพลตนำเข้า" ของ FlowAccount (≤ 500 แถว/ไฟล์)`,
    }),
    errors.length
      ? element('div', {
          className: 'callout tone-red',
          text: `แก้ ${errors.length} จุดก่อนส่ง (มีแถวผิด ทั้งไฟล์จะไม่เข้า FlowAccount)`,
        })
      : fresh.length
        ? element('div', { className: 'callout tone-teal', text: 'ตรวจกติกาแล้ว พร้อมส่ง' })
        : null,
    ...errors.map((error) => {
      const row = fresh[error.rowNumber - 4];
      return element(
        'a',
        {
          className: 'card-row',
          attributes: { href: editLink(row) },
          style: { 'font-size': '13px' },
        },
        [
          element('span', { text: `แถว ${error.rowNumber} · ${error.code} ${error.name}` }),
          element('span', { className: 'muted', text: `${error.message} →` }),
        ]
      );
    }),
    ...fresh.slice(0, 30).map((row) =>
      element(
        'a',
        {
          className: 'card-row',
          attributes: { href: editLink(row) },
          style: { 'font-size': '13px' },
        },
        [
          element('span', { text: `${row.contact_code} · ${row.business_name}` }),
          statusChip(row.contact_type, row.contact_kind === 'customer' ? 'teal' : 'purple'),
        ]
      )
    ),
    fresh.length > 30
      ? element('div', { className: 'muted', text: `และอีก ${fresh.length - 30} ราย` })
      : null,
    contactButton,
  ]);

  // ---------------- ลูกค้าที่เป็น Supplier ด้วย ----------------
  const customers = customerResult.data ?? [];
  const suppliers = supplierResult.data ?? [];
  const linkButton = (supplier, customerId, label) => {
    const button = element('button', {
      className: 'button is-compact',
      text: label,
      attributes: { type: 'button' },
    });
    button.disabled = !writable;
    button.addEventListener('click', async () => {
      setBusy(button, true);
      const result = await dataService.rpc('link_supplier_to_customer', {
        target_supplier_id: supplier.id,
        target_customer_id: customerId,
      });
      setBusy(button, false);
      if (!result.ok) return message.showError(result.errorMessage);
      reload();
    });
    return button;
  };
  const linked = suppliers.filter((supplier) => supplier.same_as_customer_id);
  const suggestions = suppliers
    .filter((supplier) => !supplier.same_as_customer_id && supplier.tax_id)
    .map((supplier) => ({
      supplier,
      customer: customers.find(
        (customer) =>
          customer.tax_id?.trim() === supplier.tax_id.trim() &&
          customer.branch_code === supplier.branch_code &&
          !linked.some((row) => row.same_as_customer_id === customer.id)
      ),
    }))
    .filter((pair) => pair.customer);
  const linkSection = section(
    'ลูกค้าที่เป็น Supplier ด้วย (ส่งเป็นรายเดียว "ผู้จำหน่ายและลูกค้า")',
    [
      element('div', {
        className: 'muted',
        text: 'จับคู่ก่อนส่งครั้งแรก — รายที่ส่งแยกไปแล้ว ต้องให้สำนักงานบัญชีรวมใน FlowAccount เอง',
      }),
      ...suggestions.map(({ supplier, customer }) =>
        element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
          element('span', {
            text: `${supplier.contact_code} ${supplier.name} = ${customer.contact_code} ${customer.name} (เลขภาษีตรงกัน)`,
          }),
          linkButton(supplier, customer.id, 'จับคู่'),
        ])
      ),
      ...linked.map((supplier) => {
        const customer = customers.find((row) => row.id === supplier.same_as_customer_id);
        return element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
          element('span', {
            text: `${supplier.name} → ${customer?.contact_code ?? ''} ${customer?.name ?? ''}`,
          }),
          linkButton(supplier, null, 'ยกเลิกจับคู่'),
        ]);
      }),
      !suggestions.length && !linked.length
        ? element('div', {
            className: 'muted',
            text: 'ไม่มีลูกค้า/Supplier ที่เลขผู้เสียภาษีตรงกัน',
          })
        : null,
    ]
  );

  // ---------------- สินค้า ----------------
  const products = (productResult.data ?? []).filter((row) => row.is_active);
  const productCheck = validateProducts(products);
  const productButton = element('button', {
    className: 'button',
    text: `ส่งออก → สินค้า (${products.length} รายการ)`,
    attributes: { type: 'button' },
  });
  productButton.disabled = !writable || !products.length || productCheck.errors.length > 0;
  productButton.addEventListener('click', async () => {
    const fileName = `FlowAccount-Products-${today()}.xlsx`;
    downloadBytes(fileName, buildProductWorkbook(products));
    const saved = await dataService.rpc('record_flowaccount_export', {
      export_type: 'products',
      file_name: fileName,
      row_count: products.length,
      device: navigator.userAgent,
    });
    if (!saved.ok) return message.showError(saved.errorMessage);
    reload();
  });
  const productSection = section('สินค้า (SKU)', [
    element('div', {
      className: 'muted',
      text: 'ใน FlowAccount ตั้งสินค้าเป็น "ไม่นับสต็อก/บริการ" (สต็อกจริงอยู่ที่ ERP) · ราคา = ราคาขายล่าสุดต่อหน่วยเล็กสุด ก่อน VAT',
    }),
    ...[...productCheck.errors, ...productCheck.warnings].map((item) =>
      element('div', {
        className: 'card-subtitle',
        text: `${item.code || `แถว ${item.rowNumber}`} · ${item.message}`,
        style: { color: productCheck.errors.includes(item) ? 'var(--color-red)' : '' },
      })
    ),
    productButton,
  ]);

  // ---------------- แก้ไขหลังส่ง ----------------
  const changes = exported
    .map((row) => ({
      row,
      contact_code: row.contact_code,
      business_name: row.business_name,
      exported_at: formatThaiDateTime(row.last_exported_at),
      fields: diffSnapshot(row),
    }))
    .filter((change) => change.fields.length);
  const changeButton = element('button', {
    className: 'button',
    text: `ดาวน์โหลดรายงานแก้ไขหลังส่ง (${changes.length} ราย)`,
    attributes: { type: 'button' },
  });
  changeButton.disabled = !writable || !changes.length;
  changeButton.addEventListener('click', async () => {
    const fileName = `FlowAccount-ContactChanges-${today()}.xlsx`;
    downloadBytes(fileName, buildContactChangesWorkbook(changes));
    // บันทึกค่าใหม่เป็นค่าที่ส่งแล้ว → รายงานรอบหน้าแสดงเฉพาะที่แก้อีก
    const saved = await dataService.rpc('record_flowaccount_export', {
      export_type: 'contact_changes',
      file_name: fileName,
      row_count: changes.reduce((sum, change) => sum + change.fields.length, 0),
      contacts: changes.map(({ row }) => ({
        contact_kind: row.contact_kind,
        contact_id: row.contact_id,
        contact_code: row.contact_code,
        snapshot: contactSnapshot(row),
      })),
      device: navigator.userAgent,
    });
    if (!saved.ok) return message.showError(saved.errorMessage);
    reload();
  });
  const changeSection = section('ผู้ติดต่อที่แก้ไขหลังส่งแล้ว', [
    element('div', {
      className: 'muted',
      text: 'FlowAccount ไม่อัปเดตรายเดิมจากไฟล์ — ส่งรายงานนี้ให้สำนักงานบัญชีแก้ตาม',
    }),
    ...changes.map((change) =>
      element('div', { className: 'report-step' }, [
        element('strong', { text: `${change.contact_code} · ${change.business_name}` }),
        ...change.fields.map((field) =>
          element('div', {
            className: 'card-subtitle',
            text: `${field.field}: ${field.before || '(ว่าง)'} → ${field.after || '(ว่าง)'}`,
          })
        ),
      ])
    ),
    changes.length ? null : element('div', { className: 'muted', text: 'ไม่มีรายการแก้ไขหลังส่ง' }),
    changeButton,
  ]);

  // ---------------- ประวัติ ----------------
  const history = historyResult.data ?? [];
  const historySection = section('ประวัติการส่งออก', [
    ...history.map((row) =>
      element('div', { className: 'card-row', style: { 'font-size': '13px' } }, [
        element('span', {
          text: `${EXPORT_LABELS[row.export_type] ?? row.export_type} · ${row.file_name}`,
        }),
        element('span', {
          className: 'muted',
          text: `${row.row_count} แถว · ${row.created_by_name ?? '-'} ${formatThaiDateTime(row.created_at)}`,
        }),
      ])
    ),
    history.length ? null : element('div', { className: 'muted', text: 'ยังไม่เคยส่งออก' }),
  ]);

  const exportOptions = { dataService, writable, message, reload };
  const expenseSection = createMonthlyExportSection('expenses', exportOptions);
  const salesSection = createMonthlyExportSection('sales', exportOptions);

  container.append(
    subHeader({
      title: 'บัญชี / FlowAccount',
      eyebrow: 'ส่งออกให้สำนักงานบัญชี',
      backHref: '#/',
      below: [
        element(
          'div',
          { className: 'chip-scroll chip-choices' },
          [
            ['#/accounting/close', 'ปิดเดือน'],
            ['#/finance/dashboard', 'Dashboard'],
            ['#/finance/reports', 'รายงาน'],
            ['#/expenses', 'ค่าใช้จ่าย'],
            ['#/billing', 'ใบวางบิล'],
            ['#/settings/expense-categories', 'หมวดค่าใช้จ่าย'],
          ].map(([href, text]) =>
            element('a', { className: 'chip-choice', text, attributes: { href } })
          )
        ),
      ],
    }),
    pageBody([
      element('div', {
        className: 'callout tone-gold',
        text: 'ERP ไม่ออกเอกสารภาษี — ส่งไฟล์ให้สำนักงานบัญชีนำเข้า FlowAccount เพื่อออกใบกำกับ/ปิดงบ · นำเข้าผู้ติดต่อก่อนไฟล์อื่นเสมอ',
      }),
      contactSection,
      linkSection,
      element('a', {
        className: 'callout tone-teal',
        text: 'ปิดเดือนและเตรียมไฟล์ FlowAccount ทั้งชุด (ผู้ติดต่อ · ค่าใช้จ่าย · รายการขาย · รายงาน · Dashboard) →',
        attributes: { href: '#/accounting/close' },
      }),
      productSection,
      salesSection,
      expenseSection,
      changeSection,
      historySection,
      message.element,
    ])
  );
}

/**
 * ส่งออกรายเดือน (ค่าใช้จ่าย ชุด 14 · รายการขาย ชุด 15) · เลือกเดือน (ตามวันที่เอกสาร) → ตรวจกติกา → ดาวน์โหลด → บันทึกว่าส่งแล้ว
 * ค่าเริ่มต้น: เฉพาะที่ยังไม่เคยส่ง · ทั้งเอกสาร (ทุกแถวของเลขอ้างอิงเดียวกัน) อยู่ไฟล์เดียวกัน · ≤ 500 แถว/ไฟล์
 * ปิดเดือน (#/accounting/close) ส่งทั้งชุดให้อัตโนมัติ — ส่วนนี้ใช้ส่งระหว่างเดือน/ส่งซ้ำ
 */
const EXPORT_KINDS = {
  expenses: {
    title: 'ค่าใช้จ่ายรายเดือน',
    noun: 'ค่าใช้จ่าย',
    view: 'v_expense_export_rows',
    dateColumn: 'expense_date',
    idColumn: 'expense_id',
    rpc: 'record_expense_export',
    idsArgument: 'expense_ids',
    filePrefix: 'FlowAccount-Expenses',
    validate: validateExpenseRows,
    build: buildExpenseWorkbook,
    split: (rows) => ({ included: rows, manual: [] }),
    amount: (row) => Number(row.quantity) * Number(row.unit_price) - Number(row.discount || 0),
    link: (row) => `#/expenses/${row.expense_id}`,
    description:
      'ตามวันที่เอกสาร · เลขอ้างอิง = เลขใบรับของ (บิลซื้อจาก PO) หรือ EXP-… · ผู้จำหน่ายต้องส่งออกผู้ติดต่อก่อน · จ่ายครบแล้วจะใส่วันที่ชำระ + ช่องทาง (ตั้งค่าบัญชี)',
  },
  sales: {
    title: 'รายการขายรายเดือน (เอกสารขายเงินสด)',
    noun: 'รายการขาย',
    view: 'v_sales_export_rows',
    dateColumn: 'billed_on',
    // ชุด 26: 1 เอกสาร = ใบแจ้งหนี้ IV (ใหม่) หรือใบวางบิลเดิม BN (ก่อนชุด 26)
    idColumn: 'document_id',
    rpc: 'record_sales_export_documents',
    idsArgument: 'document_ids',
    filePrefix: 'FlowAccount-Sales',
    validate: validateSalesRows,
    build: buildSalesWorkbook,
    split: splitSalesRows,
    amount: (row) => Number(row.amount),
    link: (row) =>
      row.invoice_id ? `#/invoices/${row.invoice_id}` : `#/billing/${row.billing_note_id}`,
    description:
      'ตามวันที่เอกสาร · เลขอ้างอิง = ใบแจ้งหนี้ IV (ใบวางบิลเดิมก่อนชุด 26 = BN) · มัดจำ/งวดที่หักแสดงเป็นส่วนลด · งวดล่วงหน้า = 1 งวด · ราคาไม่รวม VAT (ตอนนำเข้าเลือก "ราคาไม่รวมภาษี") · สินค้า = รหัส/ชื่อ/หน่วยเล็กสุดของ SKU · รับเงินครบแล้วใส่วันที่ + ช่องทาง · ใบ VAT 0% แยกให้คีย์เอง',
  },
};

function createMonthlyExportSection(kind, { dataService, writable, message, reload }) {
  const config = EXPORT_KINDS[kind];
  const thisMonth = new Date(Date.now() + 7 * 36e5).toISOString().slice(0, 7);
  const monthInput = element('input', { attributes: { type: 'month', 'aria-label': 'เดือน' } });
  monthInput.value = thisMonth;
  const includeExported = element('input', {
    attributes: { type: 'checkbox', 'aria-label': 'รวมที่ส่งแล้ว' },
  });
  const body = element('div', { className: 'list' });
  let rows = [];
  const exportButton = element('button', {
    className: 'button is-primary is-large',
    text: `ส่งออกให้ FlowAccount → ${config.noun}`,
    attributes: { type: 'button' },
  });
  const load = async () => {
    const { start, end } = monthRange(monthInput.value || thisMonth);
    const filters = [
      [config.dateColumn, 'gte', start],
      [config.dateColumn, 'lte', end],
    ];
    if (!includeExported.checked) filters.push(['flowaccount_export_id', 'is', null]);
    const result = await dataService.list(config.view, {
      filters,
      order: [
        [config.dateColumn, true],
        ['reference', true],
        ['line_number', true],
      ],
    });
    const { included, manual } = config.split(result.data ?? []);
    rows = included;
    const errors = config.validate(rows);
    const documents = new Set(rows.map((row) => row[config.idColumn]));
    const total = rows.reduce((sum, row) => sum + config.amount(row), 0);
    const tooMany = rows.length > MAX_ROWS_PER_FILE;
    exportButton.disabled = !writable || !rows.length || errors.length > 0 || tooMany;
    exportButton.textContent = `ส่งออกให้ FlowAccount → ${config.noun} (${documents.size} เอกสาร ${rows.length} แถว)`;
    const manualReferences = [...new Set(manual.map((row) => row.reference))];
    // null ต้องกรองออก — replaceChildren ของ DOM แปลง null เป็นข้อความ "null"
    body.replaceChildren(
      ...[
        result.ok
          ? element('div', {
              className: 'card-subtitle',
              text: `${documents.size} เอกสาร · ${rows.length} แถว · ก่อน VAT ${formatMoney(total)} บาท`,
            })
          : emptyState(result.errorMessage),
        errors.length
          ? element('div', {
              className: 'callout tone-red',
              text: `แก้ ${errors.length} จุดก่อนส่ง (มีแถวผิด ทั้งไฟล์จะไม่เข้า FlowAccount)`,
            })
          : tooMany
            ? element('div', {
                className: 'callout tone-red',
                text: `เกิน ${MAX_ROWS_PER_FILE} แถว/ไฟล์ — ติดต่อผู้ดูแลระบบให้แบ่งไฟล์`,
              })
            : rows.length
              ? element('div', { className: 'callout tone-teal', text: 'ตรวจกติกาแล้ว พร้อมส่ง' })
              : element('div', {
                  className: 'muted',
                  text: `ไม่มี${config.noun}ที่ต้องส่งในเดือนนี้`,
                }),
        manualReferences.length
          ? element('div', {
              className: 'callout tone-gold',
              text: `VAT 0% ไม่อยู่ในไฟล์ (แม่แบบไม่มีช่องภาษี) ให้สำนักงานบัญชีคีย์เอง: ${manualReferences.join(', ')}`,
            })
          : null,
        ...errors.slice(0, 30).map((error) => {
          const row = rows[error.rowNumber - 4];
          return element(
            'a',
            {
              className: 'card-row',
              style: { 'font-size': '13px' },
              attributes: { href: row ? config.link(row) : '#/accounting' },
            },
            [
              element('span', {
                text: `${error.rowNumber ? `แถว ${error.rowNumber} · ` : ''}${error.reference}`,
              }),
              element('span', { className: 'muted', text: `${error.message} →` }),
            ]
          );
        }),
        errors.length > 30
          ? element('div', { className: 'muted', text: `และอีก ${errors.length - 30} จุด` })
          : null,
      ].filter(Boolean)
    );
  };
  exportButton.addEventListener('click', async () => {
    const { start, end } = monthRange(monthInput.value || thisMonth);
    setBusy(exportButton, true);
    const fileName = `${config.filePrefix}-${monthInput.value}.xlsx`;
    downloadBytes(fileName, config.build(rows));
    const saved = await dataService.rpc(config.rpc, {
      [config.idsArgument]: [...new Set(rows.map((row) => row[config.idColumn]))],
      file_name: fileName,
      row_count: rows.length,
      period_start: start,
      period_end: end,
      device: navigator.userAgent,
    });
    setBusy(exportButton, false);
    if (!saved.ok) return message.showError(saved.errorMessage);
    reload();
  });
  monthInput.addEventListener('change', load);
  includeExported.addEventListener('change', load);
  load();
  return section(config.title, [
    element('div', { className: 'card-subtitle', text: config.description }),
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'เดือน' }),
      monthInput,
    ]),
    element(
      'label',
      { className: 'card-row', style: { 'justify-content': 'flex-start', gap: '8px' } },
      [
        element('span', { className: 'checkbox-target' }, [includeExported]),
        element('span', { text: 'รวมรายการที่ส่งแล้ว (ส่งซ้ำ — FlowAccount จะสร้างเอกสารซ้ำ)' }),
      ]
    ),
    body,
    exportButton,
  ]);
}
