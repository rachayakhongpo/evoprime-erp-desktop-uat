import { roleMenuAllows } from '../../app/menu-groups.js';
/**
 * สต็อกคลัง / WIP / FG (mockup 11)
 * route: #/stock · #/stock/fg (เปิดแท็บ FG)
 * ลำดับบนหน้า: หัว "คำนวณสด" → แท็บประเภท (วัตถุดิบ/บรรจุภัณฑ์/สินค้า FG/อื่น ๆ) → แถวห้อง → ค้นหา/สแกน QR
 *              → ฟิลเตอร์ "สต็อกของสินค้า (ตาม BOM)" + "ของที่เข้ามาช่วง" → ตัวเลขสรุป → การ์ดต่อสาร (ราย Lot FIFO)
 * ตารางที่ใช้: v_material_stock, v_stock_lots, storage_locations, v_material_arrivals, skus, boms, v_bom_item_quantities,
 *              v_fg_stock_summary, sku_packaging_levels
 * กติกาสำคัญ (CLAUDE.md ข้อ 2): ยอดทุกตัวคำนวณจาก movements ฝั่งฐานข้อมูล ไม่มีช่องพิมพ์ยอดเอง
 *  - ต่อสาร: รวม (ใช้ได้ในคลังหลัก) − จองแล้ว (แผนจอง + ใบสั่งผลิตที่ยังไม่ผลิต) = ว่าง · ติดลบ = "ขาด"
 *  - ชื่อสารจริงมาเฉพาะตำแหน่งที่เห็นได้ (11.2) — ผลิต/แพ็ค/ผู้ช่วย/วางแผนเห็นแค่ Code
 */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { canScanQr, scanQrCode } from '../../shared/ui/qr-code.js';
import { formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import {
  batchesPossible,
  describeLotStatus,
  formatFgQuantity,
  matchesStockSearch,
  quantityText,
  receivedWithin,
  STOCK_TABS,
  tabForCategory,
} from './inventory-helpers.js';
import { labelToLotNumber } from '../shipping/shipping-helpers.js';

const LOCATION_ORDER = { main: 1, quarantine: 2, wip: 3, awaiting_packing: 4, fg: 5, scrap: 6 };
const RANGE_OPTIONS = [
  { kind: 'all', label: 'ทั้งหมด' },
  { kind: 'today', label: 'วันนี้' },
  { kind: '7', label: '7 วันล่าสุด' },
  { kind: '30', label: '30 วัน' },
  { kind: 'custom', label: 'เลือกช่วงวันที่…' },
];

export async function renderStockPage(container, params, context) {
  const { dataService } = context;
  const position = context.sessionStore.getState().profile.positionCode;
  const [
    stockResult,
    lotResult,
    locationResult,
    arrivalResult,
    skuResult,
    fgResult,
    levelResult,
    groupsResult,
  ] = await Promise.all([
    dataService.list('v_material_stock', { order: [['material_code', true]] }),
    dataService.list('v_stock_lots', { order: [['received_at', true]] }),
    dataService.list('storage_locations', {
      filters: [['is_active', 'eq', true]],
      order: [['sort_order', true]],
    }),
    dataService.list('v_material_arrivals', {
      filters: [['status', 'eq', 'scheduled']],
      order: [['expected_at', true]],
    }),
    dataService.list('skus', {
      select: 'id, code, name, customers(name)',
      filters: [['is_active', 'eq', true]],
      order: [['code', true]],
    }),
    dataService.list('v_fg_stock_summary', { order: [['sku_code', true]] }),
    dataService.list('sku_packaging_levels'),
    dataService.list('v_materials', { select: 'id, material_group_name' }),
  ]);
  const materials = stockResult.data ?? [];
  const lots = lotResult.data ?? [];
  const groupNames = new Map(
    (groupsResult.data ?? []).map((row) => [row.id, row.material_group_name])
  );
  const levelsBySku = {};
  for (const row of levelResult.data ?? []) (levelsBySku[row.sku_id] ??= []).push(row);

  const state = {
    tab: ['fg', 'packaging', 'wip'].includes(params.tab) ? params.tab : 'raw_material',
    locationId: null,
    search: '',
    skuId: '',
    range: { kind: 'all' },
    bomRows: [],
  };

  const tabButtons = STOCK_TABS.map(() => element('button', { attributes: { type: 'button' } }));
  const locationRow = element('div', { className: 'chip-scroll' });
  const searchInput = element('input', {
    attributes: {
      type: 'search',
      placeholder: 'ค้นหาชื่อสินค้า / เลข Lot',
      'aria-label': 'ค้นหาสาร',
    },
  });
  const scanButton = element('button', {
    className: 'button is-compact',
    text: canScanQr() ? 'สแกน QR' : 'พิมพ์เลข Lot',
    attributes: { type: 'button' },
  });
  const skuSelect = element(
    'select',
    { attributes: { 'aria-label': 'สต็อกของสินค้า (ตาม BOM)' } },
    [
      element('option', { text: 'ทุกสินค้า', attributes: { value: '' } }),
      ...(skuResult.data ?? []).map((sku) =>
        element('option', {
          text: `${sku.code} ${sku.name}${sku.customers?.name ? ` · ${sku.customers.name}` : ''}`,
          attributes: { value: sku.id },
        })
      ),
    ]
  );
  const rangeButtons = RANGE_OPTIONS.map((option) =>
    element('button', {
      className: 'chip-choice',
      text: option.label,
      attributes: { type: 'button' },
    })
  );
  const fromInput = element('input', {
    attributes: { type: 'date', 'aria-label': 'ตั้งแต่วันที่' },
  });
  const toInput = element('input', { attributes: { type: 'date', 'aria-label': 'ถึงวันที่' } });
  const customRange = element('div', { className: 'field-grid', attributes: { hidden: true } }, [
    fromInput,
    toInput,
  ]);
  const activeFilters = element('div', { className: 'chip-choices' });
  const statsRow = element('div', { className: 'stat-grid' });
  const bomCallout = element('div', {
    className: 'callout tone-teal',
    attributes: { hidden: true },
  });
  const countLine = element('div', { className: 'muted' });
  const listElement = element('div', { className: 'list' });

  const materialFilterBlock = element('div', { className: 'form' }, [
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'สต็อกของสินค้า (ตาม BOM)' }),
      skuSelect,
    ]),
    element('div', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'ของที่เข้ามาช่วง' }),
      element('div', { className: 'chip-scroll' }, rangeButtons),
      customRange,
    ]),
  ]);

  const render = () => {
    tabButtons.forEach((button, index) => {
      const tab = STOCK_TABS[index];
      const count =
        tab.key === 'fg'
          ? (fgResult.data ?? []).filter((row) => row.current_quantity > 0).length
          : new Set(lots.filter((lot) => matchesTab(lot, tab.key)).map((lot) => lot.material_id))
              .size;
      button.textContent = `${tab.label} ${count}`;
      button.setAttribute('aria-pressed', String(tab.key === state.tab));
    });
    rangeButtons.forEach((button, index) =>
      button.setAttribute('aria-pressed', String(RANGE_OPTIONS[index].kind === state.range.kind))
    );
    customRange.hidden = state.range.kind !== 'custom';
    materialFilterBlock.hidden = state.tab === 'fg' || state.tab === 'wip';
    renderLocationChips();
    renderActiveFilters();
    if (state.tab === 'fg') return renderFg();
    renderMaterials();
  };

  const matchesTab = (lot, tab) => {
    if (tab === 'fg') return lot.lot_kind === 'fg';
    if (lot.lot_kind !== 'material') return false;
    if (tab === 'wip') return lot.category_code === 'raw_material' && lot.location_type === 'wip';
    if (tab === 'raw_material' && lot.location_type === 'wip') return false;
    return tabForCategory(lot.category_code) === tab;
  };
  const tabLots = () => lots.filter((lot) => matchesTab(lot, state.tab));

  const renderLocationChips = () => {
    const counts = {};
    for (const lot of tabLots()) counts[lot.location_id] = (counts[lot.location_id] ?? 0) + 1;
    const locations = (locationResult.data ?? []).filter(
      (location) => counts[location.id] || location.id === state.locationId
    );
    const chip = (label, id) =>
      element('button', {
        className: 'chip-choice',
        text: label,
        attributes: { type: 'button', 'aria-pressed': String(state.locationId === id) },
        on: {
          click: () => {
            state.locationId = id;
            render();
          },
        },
      });
    replaceChildren(locationRow, [
      chip('ทุกห้อง', null),
      ...locations.map((location) =>
        chip(
          `${location.location_type === 'wip' ? location.code : location.name}${location.location_type === 'quarantine' ? ` (${counts[location.id] ?? 0})` : ''}`,
          location.id
        )
      ),
    ]);
  };

  const renderActiveFilters = () => {
    const chips = [];
    const remove = (label, onRemove) =>
      element('button', {
        className: 'chip-choice',
        text: `${label} ✕`,
        attributes: { type: 'button', 'aria-pressed': 'true' },
        on: { click: onRemove },
      });
    if (state.skuId && state.tab !== 'fg')
      chips.push(
        remove(`สินค้า: ${skuSelect.selectedOptions[0]?.textContent ?? ''}`, () => {
          skuSelect.value = '';
          onSkuChange();
        })
      );
    if (state.range.kind !== 'all' && state.tab !== 'fg')
      chips.push(
        remove(
          `เข้ามา ${RANGE_OPTIONS.find((option) => option.kind === state.range.kind).label}`,
          () => {
            state.range = { kind: 'all' };
            render();
          }
        )
      );
    replaceChildren(activeFilters, chips);
  };

  const renderMaterials = () => {
    const withinRange = receivedWithin(
      state.range.kind === 'custom'
        ? { ...state.range, from: fromInput.value, to: toInput.value }
        : state.range
    );
    const bomMaterialIds = state.skuId
      ? new Set(state.bomRows.map((row) => row.material_id))
      : null;
    const lotsByMaterial = {};
    for (const lot of tabLots()) {
      if (state.locationId && lot.location_id !== state.locationId) continue;
      if (!withinRange(lot.received_at)) continue;
      (lotsByMaterial[lot.material_id] ??= []).push(lot);
    }
    const inTab = materials.filter((material) =>
      state.tab === 'wip'
        ? Boolean(lotsByMaterial[material.material_id]?.length)
        : tabForCategory(material.category_code) === state.tab &&
          (!bomMaterialIds || bomMaterialIds.has(material.material_id))
    );
    const visible = inTab.filter((material) => {
      const materialLots = lotsByMaterial[material.material_id] ?? [];
      const filtered = state.locationId || state.range.kind !== 'all';
      if (filtered && !materialLots.length) return false;
      if (
        !bomMaterialIds &&
        !materialLots.length &&
        !material.is_below_reorder &&
        !(material.committed_quantity > 0)
      )
        return false;
      return (
        matchesStockSearch(state.search, material, materialLots) ||
        Boolean(
          state.search &&
          groupNames.get(material.material_id)?.toLowerCase().includes(state.search.toLowerCase())
        )
      );
    });
    replaceChildren(
      statsRow,
      state.tab === 'wip'
        ? [statTile('สารใน WIP', visible.length, 'var(--color-purple)')]
        : [
            statTile(
              'สารในคลัง',
              inTab.filter((material) => material.lot_count > 0).length,
              'var(--color-teal)'
            ),
            statTile(
              'ต่ำกว่าจุดสั่ง',
              inTab.filter((material) => material.is_below_reorder).length,
              'var(--color-red)'
            ),
            statTile(
              'ใกล้หมดอายุ',
              inTab.filter((material) => material.is_near_expiry).length,
              'var(--color-gold)'
            ),
          ]
    );
    if (state.skuId && state.tab !== 'wip') {
      const available = Object.fromEntries(
        materials.map((material) => [material.material_id, Number(material.available_quantity)])
      );
      const result = batchesPossible(state.bomRows, available);
      bomCallout.hidden = false;
      bomCallout.textContent = state.bomRows.length
        ? `สต็อกที่ใช้ได้ตอนนี้พอผลิต ${formatNumber(result.batches, 0)} Batch${result.limitingCode ? ` (ติดที่ ${result.limitingCode})` : ''} · ยังไม่หักยอดที่จองไว้`
        : 'SKU นี้ยังไม่มี BOM ที่ใช้งาน';
    } else bomCallout.hidden = true;
    countLine.textContent = `แสดง ${visible.length} จาก ${inTab.length} สาร`;
    replaceChildren(
      listElement,
      visible.length
        ? visible.map((material) =>
            renderMaterialCard(material, lotsByMaterial[material.material_id] ?? [])
          )
        : [emptyState(stockResult.ok ? 'ไม่พบสารตามตัวกรอง' : stockResult.errorMessage)]
    );
  };

  const renderMaterialCard = (material, materialLots) => {
    const short = material.free_quantity < 0;
    const sortedLots = [...materialLots].sort(
      (first, second) =>
        (LOCATION_ORDER[first.location_type] ?? 9) - (LOCATION_ORDER[second.location_type] ?? 9) ||
        (first.fifo_rank ?? 99) - (second.fifo_rank ?? 99) ||
        String(first.received_at).localeCompare(String(second.received_at))
    );
    const chips = [];
    const wip = state.tab === 'wip';
    if (!wip && material.is_below_reorder) chips.push(statusChip('ต่ำกว่าจุดสั่ง', 'red'));
    if (material.is_near_expiry)
      chips.push(
        statusChip(`หมดอายุ ${formatThaiShortDate(material.nearest_expiry_date)}`, 'gold')
      );
    if (!chips.length) chips.push(statusChip(wip ? 'WIP' : 'ปกติ', wip ? 'purple' : 'teal'));
    const arrival = (arrivalResult.data ?? []).find((row) =>
      (row.material_codes ?? '').split(', ').includes(material.material_code)
    );
    return element(
      'div',
      {
        className: 'card is-accent',
        style: {
          '--card-accent': material.is_below_reorder ? 'var(--color-red)' : 'var(--color-teal)',
        },
      },
      [
        element('div', { className: 'card-row' }, [
          element('div', { className: 'list-item-main' }, [
            element('span', {
              className: 'list-item-title',
              text: material.material_name
                ? `${material.material_code} · ${material.material_name}`
                : material.material_code,
            }),
            groupNames.get(material.material_id)
              ? element('span', {
                  className: 'list-item-meta',
                  text: `กลุ่มสาร: ${groupNames.get(material.material_id)}`,
                })
              : null,
            element('span', {
              className: 'list-item-meta',
              text: wip
                ? `อยู่ใน WIP ${quantityText(
                    sortedLots.reduce((total, lot) => total + Number(lot.quantity), 0),
                    material.stock_unit
                  )}`
                : `รวม ${quantityText(material.available_quantity, material.stock_unit)} · จองแล้ว ${formatNumber(material.committed_quantity, 4)} · ${
                    short
                      ? `ขาด ${quantityText(-material.free_quantity, material.stock_unit)}`
                      : `ว่าง ${quantityText(material.free_quantity, material.stock_unit)}`
                  } · ${material.lot_count} Lot`,
              style: short ? { color: 'var(--color-red)', 'font-weight': '700' } : {},
            }),
          ]),
          element(
            'div',
            { className: 'chip-choices', style: { 'justify-content': 'flex-end' } },
            chips
          ),
        ]),
        ...sortedLots.map((lot) => lotRow(lot, material.stock_unit)),
        !wip && material.is_below_reorder && arrival
          ? element('div', {
              className: 'muted',
              text: `${arrival.purchase_order_number} นัดของเข้า ${formatThaiShortDate(arrival.expected_date)}`,
            })
          : null,
        sortedLots.length
          ? element('div', { className: 'button-row' }, [
              element('a', {
                className: 'button is-compact',
                text: 'ประวัติเข้า-ออก',
                attributes: { href: `#/stock/lots/${sortedLots[0].lot_id}` },
              }),
              canWrite(position, 'stock_operations')
                ? element('a', {
                    className: 'button is-compact',
                    text: 'ย้ายห้อง / ปรับยอด',
                    attributes: { href: `#/stock/adjust/count/${sortedLots[0].lot_id}` },
                  })
                : null,
            ])
          : null,
      ]
    );
  };

  const lotRow = (lot, unit, amountText = quantityText(lot.quantity, unit)) => {
    const status = describeLotStatus(lot);
    return element(
      'a',
      {
        className: 'card-row',
        attributes: { href: `#/stock/lots/${lot.lot_id}` },
        style: {
          'font-size': '13px',
          'border-top': '1px solid var(--color-border)',
          'padding-top': '8px',
        },
      },
      [
        element('div', { className: 'list-item-main' }, [
          element('span', { text: lot.lot_number, style: { 'font-weight': '700' } }),
          element('span', {
            className: 'muted',
            text: [
              amountText,
              lot.expiry_date
                ? `หมดอายุ ${formatThaiShortDate(lot.expiry_date)}`
                : `รับ ${formatThaiShortDate(lot.received_at)}`,
              lot.lot_kind === 'material' && lot.supplier_name
                ? `Supplier: ${lot.supplier_name}`
                : null,
              lot.packaging_owner_name ? `เจ้าของบรรจุภัณฑ์: ${lot.packaging_owner_name}` : null,
              lot.lot_kind === 'fg' && lot.fg_customer_name
                ? `ลูกค้า: ${lot.fg_customer_name}`
                : null,
              lot.production_bom_version ? `BOM v${lot.production_bom_version}` : null,
              lot.batch_reference ? `Batch ${lot.batch_reference}` : null,
              lot.location_type === 'main' || lot.location_type === 'fg' ? null : lot.location_code,
            ]
              .filter(Boolean)
              .join(' · '),
          }),
        ]),
        statusChip(status.label, status.tone),
      ]
    );
  };

  const renderFg = () => {
    const fgLots = tabLots().filter(
      (lot) => !state.locationId || lot.location_id === state.locationId
    );
    const summaries = (fgResult.data ?? []).filter(
      (row) => row.current_quantity > 0 || fgLots.some((lot) => lot.sku_id === row.sku_id)
    );
    const visible = summaries.filter((row) => {
      const query = state.search.trim().toLowerCase();
      return (
        !query ||
        `${row.sku_code} ${row.sku_name} ${fgLots
          .filter((lot) => lot.sku_id === row.sku_id)
          .map((lot) => lot.lot_number)
          .join(' ')}`
          .toLowerCase()
          .includes(query)
      );
    });
    replaceChildren(statsRow, [
      statTile(
        'SKU ในคลัง FG',
        summaries.filter((row) => row.current_quantity > 0).length,
        'var(--color-gold)'
      ),
      statTile(
        'รอ QC FG',
        fgLots.filter((lot) => lot.status === 'hold').length,
        'var(--color-gold)'
      ),
      statTile('Lot FG', fgLots.length, 'var(--color-teal)'),
    ]);
    countLine.textContent =
      'FG นับเป็น ลัง/กระสอบ/ซอง ตามหน่วยบรรจุของ SKU · Lot FG ผูก Batch/ใบสั่งผลิต';
    replaceChildren(
      listElement,
      visible.length
        ? visible.map((row) => {
            const levels = levelsBySku[row.sku_id];
            const skuLots = fgLots.filter((lot) => lot.sku_id === row.sku_id);
            return element(
              'div',
              { className: 'card is-accent', style: { '--card-accent': 'var(--color-gold)' } },
              [
                element('div', { className: 'card-row' }, [
                  element('div', { className: 'list-item-main' }, [
                    element('span', {
                      className: 'list-item-title',
                      text: `${row.sku_code} ${row.sku_name}${row.customer_name ? ` · ${row.customer_name}` : ''}`,
                    }),
                    element('span', {
                      className: 'list-item-meta',
                      text: `รวม ${formatFgQuantity(levels, row.current_quantity)} · พร้อมส่ง ${formatFgQuantity(levels, row.ready_quantity)} · รอ QC ${formatFgQuantity(levels, row.hold_quantity)}`,
                    }),
                  ]),
                  statusChip('คลัง FG', 'gold'),
                ]),
                ...skuLots.map((lot) => lotRow(lot, null, formatFgQuantity(levels, lot.quantity))),
              ]
            );
          })
        : [emptyState(fgResult.ok ? 'ยังไม่มีสินค้า FG ในคลัง' : fgResult.errorMessage)]
    );
    // ผลผลิตจากปิด Batch (Lot WIP-FG) ในห้องรอแพ็ค — ยังไม่ใช่ FG (ชุด 10)
    const waitingLots = lots.filter((lot) => lot.lot_kind === 'wip_fg');
    if (waitingLots.length) {
      listElement.append(
        element(
          'div',
          { className: 'card is-accent', style: { '--card-accent': 'var(--color-purple)' } },
          [
            element('div', { className: 'card-row' }, [
              element('span', {
                className: 'list-item-title',
                text: `รอแพ็ค (WIP-FG) ${waitingLots.length} Lot`,
              }),
              statusChip('ยังไม่ใช่ FG', 'purple'),
            ]),
            ...waitingLots.map((lot) =>
              lotRow(
                lot,
                null,
                `${lot.sku_code} · ${formatFgQuantity(levelsBySku[lot.sku_id], lot.quantity)}`
              )
            ),
          ]
        )
      );
    }
  };

  const onSkuChange = async () => {
    state.skuId = skuSelect.value;
    state.bomRows = [];
    if (state.skuId) {
      const bom = await dataService.list('boms', {
        select: 'id',
        filters: [
          ['sku_id', 'eq', state.skuId],
          ['status', 'eq', 'active'],
        ],
      });
      const bomId = bom.data?.[0]?.id;
      if (bomId)
        state.bomRows =
          (await dataService.list('v_bom_item_quantities', { filters: [['bom_id', 'eq', bomId]] }))
            .data ?? [];
    }
    render();
  };

  tabButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      const tab = STOCK_TABS[index].key;
      const path = {
        raw_material: '/stock',
        packaging: '/stock/packaging',
        wip: '/stock/wip',
        fg: '/stock/fg',
      }[tab];
      if (path && tab !== state.tab) {
        window.location.hash = '#' + path;
        return;
      }
      state.tab = tab;
      state.locationId = null;
      render();
    })
  );
  rangeButtons.forEach((button, index) =>
    button.addEventListener('click', () => {
      state.range = { kind: RANGE_OPTIONS[index].kind };
      render();
    })
  );
  [fromInput, toInput].forEach((input) => input.addEventListener('change', render));
  searchInput.addEventListener('input', () => {
    state.search = searchInput.value;
    render();
  });
  skuSelect.addEventListener('change', onSkuChange);
  scanButton.addEventListener('click', async () => {
    const code = await scanQrCode().catch(() => null);
    if (!code) return;
    // ป้าย FG ต่อลัง = "FG-2611-004-01#C12/66" → ตัดหลัง # เหลือเลข Lot
    const lotNumber = labelToLotNumber(code);
    const lot = lots.find((row) => row.lot_number === lotNumber);
    if (lot) window.location.hash = `#/stock/lots/${lot.lot_id}`;
    else {
      searchInput.value = code;
      state.search = code;
      render();
    }
  });

  container.append(
    subHeader({
      search: searchInput,
      title:
        {
          raw_material: 'สต็อกสาร RM',
          wip: 'สต็อกสาร WIP',
          packaging: 'สต็อก Packaging',
          fg: 'สต็อก FG',
        }[state.tab] ?? 'สต็อกคลัง',
      eyebrow: 'คลังสินค้า',
      backHref: '#/',
      actions: [
        statusChip('คำนวณสด', 'solid-teal'),
        ['raw_material', 'packaging'].includes(state.tab) &&
        canWrite(position, 'materials') &&
        roleMenuAllows(context.sessionStore.getState().profile, '/settings/data/materials')
          ? element('a', {
              className: 'button is-compact',
              text: 'จัดการทะเบียน',
              attributes: { href: '#/settings/data/materials' },
            })
          : null,
      ],
      below: [
        element(
          'div',
          { className: 'chip-scroll' },
          tabButtons.map((button) => {
            button.className = 'chip-choice';
            return button;
          })
        ),
        locationRow,
      ],
    }),
    pageBody([
      element(
        'div',
        { className: 'formula-row', style: { 'grid-template-columns': 'minmax(0, 1fr) auto' } },
        [scanButton]
      ),
      materialFilterBlock,
      activeFilters,
      statsRow,
      bomCallout,
      countLine,
      listElement,
      canWrite(position, 'stock_operations')
        ? element('div', { className: 'button-row' }, [
            element('a', {
              className: 'button',
              text: 'คืนของ / ปรับยอด',
              attributes: { href: '#/stock/adjust' },
            }),
          ])
        : null,
      element('div', {
        className: 'muted',
        text: 'ยอดทุกตัวคำนวณจาก movements ไม่มีช่องพิมพ์ยอดเอง',
      }),
    ])
  );
  render();
}

function statTile(label, value, color) {
  return element('div', { className: 'stat-tile' }, [
    element('div', { className: 'stat-label', text: label }),
    element('div', { className: 'stat-value', text: formatNumber(value, 0), style: { color } }),
  ]);
}
