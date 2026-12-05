/**
 * พิมพ์ป้าย QR หลายป้ายต่อแผ่น A4 (เฟส 4)
 * route: #/labels/qr · #/labels/qr/:lotIds (id คั่นด้วย ,  — จากปุ่ม "พิมพ์ป้าย QR" หน้า Lot)
 * ทำอะไร: เพิ่ม Lot (สแกน/พิมพ์เลข Lot) หรือเลขเอกสาร → เลือกขนาด 24 ป้าย (3×8) / 10 ป้าย (2×5) ต่อแผ่น
 *         → จำนวนป้ายต่อรายการ → พิมพ์
 * กติกาสำคัญ: QR เก็บเลข Lot/เลขเอกสารอย่างเดียว · ป้ายแสดงรหัส M-0001 ไม่แสดงชื่อสาร (Blueprint 11.2 ฉลาก = Code)
 *             สแกนป้ายด้วยปุ่มค้นหา → เปิด Lot/เอกสารนั้นทันที
 */
import { element, emptyState, replaceChildren } from '../../shared/ui/dom.js';
import { createMessage } from '../../shared/ui/form-helpers.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { qrCodeElement, scanQrCode } from '../../shared/ui/qr-code.js';
import { parseScannedText } from '../search/search-helpers.js';

export const SHEET_LAYOUTS = Object.freeze({
  small: { label: '24 ป้าย/แผ่น (3×8)', columns: 3, perSheet: 24 },
  large: { label: '10 ป้าย/แผ่น (2×5)', columns: 2, perSheet: 10 },
});

/** ขยายตามจำนวนป้ายต่อรายการ แล้วแบ่งเป็นแผ่น · ตัวอย่าง: 2 รายการ × 3 ป้าย, 4 ป้าย/แผ่น → [[a,a,a,b],[b,b]] */
export function buildSheets(items, perSheet) {
  const labels = items.flatMap((item) =>
    Array.from({ length: Math.max(1, Number(item.copies) || 1) }, () => item)
  );
  const sheets = [];
  for (let index = 0; index < labels.length; index += perSheet)
    sheets.push(labels.slice(index, index + perSheet));
  return sheets;
}

const LOT_SELECT = 'id, lot_number, lot_kind, materials(code), skus(code, name)';
const toItem = (lot) => ({
  key: lot.id,
  code: lot.lot_number,
  line1:
    lot.lot_kind === 'fg'
      ? `${lot.skus?.code ?? ''} ${lot.skus?.name ?? ''}`.trim()
      : (lot.materials?.code ?? ''),
  copies: 1,
});

