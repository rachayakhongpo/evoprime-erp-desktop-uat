/**
 * เทสต์ว่าตารางสิทธิ์ฝั่งหน้าจอ (write-permissions.js) ตรงกับ policy ใน migration จริง
 * ถ้าแดง: มีคนแก้สิทธิ์ใน SQL หรือในไฟล์ JS ฝั่งเดียว → ปุ่มบนหน้าจอจะไม่ตรงกับที่ฐานข้อมูลอนุญาต
 */
import { readdirSync, readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { canWrite, WRITE_PERMISSIONS } from '../../src/shared/constants/write-permissions.js';

const MIGRATIONS = new URL('../../supabase/migrations/', import.meta.url);
const allSql = readdirSync(MIGRATIONS)
  .filter((name) => name.endsWith('.sql'))
  .map((name) => readFileSync(new URL(name, MIGRATIONS), 'utf8'))
  .join('\n');

const parsePositions = (text) => [...text.matchAll(/'([a-z_]+)'/g)].map((match) => match[1]).sort();

/** ตำแหน่งที่ "เพิ่มแถว" ได้ ตาม migration ต่อตาราง */
function insertPositionsFromSql() {
  const result = {};
  // แบบที่ 1: select pg_temp.create_standard_policies('table', reader, array['a', 'b'] ...)
  for (const match of allSql.matchAll(
    /create_standard_policies\('(\w+)',[\s\S]*?array\[([^\]]*)\]/g
  )) {
    result[match[1]] = parsePositions(match[2]);
  }
  // แบบที่ 2: create policy x_insert on public.table for insert to authenticated with check (public.has_position(...) [or ...])
  //   ชุด 27: ขึ้นบรรทัดใหม่ก่อน with check ได้ · มีเงื่อนไข "or ..." ต่อท้ายได้ (เช่น ผู้จัดการเพิ่มได้เฉพาะผู้รับเงินทั่วไป)
  for (const match of allSql.matchAll(
    /create policy \w+_insert on public\.(\w+)\s+for insert to authenticated\s+with check \(public\.has_position\(([^)]*)\)/g
  )) {
    result[match[1]] = parsePositions(match[2]);
  }
  for (const match of allSql.matchAll(
    /alter policy \w+_insert on public\.(\w+) with check \(public\.has_position\(([^)]*)\)/g
  )) {
    result[match[1]] = parsePositions(match[2]);
  }
  return result;
}

describe('WRITE_PERMISSIONS ตรงกับ migration', () => {
  const fromSql = insertPositionsFromSql();

  it('อ่าน policy จาก SQL ได้ครบตารางหลัก', () => {
    for (const table of [
      'materials',
      'customers',
      'skus',
      'boms',
      'production_orders',
      'plan_activities',
    ]) {
      expect(fromSql[table], table).toBeDefined();
    }
  });

  it.each(Object.keys(fromSql))('%s', (table) => {
    expect([...WRITE_PERMISSIONS[table]].sort()).toEqual(fromSql[table]);
  });

  it('profiles แก้ได้เฉพาะผู้บริหาร (policy update)', () => {
    expect(allSql).toMatch(
      /create policy profiles_update_by_executive[\s\S]*?has_position\('executive'\)/
    );
    expect(WRITE_PERMISSIONS.profiles).toEqual(['executive']);
  });

  it('canWrite: ตัวอย่าง + ข้อมูลที่ไม่รู้จักต้อง error', () => {
    expect(canWrite('planner', 'customers')).toBe(true);
    expect(canWrite('production', 'customers')).toBe(false);
    expect(() => canWrite('executive', 'unknown_table')).toThrow();
  });
});
