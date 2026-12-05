/** เทสต์ชุด 25: R&D พัฒนาสูตร (คำนวณแบบ v1 · กรอก 3 แบบ · ปุ่ม · งาน) + คำตอบ PR #31 ใบเสนอราคา — ข้อมูลตัวอย่าง */
import { describe, expect, it } from 'vitest';
import { buildRdTasks } from '../../src/app/my-tasks/rd-tasks.js';
import { quotationActions } from '../../src/modules/quotations/quotation-helpers.js';
import {
  bomOutputUnits,
  deductionGrams,
  gramsFromInput,
  inputFromGrams,
  pricePerKgFromStockUnit,
  projectsForTab,
  rdProjectActions,
  readTrialRows,
  trialRowCalc,
  trialSummary,
} from '../../src/modules/rd/rd-helpers.js';
import { deductionSourceLabel } from '../../src/modules/warehouse/bom-deduction-helpers.js';
import { canWrite } from '../../src/shared/constants/write-permissions.js';

describe('ใบเสนอราคา — คำตอบ PR #31', () => {
  const draft = {
    status: 'draft',
    effective_status: 'draft',
    price_approval_status: 'not_required',
  };

  it('ข้อ 1: วางแผนทำร่างได้ แต่ส่ง/ยืนยัน/ยกเลิกไม่ได้', () => {
    expect(canWrite('planner', 'quotations')).toBe(true);
    expect(canWrite('planner', 'quotations_manage')).toBe(false);
    // ชุด 27: ทำ/ส่ง = หัวหน้าบัญชี · พนักงานบัญชีดูอย่างเดียว
    expect(canWrite('chief_accountant', 'quotations_manage')).toBe(true);
    expect(canWrite('finance', 'quotations_manage')).toBe(false);
    expect(canWrite('finance', 'quotations')).toBe(false);
    expect(canWrite('finance', 'quotations_view')).toBe(true);
    expect(quotationActions(draft, { isExecutive: false, canManage: false })).toMatchObject({
      edit: true,
      send: false,
      cancel: false,
      copy: true,
    });
    const sent = { status: 'sent', effective_status: 'sent' };
    expect(quotationActions(sent, { isExecutive: false, canManage: false }).confirm).toBe(false);
    expect(quotationActions(sent, { isExecutive: false, canManage: true }).confirm).toBe(true);
  });

  it('ข้อ 3: คัดลอกได้ทุกสถานะ (รวมหมดอายุ)', () => {
    const expired = { status: 'sent', effective_status: 'expired' };
    expect(quotationActions(expired, { isExecutive: false }).copy).toBe(true);
    expect(quotationActions(expired, { isExecutive: false }).confirm).toBe(false);
  });

  it('ข้อ 4: อัปเดตราคาตกลง = ผู้บริหาร + ใบที่ลูกค้ายืนยันแล้ว', () => {
    const confirmed = { status: 'confirmed', effective_status: 'confirmed' };
    expect(quotationActions(confirmed, { isExecutive: true }).applyPrices).toBe(true);
    expect(quotationActions(confirmed, { isExecutive: false }).applyPrices).toBe(false);
    expect(quotationActions(draft, { isExecutive: true }).applyPrices).toBe(false);
  });
});

describe('R&D — คำนวณสูตรทดลองแบบ v1', () => {
  it('กรอก กรัม / % / mg สลับกัน (เก็บเป็นกรัมต่อซอง)', () => {
    expect(gramsFromInput('25', 'percent', 10)).toBe(2.5);
    expect(gramsFromInput('250', 'mg', 10)).toBe(0.25);
    expect(gramsFromInput('2.5', 'g', 10)).toBe(2.5);
    expect(gramsFromInput('', 'g', 10)).toBeNull();
    expect(inputFromGrams(2.5, 'percent', 10)).toBe(25);
    expect(inputFromGrams(0.25, 'mg', 10)).toBe(250);
    expect(inputFromGrams(null, 'g', 10)).toBe('');
  });

  it('แต่ละแถว: % และต้นทุนต่อซอง', () => {
    expect(trialRowCalc({ grams: 2.5, pricePerKg: 800 }, 10)).toEqual({
      percent: 25,
      costPerSachet: 2,
      missingPrice: false,
    });
    expect(trialRowCalc({ grams: 1, pricePerKg: '' }, 10).missingPrice).toBe(true);
  });

  it('สรุปทั้งสูตร (ตรงกับเทสต์ฐานข้อมูล 99y รอบ 2)', () => {
    const summary = trialSummary(
      [
        { grams: 6.5, pricePerKg: 130, group: 'Active' },
        { grams: 3.5, pricePerKg: 400, group: 'Inactive' },
      ],
      { sachetGrams: 10, produceQuantity: 1000, lossPercent: 2, markupPercent: 25 }
    );
    expect(summary).toMatchObject({
      totalGrams: 10,
      percentTotal: 100,
      missingGrams: 0,
      isComplete: true,
      costPerSachet: 2.245,
      pricePerSachet: 2.8063,
      totalProduceGrams: 10200,
      totalCost: 2289.9,
      missingPriceCount: 0,
    });
    expect(summary.groupGrams).toEqual({ Active: 6.5, Inactive: 3.5 });
    const short = trialSummary([{ grams: 9, pricePerKg: null }], { sachetGrams: 10 });
    expect(short).toMatchObject({ isComplete: false, missingGrams: 1, missingPriceCount: 1 });
  });

  it('ราคา/kg จากราคาต่อหน่วยสต็อก', () => {
    expect(pricePerKgFromStockUnit(0.8, 'g')).toBe(800);
    expect(pricePerKgFromStockUnit(130, 'kg')).toBe(130);
    expect(pricePerKgFromStockUnit(0.001, 'mg')).toBe(1000);
    expect(pricePerKgFromStockUnit(100, 'l', 1.25)).toBe(80);
    expect(pricePerKgFromStockUnit(5, 'pcs')).toBeNull();
    expect(pricePerKgFromStockUnit(null, 'kg')).toBeNull();
  });

  it('BOM จาก Batch · จำนวนเบิกทดลอง', () => {
    expect(bomOutputUnits(100, 10)).toBe(10000);
    expect(bomOutputUnits(50, 3)).toBe(16666);
    expect(bomOutputUnits(0, 10)).toBe(0);
    expect(deductionGrams(6.5, 200, 2)).toBe(1326);
  });

  it('อ่านแถวสูตร: แถวว่างข้าม · ต้องมีสาร/ชื่อ + ปริมาณ', () => {
    expect(
      readTrialRows([
        { group: 'Active', materialId: 'm1', grams: 2.5, pricePerKg: '' },
        { materialId: '', freeName: '', grams: 0 },
        { group: 'Flavor', freeName: ' กลิ่นส้มทดลอง ', grams: 0.1, pricePerKg: '1000' },
      ])
    ).toEqual({
      items: [
        {
          group_name: 'Active',
          material_id: 'm1',
          free_name: null,
          supplier_name: null,
          grams_per_sachet: 2.5,
          price_per_kg: null,
          notes: null,
        },
        {
          group_name: 'Flavor',
          material_id: null,
          free_name: 'กลิ่นส้มทดลอง',
          supplier_name: null,
          grams_per_sachet: 0.1,
          price_per_kg: 1000,
          notes: null,
        },
      ],
      errorMessage: null,
    });
    expect(readTrialRows([{ grams: 1 }]).errorMessage).toBe(
      'รายการที่ 1: เลือกสาร หรือพิมพ์ชื่อชั่วคราว'
    );
    expect(
      readTrialRows([{ materialId: 'm1', grams: '' }, { materialId: 'm2' }]).errorMessage
    ).toBe('รายการที่ 1: กรอกปริมาณมากกว่า 0');
    expect(readTrialRows([]).errorMessage).toBe('เพิ่มสารอย่างน้อย 1 รายการ');
  });
});

