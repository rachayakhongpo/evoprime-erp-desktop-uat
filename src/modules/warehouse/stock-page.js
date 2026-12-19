import { createListPagination, listAllRows } from '../../shared/ui/list-pagination.js';
import { roleMenuAllows } from '../../app/menu-groups.js';
/** คลังกลางโรงงาน: ทะเบียน RM / Packaging และยอดคงเหลือแยกตามล็อตและพื้นที่ */
import { canWrite } from '../../shared/constants/write-permissions.js';
import { element, emptyState, replaceChildren, statusChip } from '../../shared/ui/dom.js';
import { pageBody, subHeader } from '../../shared/ui/page-header.js';
import { formatNumber, formatThaiShortDate } from '../../shared/utils/thai-format.js';
import {
  describeLotStatus,
  formatFgQuantity,
  matchesStockSearch,
  quantityText,
  receivedWithin,
  tabForCategory,
} from './inventory-helpers.js';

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
  const [stockResult, lotResult, locationResult, fgResult, levelResult, groupsResult] =
    await Promise.all([
      listAllRows(dataService, 'v_material_stock', {
        order: [
          ['material_code', true],
          ['material_id', true],
        ],
      }),
      listAllRows(dataService, 'v_stock_lots', {
        order: [
          ['received_at', true],
          ['lot_id', true],
          ['location_id', true],
        ],
      }),
      dataService.list('storage_locations', {
        filters: [['is_active', 'eq', true]],
        order: [['sort_order', true]],
      }),
      listAllRows(dataService, 'v_fg_stock_summary', {
        order: [
          ['sku_code', true],
          ['sku_id', true],
        ],
      }),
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
    range: { kind: 'all' },
  };

  const locationRow = element('select', { attributes: { 'aria-label': 'พื้นที่จัดเก็บ' } });
  const searchInput = element('input', {
    attributes: {
      type: 'search',
      placeholder: 'ค้นหารหัส ชื่อ หรือเลข Lot',
      'aria-label': 'ค้นหาสต็อก',
    },
  });
  const rangeSelect = element(
    'select',
    { attributes: { 'aria-label': 'วันที่รับเข้าคลัง' } },
    RANGE_OPTIONS.map(({ kind, label }) =>
      element('option', { text: label, attributes: { value: kind } })
    )
  );
  const fromInput = element('input', {
    attributes: { type: 'date', 'aria-label': 'ตั้งแต่วันที่' },
  });
  const toInput = element('input', { attributes: { type: 'date', 'aria-label': 'ถึงวันที่' } });
  const customRange = element('div', { className: 'field-grid', attributes: { hidden: true } }, [
    fromInput,
    toInput,
  ]);
  const pagination = createListPagination(() => render());
  const statsRow = element('div', { className: 'stat-grid' });
  const listElement = element('div', { className: 'list' });

  const materialFilterBlock = element('div', { className: 'stock-date-filter' }, [
    element('label', { className: 'field' }, [
      element('span', { className: 'field-label', text: 'วันที่รับเข้าคลัง' }),
      rangeSelect,
    ]),
  ]);

  const render = () => {
    rangeSelect.value = state.range.kind;
    customRange.hidden = state.range.kind !== 'custom' || state.tab === 'fg';
    materialFilterBlock.hidden = state.tab === 'fg';
    locationRow.value = state.locationId ?? '';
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

  const renderMaterials = () => {
    const withinRange = receivedWithin(
      state.range.kind === 'custom'
        ? { ...state.range, from: fromInput.value, to: toInput.value }
        : state.range
    );
    const lotsByMaterial = {};
    for (const lot of tabLots()) {
      if (state.locationId && lot.location_id !== state.locationId) continue;
      if (!withinRange(lot.received_at)) continue;
      (lotsByMaterial[lot.material_id] ??= []).push(lot);
    }
    const inTab = materials.filter((material) =>
      state.tab === 'wip'
        ? Boolean(lotsByMaterial[material.material_id]?.length)
        : tabForCategory(material.category_code) === state.tab
    );
    const visible = inTab.filter((material) => {
      const materialLots = lotsByMaterial[material.material_id] ?? [];
      const filtered = state.locationId || state.range.kind !== 'all';
      if (filtered && !materialLots.length) return false;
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
            statTile('รายการในทะเบียน', inTab.length, 'var(--color-teal)'),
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
    const displayed = pagination.slice(visible);
    replaceChildren(
      listElement,
      displayed.length
        ? displayed.map((material) =>
            renderMaterialCard(material, lotsByMaterial[material.material_id] ?? [])
          )
        : [emptyState(stockResult.ok ? 'ไม่พบสารตามตัวกรอง' : stockResult.errorMessage)]
    );
  };

  const renderMaterialCard = (material, materialLots) => {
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
    return element(
      'div',
      {
        className: 'card stock-record',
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
              text: `คงเหลือ ${quantityText(
                sortedLots.reduce((total, lot) => total + Number(lot.quantity), 0),
                material.stock_unit
              )} · ${sortedLots.length} Lot`,
            }),
          ]),
          element(
            'div',
            { className: 'chip-choices', style: { 'justify-content': 'flex-end' } },
            chips
          ),
        ]),
        lotDetails(sortedLots, (lot) => lotRow(lot, material.stock_unit)),
      ]
    );
  };

  const lotDetails = (rows, renderLot) =>
    rows.length
      ? element('details', { className: 'stock-lots' }, [
          element('summary', { text: `ดูล็อต (${rows.length})` }),
          ...rows.map(renderLot),
        ])
      : null;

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
      (row) =>
        fgLots.some((lot) => lot.sku_id === row.sku_id) ||
        (!state.locationId && row.current_quantity > 0)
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
    const query = state.search.trim().toLowerCase();
    const waitingLots = lots.filter(
      (lot) =>
        lot.lot_kind === 'wip_fg' &&
        (!state.locationId || lot.location_id === state.locationId) &&
        `${lot.lot_number} ${lot.sku_code}`.toLowerCase().includes(query)
    );
    const displayed = pagination.slice([
      ...visible.map((row) => ({ row })),
      ...waitingLots.map((lot) => ({ lot })),
    ]);
    replaceChildren(
      listElement,
      displayed.length
        ? displayed.map(({ row, lot }) => {
            if (lot) {
              return element('div', { className: 'card stock-record' }, [
                statusChip('รอแพ็ค (WIP-FG)', 'purple'),
                lotRow(
                  lot,
                  null,
                  `${lot.sku_code} · ${formatFgQuantity(levelsBySku[lot.sku_id], lot.quantity)}`
                ),
              ]);
            }
            const levels = levelsBySku[row.sku_id];
            const skuLots = fgLots.filter((lot) => lot.sku_id === row.sku_id);
            return element('div', { className: 'card stock-record' }, [
              element('div', { className: 'card-row' }, [
                element('div', { className: 'list-item-main' }, [
                  element('span', {
                    className: 'list-item-title',
                    text: `${row.sku_code} ${row.sku_name}${row.customer_name ? ` · ${row.customer_name}` : ''}`,
                  }),
                  element('span', {
                    className: 'list-item-meta',
                    text: state.locationId
                      ? `คงเหลือในพื้นที่ ${formatFgQuantity(
                          levels,
                          skuLots.reduce((total, lot) => total + Number(lot.quantity), 0)
                        )}`
                      : `รวม ${formatFgQuantity(levels, row.current_quantity)} · พร้อมส่ง ${formatFgQuantity(levels, row.ready_quantity)} · รอ QC ${formatFgQuantity(levels, row.hold_quantity)}`,
                  }),
                ]),
                statusChip('คลัง FG', 'gold'),
              ]),
              lotDetails(skuLots, (lot) =>
                lotRow(lot, null, formatFgQuantity(levels, lot.quantity))
              ),
            ]);
          })
        : [emptyState(fgResult.ok ? 'ไม่พบสินค้า FG ตามตัวกรอง' : fgResult.errorMessage)]
    );
  };

  const applyFilters = () => {
    pagination.reset();
    render();
  };
  const occupiedLocations = new Set(
    lots
      .filter(
        (lot) => matchesTab(lot, state.tab) || (state.tab === 'fg' && lot.lot_kind === 'wip_fg')
      )
      .map((lot) => lot.location_id)
  );
  locationRow.append(
    element('option', { text: 'ทุกพื้นที่', attributes: { value: '' } }),
    ...(locationResult.data ?? [])
      .filter(({ id }) => occupiedLocations.has(id))
      .map(({ id, name }) => element('option', { text: name, attributes: { value: id } }))
  );
  locationRow.addEventListener('change', () => {
    state.locationId = locationRow.value || null;
    applyFilters();
  });
  rangeSelect.addEventListener('change', () => {
    state.range = { kind: rangeSelect.value };
    applyFilters();
  });
  [fromInput, toInput].forEach((input) => input.addEventListener('change', applyFilters));
  searchInput.addEventListener('input', () => {
    state.search = searchInput.value;
    applyFilters();
  });
  const profile = context.sessionStore.getState().profile;
  const stockPath = state.tab === 'packaging' ? '/stock/packaging' : '/stock';
  const addPath = state.tab === 'packaging' ? '/stock/packaging/new' : '/stock/rm/new';
  const canAdd =
    ['raw_material', 'packaging'].includes(state.tab) &&
    canWrite(position, 'materials') &&
    roleMenuAllows(profile, stockPath, 'add') &&
    roleMenuAllows(profile, '/settings/data/materials', 'add');

  container.append(
    subHeader({
      search: searchInput,
      title: {
        raw_material: 'สต็อกสาร RM',
        wip: 'สต็อกสาร WIP',
        packaging: 'สต็อก Packaging',
        fg: 'สต็อก FG',
      }[state.tab],
      eyebrow: 'คลังกลางโรงงาน',
      backHref: '#/',
      actions: [
        canAdd
          ? element('a', {
              className: 'button is-primary is-compact',
              text: state.tab === 'packaging' ? '+ เพิ่มบรรจุภัณฑ์' : '+ เพิ่มสาร RM',
              attributes: { href: `#${addPath}` },
            })
          : null,
      ],
    }),
    pageBody([
      statsRow,
      element(
        'section',
        { className: 'stock-filter-bar', attributes: { 'aria-label': 'ตัวกรองสต็อก' } },
        [
          element('label', { className: 'field' }, [
            element('span', { className: 'field-label', text: 'พื้นที่จัดเก็บ' }),
            locationRow,
          ]),
          materialFilterBlock,
          element('div', { className: 'stock-filter-actions' }, [
            element('button', {
              className: 'button is-compact',
              text: 'ล้างตัวกรอง',
              attributes: { type: 'button' },
              on: {
                click: () => {
                  state.locationId = null;
                  state.range = { kind: 'all' };
                  fromInput.value = '';
                  toInput.value = '';
                  applyFilters();
                },
              },
            }),
          ]),
          customRange,
        ]
      ),
      listElement,
      pagination.footer,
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
