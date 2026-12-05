/**
 * เทสต์ว่าไฟล์ SQL รวมสำหรับ SQL Editor ตรงกับ migration ล่าสุดเสมอ
 * ถ้าแดง: มีคนแก้/เพิ่มไฟล์ใน supabase/migrations/ แต่ลืมรัน `npm run build:sql`
 *        หรือเพิ่ม migration ใหม่แต่ไม่ได้ใส่ในชุดใด (SQL_EDITOR_BUNDLES)
 */
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  SQL_EDITOR_BUNDLES,
  buildBundleSql,
  findUnbundledMigrations,
  listMigrations,
  migrationsInBundle,
} from '../../scripts/build-all-migrations.js';

const readBundleFile = (bundle) =>
  readFileSync(new URL(`../../supabase/${bundle.outputFile}`, import.meta.url), 'utf8');

describe('ไฟล์ SQL รวมสำหรับ SQL Editor', () => {
  it('ทุก migration อยู่ในชุดใดชุดหนึ่ง และอยู่ได้ชุดเดียว', () => {
    expect(findUnbundledMigrations()).toEqual([]);
    const counted = SQL_EDITOR_BUNDLES.flatMap((bundle) => migrationsInBundle(bundle));
    expect(counted.length).toBe(listMigrations().length);
  });

  it('ชุดเรียงต่อกัน ไม่ซ้อนกัน', () => {
    for (let index = 1; index < SQL_EDITOR_BUNDLES.length; index += 1) {
      expect(
        SQL_EDITOR_BUNDLES[index].firstVersion > SQL_EDITOR_BUNDLES[index - 1].lastVersion
      ).toBe(true);
    }
  });

  it('ชุดแรก (ALL-MIGRATIONS.sql) มี 4 migration รากฐาน — ห้ามเปลี่ยนเพราะรันบน Supabase จริงแล้ว', () => {
    expect(migrationsInBundle(SQL_EDITOR_BUNDLES[0]).map((migration) => migration.version)).toEqual(
      ['202611110900', '202611110910', '202611110920', '202611110930']
    );
  });

  describe.each(SQL_EDITOR_BUNDLES)('$outputFile', (bundle) => {
    const committedSql = readBundleFile(bundle);

    it('ตรงกับไฟล์ที่สร้างใหม่ (ถ้าไม่ตรง ให้รัน npm run build:sql)', () => {
      expect(committedSql).toBe(buildBundleSql(bundle));
    });

    it('มี migration ของชุดครบ เรียงตามลำดับ ไม่ตัดทอนเนื้อหา', () => {
      let previousPosition = -1;
      for (const migration of migrationsInBundle(bundle)) {
        const position = committedSql.indexOf(migration.sql.trimEnd());
        expect(position, migration.fileName).toBeGreaterThan(previousPosition);
        previousPosition = position;
      }
    });

    it('อยู่ใน transaction เดียว (begin ต้นไฟล์ · commit ท้ายไฟล์)', () => {
      expect(committedSql).toMatch(/^begin;$/m);
      expect(committedSql.trimEnd().endsWith('commit;')).toBe(true);
    });
  });
});
