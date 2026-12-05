/** เทสต์เฟส 4 PR #23: ค้นหากลาง · สแกน QR → เปิดหน้า · แท็ก · ป้าย QR หลายป้ายต่อแผ่น · สร้างกลุ่ม LINE ใหม่ */
import { describe, expect, it } from 'vitest';
import {
  ENTITY_LABELS,
  exactSingleMatch,
  groupResults,
  parseScannedText,
} from '../../src/modules/search/search-helpers.js';
import { normalizeTag } from '../../src/shared/ui/tag-editor.js';
import { buildSheets, SHEET_LAYOUTS } from '../../src/modules/trace/qr-labels-page.js';
import { groupCodeFor } from '../../src/modules/settings/notification-settings-page.js';
import { readFileSync } from 'node:fs';

describe('ค้นหากลาง', () => {
  it('จัดกลุ่มตามชนิด (Lot ก่อน) · ชนิดที่ไม่มีผลไม่แสดง', () => {
    const groups = groupResults([
      { entity_type: 'billing_note', title: 'BN-2026-0001' },
      { entity_type: 'lot', title: 'FG-2611-004-01' },
      { entity_type: 'lot', title: 'FG-2611-004-02' },
    ]);
    expect(groups.map((group) => [group.label, group.rows.length])).toEqual([
      ['Lot', 2],
      ['ใบวางบิล', 1],
    ]);
  });
  it('ทุกชนิดใน global_search มีชื่อกลุ่ม', () => {
    // entity_table() ล่าสุด (ชุด 27 เพิ่ม invoice/receipt)
    const sql = readFileSync(
      new URL(
        '../../supabase/migrations/202612211000_accounting_levels_payment_approval.sql',
        import.meta.url
      ),
      'utf8'
    );
    const body = sql.slice(sql.indexOf('function public.entity_table'));
    const types = [
      ...body.slice(0, body.indexOf('$$;')).matchAll(/when '([a-z_]+)' then '[a-z_]+'/g),
    ].map((match) => match[1]);
    expect(types.length).toBe(18);
    expect(Object.keys(ENTITY_LABELS).sort()).toEqual(types.sort());
  });
  it('ตรงทั้งคำรายการเดียว → เปิดเลย', () => {
    expect(exactSingleMatch([{ match_rank: 0, link: '#/x' }, { match_rank: 2 }])).toEqual({
      match_rank: 0,
      link: '#/x',
    });
    expect(exactSingleMatch([{ match_rank: 0 }, { match_rank: 0 }])).toBeNull();
    expect(exactSingleMatch([{ match_rank: 1 }])).toBeNull();
  });
});

describe('สแกน QR', () => {
  it.each([
    ['https://erp.example.com/#/stock/lots/abc', { hash: '#/stock/lots/abc' }],
    ['#/billing/x', { hash: '#/billing/x' }],
    ['FG-2611-004-01#C12/66', { query: 'FG-2611-004-01' }],
    [' M-0017-2611-004 ', { query: 'M-0017-2611-004' }],
    ['BN-2026-0003', { query: 'BN-2026-0003' }],
  ])('%s', (text, expected) => expect(parseScannedText(text)).toEqual(expected));
});

describe('แท็ก', () => {
  it.each([
    ['  #ด่วน  มาก ', 'ด่วน มาก'],
    ['รอ COA', 'รอ COA'],
    ['a,b', 'a b'],
    ['   ', null],
    ['ก'.repeat(31), null],
  ])('%j → %j', (input, expected) => expect(normalizeTag(input)).toBe(expected));
});

describe('ป้าย QR หลายป้ายต่อแผ่น', () => {
  it('จำนวนป้ายต่อรายการ + แบ่งแผ่น', () => {
    const sheets = buildSheets(
      [
        { code: 'A', copies: 3 },
        { code: 'B', copies: 3 },
      ],
      4
    );
    expect(sheets.map((sheet) => sheet.map((item) => item.code).join(''))).toEqual(['AAAB', 'BB']);
    expect(buildSheets([{ code: 'A', copies: 0 }], 24)).toHaveLength(1);
    expect(SHEET_LAYOUTS.small.perSheet).toBe(24);
    expect(
      buildSheets(
        Array.from({ length: 25 }, (_, index) => ({ code: `L${index}`, copies: 1 })),
        24
      ).map((sheet) => sheet.length)
    ).toEqual([24, 1]);
  });
});

describe('สร้างกลุ่ม LINE ใหม่', () => {
  it('code ตามรูปแบบฐานข้อมูล (a-z _)', () => {
    expect(groupCodeFor('ERP-Accounting')).toBe('custom_accounting');
    expect(groupCodeFor('ERP-บัญชี', 1700000000000)).toMatch(/^custom_[a-z]+$/);
    expect(groupCodeFor('ERP-บัญชี', 1700000000000)).toMatch(/^[a-z_]+$/);
  });
});
