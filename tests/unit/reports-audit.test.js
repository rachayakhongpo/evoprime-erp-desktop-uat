/** เทสต์เฟส 4 PR #24: สรุปรายงาน 5 แบบ + ไฟล์ Excel · audit (ช่องที่เปลี่ยน · อุปกรณ์) · Google Drive hook */
import { strFromU8, unzipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import {
  buildReportWorkbook,
  defaultRange,
  summarizeMovements,
  summarizeOnTime,
  summarizeProduction,
  summarizeQcCauses,
  summarizeUsage,
} from '../../src/modules/reports/report-helpers.js';
import { changedFields, describeDevice } from '../../src/modules/audit/audit-helpers.js';
import { copyMonthFilesToDrive } from '../../src/shared/api/drive-hooks.js';

describe('รายงานผลิต', () => {
  it('รวมต่อเดือน · Yield = ผลิตได้ ÷ เป้า', () => {
    expect(
      summarizeProduction([
        {
          closed_at: '2026-11-05T10:00:00Z',
          target_units: 15000,
          produced_units: 14775,
          waste_line_count: 1,
        },
        {
          closed_at: '2026-11-20T10:00:00Z',
          target_units: 15000,
          produced_units: 14775,
          waste_line_count: 0,
        },
        {
          closed_at: '2026-12-01T10:00:00Z',
          target_units: 10000,
          produced_units: 9000,
          waste_line_count: 2,
        },
      ])
    ).toEqual([
      {
        month: '2026-11',
        batch_count: 2,
        target_units: 30000,
        produced_units: 29550,
        waste_lines: 1,
        yield_percent: 98.5,
      },
      {
        month: '2026-12',
        batch_count: 1,
        target_units: 10000,
        produced_units: 9000,
        waste_lines: 2,
        yield_percent: 90,
      },
    ]);
  });
});

describe('ส่งตรงเวลา', () => {
  it('% ตรงเวลา + ช้าเฉลี่ย · ลูกค้าที่แย่สุดขึ้นก่อน', () => {
    const rows = summarizeOnTime([
      { customer_name: 'ก', late_days: 0 },
      { customer_name: 'ก', late_days: 3 },
      { customer_name: 'ข', late_days: 0 },
      { customer_name: 'ก', late_days: 1 },
    ]);
    expect(rows[0]).toEqual({
      customer_name: 'ก',
      delivered: 3,
      on_time: 1,
      late: 2,
      late_days_total: 4,
      on_time_percent: 33.3,
      average_late_days: 2,
    });
    expect(rows[1]).toMatchObject({
      customer_name: 'ข',
      on_time_percent: 100,
      average_late_days: 0,
    });
  });
});

describe('สต็อก / ใช้สาร / QC', () => {
  it('สต็อกเคลื่อนไหวรวมต่อรายการ+ชนิด', () => {
    const rows = summarizeMovements([
      { item_code: 'M-0001', unit: 'kg', movement_type: 'receive', quantity: 100 },
      { item_code: 'M-0001', unit: 'kg', movement_type: 'issue', quantity: 40.5 },
      { item_code: 'M-0001', unit: 'kg', movement_type: 'issue', quantity: 10 },
    ]);
    expect(rows).toEqual([
      {
        item_code: 'M-0001',
        item_name: undefined,
        unit: 'kg',
        by_type: { receive: 100, issue: 50.5 },
        count: 3,
      },
    ]);
  });
  it('ใช้สารจริง vs สูตร: ต่างเกิน ±2% = ต้องดู · เรียงต่างมากก่อน', () => {
    const rows = summarizeUsage([
      { material_code: 'M-0001', unit: 'kg', target_quantity: 122.4, actual_quantity: 122.9 },
      { material_code: 'M-0001', unit: 'kg', target_quantity: 122.4, actual_quantity: 122.4 },
      { material_code: 'M-0002', unit: 'kg', target_quantity: 10, actual_quantity: 10.5 },
    ]);
    expect(rows[0]).toMatchObject({
      material_code: 'M-0002',
      difference: 0.5,
      difference_percent: 5,
      needs_review: true,
    });
    expect(rows[1]).toMatchObject({
      material_code: 'M-0001',
      batches: 2,
      target_quantity: 244.8,
      actual_quantity: 245.3,
      difference_percent: 0.2,
      needs_review: false,
    });
  });
  it('QC ไม่ผ่านตามสาเหตุ · ไม่มีหัวข้อ = อื่น ๆ', () => {
    expect(
      summarizeQcCauses([
        { failed_items: ['สี', 'กลิ่น'] },
        { failed_items: ['สี'] },
        { failed_items: [] },
      ])
    ).toEqual([
      { cause: 'สี', count: 2 },
      { cause: 'กลิ่น', count: 1 },
      { cause: 'อื่น ๆ (ดูหมายเหตุ)', count: 1 },
    ]);
  });
  it('Excel ทุกรายงานมีชีตสรุป + รายละเอียด + ช่วงเวลา', () => {
    const range = { start: '2026-11-01', end: '2026-11-30' };
    const data = { batches: [], waste: [], deliveries: [], movements: [], usage: [], failures: [] };
    for (const [kind, sheetName] of [
      ['production', 'สรุปต่อเดือน'],
      ['delivery', 'ตรงเวลาต่อลูกค้า'],
      ['stock', 'สรุปต่อรายการ'],
      ['usage', 'สรุปต่อสาร'],
      ['qc', 'ตามสาเหตุ'],
    ]) {
      const workbook = strFromU8(
        unzipSync(buildReportWorkbook(kind, data, range))['xl/workbook.xml']
      );
      expect(workbook).toContain(`name="${sheetName}"`);
      expect(workbook).toContain('name="ช่วงเวลา"');
    }
    expect(() => buildReportWorkbook('x', data, range)).toThrow();
    expect(defaultRange('2026-12-02')).toEqual({ start: '2026-12-01', end: '2026-12-02' });
  });
});

describe('audit log', () => {
  it('ช่องที่เปลี่ยน (ไม่นับช่องระบบ)', () => {
    expect(
      changedFields(
        { price: 100, note: 'a', updated_at: '1' },
        { price: 120, note: 'a', updated_at: '2' }
      )
    ).toEqual([{ field: 'price', before: '100', after: '120' }]);
    expect(changedFields(null, { name: 'ก', notes: null }).map((row) => row.field)).toEqual([
      'name',
    ]);
    expect(changedFields({ name: 'ก' }, null)).toEqual([
      { field: 'name', before: 'ก', after: '—' },
    ]);
    expect(changedFields({ tags: ['a'] }, { tags: ['a', 'b'] })[0].after).toBe('["a","b"]');
  });
  it.each([
    [
      'Mozilla/5.0 (Linux; Android 14; SM-A546E) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36',
      'Android 14 · Chrome',
    ],
    [
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 Version/17.5 Mobile/15E148 Safari/604.1',
      'iPhone iOS 17.5 · Safari',
    ],
    [
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36 Edg/131.0',
      'Windows · Edge',
    ],
    [null, 'ระบบ'],
  ])('%s → %s', (agent, expected) => expect(describeDevice(agent)).toBe(expected));
});

describe('Google Drive hook', () => {
  it('เรียก drive-sync ด้วยวันที่ 1 ของเดือน · ล้มไม่ throw', async () => {
    const calls = [];
    const ok = await copyMonthFilesToDrive(
      {
        invokeFunction: async (name, body) => (
          calls.push([name, body]),
          { ok: true, data: { folder_url: 'u', uploaded: 5 } }
        ),
      },
      '2026-11'
    );
    expect(calls).toEqual([['drive-sync', { period_month: '2026-11-01' }]]);
    expect(ok).toEqual({ ok: true, folderUrl: 'u', uploaded: 5 });
    expect(
      await copyMonthFilesToDrive(
        { invokeFunction: async () => ({ ok: false, errorMessage: 'x' }) },
        '2026-11'
      )
    ).toEqual({ ok: false, errorMessage: 'x' });
    expect(
      (
        await copyMonthFilesToDrive(
          {
            invokeFunction: async () => {
              throw new Error('net');
            },
          },
          '2026-11'
        )
      ).ok
    ).toBe(false);
  });
});