describe('R&D — สิทธิ์ ปุ่ม แท็บ งานของฉัน', () => {
  it('เห็นเฉพาะ R&D/ผู้บริหาร', () => {
    expect(canWrite('rd', 'rd_projects')).toBe(true);
    expect(canWrite('executive', 'rd_projects')).toBe(true);
    for (const position of ['planner', 'warehouse', 'purchasing', 'finance', 'factory_manager'])
      expect(canWrite(position, 'rd_projects')).toBe(false);
  });

  it('ปุ่มตามสถานะ', () => {
    expect(rdProjectActions({ status: 'requested', trial_count: 0 })).toMatchObject({
      addTrial: true,
      approve: false,
      close: true,
    });
    expect(rdProjectActions({ status: 'trial', trial_count: 2 }).approve).toBe(true);
    expect(rdProjectActions({ status: 'customer_approved', trial_count: 2 })).toMatchObject({
      addTrial: false,
      changeStatus: false,
      approve: false,
      close: true,
    });
    expect(rdProjectActions({ status: 'closed', trial_count: 2 })).toMatchObject({
      edit: false,
      close: false,
      requestDeduction: false,
    });
  });

  it('แท็บ: กำลังดำเนินการ = ยังไม่อนุมัติ/ไม่ปิด', () => {
    const projects = [
      { status: 'requested' },
      { status: 'trial' },
      { status: 'customer_approved' },
      { status: 'closed' },
    ];
    expect(projectsForTab(projects, 'open')).toHaveLength(2);
    expect(projectsForTab(projects, 'closed')).toHaveLength(1);
    expect(projectsForTab(projects, 'all')).toHaveLength(4);
  });

  it('งานของฉัน: ขอพัฒนา · ใกล้กำหนด · BOM ร่างรอเปิดใช้', () => {
    const projects = [
      { id: 'a', document_number: 'RD-2026-0001', project_name: 'ผงส้ม', status: 'requested' },
      {
        id: 'b',
        document_number: 'RD-2026-0002',
        project_name: 'ผงชา',
        status: 'trial',
        due_date: '2026-12-05',
      },
      {
        id: 'c',
        document_number: 'RD-2026-0003',
        project_name: 'ผงโกโก้',
        status: 'customer_approved',
        bom_status: 'draft',
        bom_id: 'bom-1',
        sku_code: 'SKU-9',
        bom_version: 1,
        due_date: '2026-11-01',
      },
    ];
    const tasks = buildRdTasks('rd', { projects, todayKey: '2026-12-03' });
    expect(tasks.map((task) => task.key)).toEqual(['rd-requested', 'rd-due', 'rd-draft-bom']);
    expect(tasks[1].description).toContain('เหลือ 2 วัน');
    expect(tasks[2].href).toBe('#/settings/boms/bom-1');
    expect(buildRdTasks('planner', { projects, todayKey: '2026-12-03' })).toEqual([]);
  });

  it('ใบตัดสต็อค R&D ไม่มี SKU → แสดงเลขงาน + รอบ', () => {
    expect(deductionSourceLabel({ sku_code: 'SKU-01', sku_name: 'ผงส้ม' })).toBe('SKU-01 · ผงส้ม');
    expect(
      deductionSourceLabel({ sku_code: 'SKU-01', sku_name: 'ผงส้ม' }, { withName: false })
    ).toBe('SKU-01');
    expect(
      deductionSourceLabel({
        sku_code: null,
        rd_project_number: 'RD-2026-0001',
        rd_round_number: 2,
      })
    ).toBe('ทดลอง R&D RD-2026-0001 รอบ 2');
  });
});
