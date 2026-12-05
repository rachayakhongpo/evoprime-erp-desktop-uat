/** เทสต์ชุด 20: สลับมุมมองตำแหน่ง (เมนู/แถบเตือน/audit) + Dashboard ต่อฝ่าย (ช่วงวันที่ · ตัวเลข · กราฟ · Excel) */
import { strFromU8, unzipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import { canUseViewAs, viewAsBannerText, viewAsChoices } from '../../src/app/auth/view-as.js';
import { describeActor } from '../../src/modules/audit/audit-helpers.js';
import {
  dashboardsFor,
  DEPARTMENTS,
  formatValue,
  shortDayLabel,
  shortMonthLabel,
  taskPositionFor,
} from '../../src/modules/dashboard/dashboard-definitions.js';
import {
  buildDashboardWorkbook,
  chartBlocks,
  dateRangeFor,
  dayCount,
  kpiTiles,
  rangeLabel,
  thaiTodayKey,
} from '../../src/modules/dashboard/dashboard-helpers.js';
import { dashboardHref } from '../../src/modules/dashboard/dashboard-page.js';
import { POSITIONS } from '../../src/shared/constants/positions.js';

describe('สลับมุมมองตำแหน่ง', () => {
  it('สลับได้เฉพาะบัญชีผู้บริหาร (คำตอบ PR #26 ข้อ 1) · เลือกได้ทุกตำแหน่งอื่น', () => {
    expect(viewAsChoices('factory_manager')).toEqual([]);
    const executive = viewAsChoices('executive').map((choice) => choice.value);
    expect(executive).not.toContain('executive');
    expect(executive).toContain('finance');
    // ชุด 28: ไม่มี "ผู้พัฒนาระบบ" ให้เลือก (ไม่มีหน้าของตัวเอง)
    expect(executive).not.toContain('developer');
    expect(executive).toHaveLength(Object.keys(POSITIONS).length - 2);
    expect(canUseViewAs({ canSwitchRole: true, realPositionCode: 'executive' })).toBe(true);
    expect(canUseViewAs({ canSwitchRole: true, realPositionCode: 'factory_manager' })).toBe(false);
    expect(canUseViewAs({ canSwitchRole: false, realPositionCode: 'executive' })).toBe(false);
  });

  it('แถบเตือน + audit "ชื่อจริง (ในฐานะ X)"', () => {
    expect(viewAsBannerText({ viewingAs: 'warehouse', positionName: 'คลังสินค้า' })).toBe(
      'กำลังดูในฐานะ: คลังสินค้า'
    );
    expect(viewAsBannerText({ viewingAs: null })).toBeNull();
    expect(viewAsBannerText(null)).toBeNull();
    expect(describeActor('นภา', 'warehouse')).toBe('นภา (ในฐานะ คลังสินค้า)');
    expect(describeActor('นภา', null)).toBe('นภา');
    expect(describeActor(null, null)).toBe('ระบบ');
  });
});

describe('Dashboard: ฝ่ายที่เห็น', () => {
  it('ผู้บริหารทุกแท็บ · ผู้จัดการไม่มีการเงิน · ฝ่ายอื่นเฉพาะของตัวเอง · ผู้ช่วยไม่มี', () => {
    expect(dashboardsFor('executive')).toEqual([
      'overview',
      'planner',
      'purchasing',
      'warehouse',
      'qc',
      'production',
      'packing',
      'finance',
      'rd',
    ]);
    expect(dashboardsFor('factory_manager')).not.toContain('finance');
    expect(dashboardsFor('factory_manager')[0]).toBe('overview');
    expect(dashboardsFor('warehouse')).toEqual(['warehouse']);
    expect(dashboardsFor('finance')).toEqual(['finance']);
    expect(dashboardsFor('assistant')).toEqual([]);
    expect(dashboardsFor(null)).toEqual([]);
    expect(taskPositionFor('qc', 'executive')).toBe('qc');
    expect(taskPositionFor('overview', 'factory_manager')).toBe('factory_manager');
  });

  it('ทุกฝ่ายมีตัวเลขใหญ่ และกราฟ 2-5 อัน', () => {
    for (const [key, definition] of Object.entries(DEPARTMENTS)) {
      expect(definition.kpis.length, key).toBeGreaterThanOrEqual(4);
      expect(definition.charts.length, key).toBeGreaterThanOrEqual(2);
      expect(definition.charts.length, key).toBeLessThanOrEqual(5);
    }
  });
});

describe('Dashboard: ช่วงวันที่', () => {
  const today = '2026-12-02';
  it('วันนี้ / 7 วัน / เดือนนี้ / กำหนดเอง', () => {
    expect(dateRangeFor('today', today)).toEqual({ start: today, end: today });
    expect(dateRangeFor('7d', today)).toEqual({ start: '2026-11-26', end: today });
    expect(dayCount(dateRangeFor('7d', today))).toBe(7);
    expect(dateRangeFor('month', today)).toEqual({ start: '2026-12-01', end: today });
    expect(dateRangeFor('custom', today, { start: '2026-11-01', end: '2026-11-30' })).toEqual({
      start: '2026-11-01',
      end: '2026-11-30',
    });
    // กลับด้าน = สลับ · ไม่ครบ = 7 วัน
    expect(dateRangeFor('custom', today, { start: '2026-11-30', end: '2026-11-01' }).start).toBe(
      '2026-11-01'
    );
    expect(dateRangeFor('custom', today, { start: 'x' })).toEqual({
      start: '2026-11-26',
      end: today,
    });
    expect(dateRangeFor('7d', '2026-03-03').start).toBe('2026-02-25');
  });

  it('ป้ายไทย + วันที่ไทย (UTC+7) + ลิงก์', () => {
    expect(rangeLabel({ start: today, end: today })).toBe('2/12/2569');
    expect(rangeLabel({ start: '2026-11-26', end: today })).toBe('26/11/2569 – 2/12/2569');
    expect(shortDayLabel('2026-12-02')).toBe('2 ธ.ค.');
    expect(shortMonthLabel('2026-11')).toBe('พ.ย. 69');
    expect(thaiTodayKey(new Date('2026-12-01T18:30:00Z'))).toBe('2026-12-02');
    expect(dashboardHref('qc', '7d')).toBe('#/dashboard/qc/7d');
    expect(dashboardHref('qc', 'custom', { start: '2026-11-01', end: '2026-11-30' })).toBe(
      '#/dashboard/qc/custom/2026-11-01/2026-11-30'
    );
  });
});

describe('Dashboard: ตัวเลข + กราฟ จากผลฐานข้อมูล', () => {
  it('ตัวเลขใหญ่: รูปแบบ · เน้นสีงานค้าง > 0 · null = — · ซ่อนกำไรเมื่อไม่มีสิทธิ์', () => {
    const tiles = kpiTiles('overview', {
      kpis: {
        produced_units: 14775,
        shipped_units: 0,
        average_yield: 98.5,
        total_pending: 3,
        sales: null,
        gross_profit: null,
      },
    });
    expect(tiles.map((tile) => tile.key)).toEqual([
      'produced_units',
      'shipped_units',
      'average_yield',
      'total_pending',
    ]);
    expect(tiles[0].text).toBe('14,775');
    expect(tiles[2].text).toBe('98.5%');
    expect(tiles[3].isAlert).toBe(true);
    const executive = kpiTiles('overview', { kpis: { sales: 125000, gross_profit: 40000.5 } });
    expect(executive.find((tile) => tile.key === 'gross_profit').text).toBe('40,000.50');
    expect(executive.find((tile) => tile.key === 'produced_units').text).toBe('—');
    expect(formatValue(1, 'yesNo')).toBe('ปิดแล้ว');
    expect(formatValue(-1.5, 'signedPercent')).toBe('-1.5%');
    expect(formatValue(2.94, 'signedPercent')).toBe('+2.94%');
  });

  it('กราฟ: แปลงป้ายไทย · กราฟกำไรว่าง (ไม่ใช่ผู้บริหาร) = ซ่อน', () => {
    const planner = chartBlocks('planner', {
      charts: {
        orders_by_status: [
          { key: 'draft', value: 2 },
          { key: 'in_production', value: 5 },
        ],
        schedule_next_7_days: [{ key: '2026-12-02', value: 3 }],
      },
    });
    expect(planner[0].rows).toEqual([
      { label: 'ร่าง', value: 2 },
      { label: 'กำลังผลิต', value: 5 },
    ]);
    expect(planner[1].rows[0].label).toBe('2 ธ.ค.');
    expect(planner[2].rows).toEqual([]);
    const overview = chartBlocks('overview', { charts: { profit_by_sku: [] } });
    expect(overview.map((chart) => chart.key)).not.toContain('profit_by_sku');
    expect(chartBlocks('qc', null).every((chart) => chart.rows.length === 0)).toBe(true);
  });

  it('Excel: ชีตสรุป + ชีตต่อกราฟ + งานค้าง', () => {
    const tiles = kpiTiles('qc', { kpis: { passed: 9, failed: 1, pass_rate: 90 } });
    const charts = chartBlocks('qc', {
      charts: { failed_by_checkpoint: [{ key: 'receiving', value: 1 }] },
    });
    const bytes = buildDashboardWorkbook({
      title: 'QC',
      periodLabel: '2/12/2569',
      viewerName: 'ผู้ทดสอบ',
      tiles,
      charts,
      tasks: [{ title: 'ตรวจ QC รับเข้า 2 Lot', description: 'M-0001' }],
    });
    const files = unzipSync(bytes);
    const workbook = strFromU8(files['xl/workbook.xml']);
    expect(workbook).toContain('name="สรุป"');
    expect(workbook).toContain('name="งานค้าง"');
    expect(workbook.match(/<sheet /g)).toHaveLength(1 + charts.length + 1);
    const summary = strFromU8(files['xl/worksheets/sheet1.xml']);
    expect(summary).toContain('% ผ่าน');
    expect(summary).toContain('90.0%'.replace('.0', ''));
    const checkpointSheet = strFromU8(files['xl/worksheets/sheet3.xml']);
    expect(checkpointSheet).toContain('รับเข้า');
  });
});
