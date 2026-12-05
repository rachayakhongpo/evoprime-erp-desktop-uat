/** เทสต์การ์ด "งานของฉัน" กลุ่มข้อมูลหลักไม่ครบ — แต่ละตำแหน่งเห็นเฉพาะงานที่ตัวเองทำได้ */
import { describe, expect, it } from 'vitest';
import {
  buildMasterDataTasks,
  findIncompleteSkus,
  findMaterialsWithoutStandardPrice,
  summarizeExamples,
} from '../../src/app/my-tasks/master-data-tasks.js';

const DATA = {
  pendingProfiles: [{ id: 'p1', full_name: 'สมหญิง ใหม่' }],
  materialsWithoutStandardPrice: [{ code: 'M-0003' }, { code: 'M-0007' }],
  skusWithoutPackaging: [{ id: 's2', code: 'SKU-02' }],
  skusWithoutActiveBom: [{ id: 's2', code: 'SKU-02' }],
  draftBoms: [{ id: 'b9', version: 2, skus: { code: 'SKU-01' } }],
};
const keysFor = (position) => buildMasterDataTasks(position, DATA).map((task) => task.key);

describe('buildMasterDataTasks', () => {
  it('ผู้บริหาร: เห็นทุกงาน', () => {
    expect(keysFor('executive')).toEqual([
      'profile-p1',
      'materials-without-price',
      'skus-without-packaging',
      'draft-bom-b9',
      'skus-without-bom',
    ]);
  });
  it('จัดซื้อ: งานราคาสารเท่านั้น', () => {
    expect(keysFor('purchasing')).toEqual(['materials-without-price']);
  });
  it('วางแผน: งานหน่วยบรรจุ · R&D: งาน BOM', () => {
    expect(keysFor('planner')).toEqual(['skus-without-packaging']);
    expect(keysFor('rd')).toEqual(['draft-bom-b9', 'skus-without-bom']);
  });
  it('ฝ่ายผลิต: ไม่มีงานข้อมูลหลัก', () => {
    expect(keysFor('production')).toEqual([]);
  });
  it('การ์ดมีลิงก์ไปทำต่อ และคำอธิบายมีตัวอย่าง Code', () => {
    const task = buildMasterDataTasks('purchasing', DATA)[0];
    expect(task.title).toBe('สารยังไม่มีต้นทุนมาตรฐาน 2 รายการ');
    expect(task.description).toBe('M-0003, M-0007');
    expect(task.href).toBe('#/settings/data/materials');
  });
});

describe('ตัวช่วยหาข้อมูลไม่ครบ', () => {
  it('summarizeExamples: เกิน 3 ตัว บอกจำนวนที่เหลือ', () => {
    expect(summarizeExamples(['A', 'B', 'C', 'D', 'E'])).toBe('A, B, C และอีก 2');
  });
  it('findIncompleteSkus', () => {
    const skus = [{ id: 'a' }, { id: 'b' }];
    const result = findIncompleteSkus(
      skus,
      [{ sku_id: 'a' }],
      [
        { sku_id: 'a', status: 'active' },
        { sku_id: 'b', status: 'draft' },
      ]
    );
    expect(result.withoutPackaging).toEqual([{ id: 'b' }]);
    expect(result.withoutActiveBom).toEqual([{ id: 'b' }]);
  });
  it('findMaterialsWithoutStandardPrice: ราคาซื้อล่าสุดไม่นับเป็นราคามาตรฐาน', () => {
    const materials = [{ id: 'm1' }, { id: 'm2' }, { id: 'm3' }];
    const prices = [
      { material_id: 'm1', price_type: 'standard' },
      { material_id: 'm2', price_type: 'last_purchase' },
    ];
    expect(findMaterialsWithoutStandardPrice(materials, prices)).toEqual([
      { id: 'm2' },
      { id: 'm3' },
    ]);
  });
});