export async function renderQrLabelsPage(container, { lotIds }, context) {
  const { dataService } = context;
  const message = createMessage();
  let items = [];
  let layout = 'small';
  const ids = String(lotIds ?? '')
    .split(',')
    .filter((id) => /^[0-9a-f-]{36}$/.test(id));
  if (ids.length) {
    const result = await dataService.list('lots', {
      select: LOT_SELECT,
      filters: [['id', 'in', `(${ids.join(',')})`]],
      order: [['lot_number', true]],
    });
    items = (result.data ?? []).map(toItem);
  }

  const input = element('input', {
    attributes: {
      type: 'text',
      'aria-label': 'เลข Lot หรือเลขเอกสาร',
      placeholder: 'เลข Lot / เลขเอกสาร แล้วกด เพิ่ม',
    },
  });
  const add = async (raw) => {
    const code = parseScannedText(raw).query ?? '';
    if (!code) return;
    if (items.some((item) => item.code === code))
      return message.showError(`${code} อยู่ในรายการแล้ว`);
    const result = await dataService.list('lots', {
      select: LOT_SELECT,
      filters: [['lot_number', 'eq', code]],
      limit: 1,
    });
    items.push(
      result.data?.[0] ? toItem(result.data[0]) : { key: code, code, line1: 'เอกสาร', copies: 1 }
    );
    input.value = '';
    message.showSuccess(`เพิ่ม ${code}`);
    render();
  };
  const addButton = element('button', {
    className: 'button is-compact',
    text: 'เพิ่ม',
    attributes: { type: 'button' },
  });
  addButton.addEventListener('click', () => add(input.value));
  input.addEventListener('keydown', (event) => {
    if (event.key === 'Enter') add(input.value);
  });
  const scanButton = element('button', {
    className: 'button is-compact',
    text: 'สแกนเพิ่ม',
    attributes: { type: 'button' },
  });
  scanButton.addEventListener('click', async () => {
    const text = await scanQrCode().catch(() => null);
    if (text) add(text);
  });
  const layoutButtons = Object.entries(SHEET_LAYOUTS).map(([key, value]) => {
    const button = element('button', {
      className: 'chip-choice',
      text: value.label,
      attributes: { type: 'button' },
    });
    button.addEventListener('click', () => {
      layout = key;
      render();
    });
    return { key, button };
  });
  const printButton = element('button', {
    className: 'button is-primary',
    text: 'พิมพ์ป้าย',
    attributes: { type: 'button' },
  });
  printButton.addEventListener('click', () => window.print());
  const listBox = element('div', { className: 'list' });
  const sheetBox = element('div', { className: 'qr-sheets' });

  const render = () => {
    layoutButtons.forEach(({ key, button }) =>
      button.setAttribute('aria-pressed', String(key === layout))
    );
    replaceChildren(
      listBox,
      items.length
        ? items.map((item) => {
            const copies = element('input', {
              attributes: {
                type: 'number',
                min: '1',
                max: '200',
                inputmode: 'numeric',
                'aria-label': `จำนวนป้าย ${item.code}`,
              },
              style: { width: '80px' },
            });
            copies.value = String(item.copies);
            copies.addEventListener('change', () => {
              item.copies = Math.min(200, Math.max(1, Number(copies.value) || 1));
              renderSheets();
            });
            const remove = element('button', {
              className: 'button is-compact',
              text: 'ลบ',
              attributes: { type: 'button' },
            });
            remove.addEventListener('click', () => {
              items = items.filter((row) => row !== item);
              render();
            });
            return element('div', { className: 'card-row', style: { gap: '8px' } }, [
              element('div', { className: 'list-item-main' }, [
                element('strong', { text: item.code }),
                element('span', { className: 'muted', text: item.line1 }),
              ]),
              copies,
              remove,
            ]);
          })
        : [
            emptyState(
              'ยังไม่มีรายการ — พิมพ์/สแกนเลข Lot หรือเปิดจากปุ่ม "พิมพ์ป้าย QR" ในหน้า Lot'
            ),
          ]
    );
    printButton.disabled = !items.length;
    renderSheets();
  };
  const renderSheets = () => {
    const { columns, perSheet } = SHEET_LAYOUTS[layout];
    replaceChildren(
      sheetBox,
      buildSheets(items, perSheet).map((sheet) =>
        element(
          'div',
          {
            className: `qr-sheet qr-sheet-${layout}`,
            style: { 'grid-template-columns': `repeat(${columns}, 1fr)` },
          },
          sheet.map((item) =>
            element('div', { className: 'qr-label' }, [
              qrCodeElement(item.code),
              element('div', { className: 'qr-label-text' }, [
                element('strong', { text: item.code }),
                element('span', { text: item.line1 }),
              ]),
            ])
          )
        )
      )
    );
  };

  container.append(
    subHeader({
      title: 'พิมพ์ป้าย QR',
      eyebrow: 'หลายป้ายต่อแผ่น A4',
      backHref: '#/stock',
      actions: [printButton],
    }),
    pageBody([
      element('section', { className: 'card no-print', style: { gap: '8px' } }, [
        element('div', { className: 'card-row', style: { gap: '8px' } }, [
          input,
          addButton,
          scanButton,
        ]),
        element(
          'div',
          { className: 'chip-choices' },
          layoutButtons.map(({ button }) => button)
        ),
        listBox,
        message.element,
      ]),
      sheetBox,
    ])
  );
  render();
}
