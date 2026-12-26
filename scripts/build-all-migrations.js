/**
 * สร้างไฟล์ SQL รวมสำหรับวางรันใน Supabase SQL Editor (ไม่ต้องติดตั้ง Supabase CLI)
 * ทำอะไร: แบ่ง migration ใน supabase/migrations/ เป็น "ชุด" (bundle) ตามช่วงเลข version
 *         แล้วต่อแต่ละชุดเป็นไฟล์เดียว พร้อมหัวคั่นภาษาไทย
 *   ชุด 1 → supabase/ALL-MIGRATIONS.sql                 (รากฐาน — รันบน Supabase จริงแล้ว 24 พ.ย. 2569)
 *   ชุด 2 → supabase/MIGRATIONS-02-orders-planning.sql  (PO ลูกค้า ใบสั่งผลิต แผน แผนจอง — รันแล้ว 25 พ.ย. 2569)
 *   ชุด 3 → supabase/MIGRATIONS-03-bom-formula-reschedule.sql (สูตร BOM แบบ v1.11 · คำขอเลื่อนแผน — รันแล้ว)
 *   ชุด 4 → supabase/MIGRATIONS-04-purchasing.sql (ขอซื้อ · PO · อนุมัติ · นัดของเข้า — รันแล้ว 27 พ.ย. 2569)
 *   ชุด 5 → supabase/MIGRATIONS-05-inventory.sql (Lot · movements · รับของ · QC · คลัง/WIP/FG · ปรับยอด — รันแล้ว)
 *   ชุด 6 → supabase/MIGRATIONS-06-requisitions.sql (เลขเอกสาร ค.ศ. · อนุมัติส่ง FG · รับเข้าไม่มี PO · ใบเบิก)
 *   ชุด 7 → supabase/MIGRATIONS-07-requisition-rounds.sql (ส่งมอบหลายรอบ · สร้างล่วงหน้า · ราคาซื้อเงินสด — รันแล้ว)
 *   ชุด 8 → supabase/MIGRATIONS-08-production.sql (ผลิต 3 ขั้น + QC ระหว่างผลิต — รันแล้ว)
 *   ชุด 9 → supabase/MIGRATIONS-09-production-answers.sql (เลข Batch · ชั่งไม่รอ QC · ตัดบรรจุภัณฑ์อัตโนมัติ — รันแล้ว)
 *   ชุด 10 → supabase/MIGRATIONS-10-batch-close.sql (ปิด Batch · Yield · ของเสีย · WIP-FG · ต้นทุนจริง · ผลิตครบ — รันแล้ว)
 *   ชุด 11 → supabase/MIGRATIONS-11-packing-shipping-billing.sql (แพ็ค · ใบส่งของ · ใบวางบิล · ตำแหน่งการเงิน — รันแล้ว)
 *   ชุด 12 → supabase/MIGRATIONS-12-payments-autoclose-bom-deduction.sql (รับเงินหลายงวด · ปิดอัตโนมัติ · ตัดเศษ · ตัดสต็อค BOM — รันแล้ว)
 *   ชุด 13 → supabase/MIGRATIONS-13-flowaccount-master-data.sql (บัญชีโรงงาน A: ผู้ติดต่อ CU/SP · ผังบัญชี · หมวดค่าใช้จ่าย · ส่งออก — รันแล้ว)
 *   ชุด 14 → supabase/MIGRATIONS-14-expenses-payables.sql (บัญชีโรงงาน B: ค่าใช้จ่าย · บิลซื้อจาก PO · จ่าย Supplier · อายุหนี้) — รันแล้ว
 *   ชุด 15 → supabase/MIGRATIONS-15-finance-reports-month-close.sql (บัญชีโรงงาน C: รายการขาย · รายงาน · Dashboard · ปิดเดือน) — รันแล้ว
 *   ชุด 16 → supabase/MIGRATIONS-16-line-notifications.sql (เฟส 4: LINE แจ้งเตือนจริง · สรุปรายวัน) — รันแล้ว
 *   ชุด 17 → supabase/MIGRATIONS-17-search-tags-trace.sql (เฟส 4: ค้นหากลาง · แท็ก · ย้อนรอย Lot) — รันแล้ว
 *   ชุด 18 → supabase/MIGRATIONS-18-reports-audit-drive.sql (เฟส 4: รายงาน · audit log · Google Drive)
 *   ชุด 19 → supabase/MIGRATIONS-19-report-audit-drive-answers.sql (คำตอบ PR #24: Drive Gmail · วันออกรถ · เกณฑ์ใช้สาร · อายุเก็บ audit)
 *   ชุด 20 → supabase/MIGRATIONS-20-role-switch-dashboards.sql (สลับมุมมองตำแหน่ง · Dashboard ต่อฝ่าย)
 *   ชุด 21 → supabase/MIGRATIONS-21-executive-switch-drive-archive.sql (คำตอบ PR #26: สลับเฉพาะผู้บริหาร · Drive เก็บถาวร)
 *   ชุด 22 → supabase/MIGRATIONS-22-drive-monthly-archive.sql (เก็บถาวรรายเดือนเข้า Drive: สำรองข้อมูล · รายงาน · สูตร · ไฟล์แนบ)
 *   ชุด 23 → supabase/MIGRATIONS-23-initial-data-import.sql (นำเข้าข้อมูลตั้งต้นจาก Excel แม่แบบ v2)
 *   ชุด 24 → supabase/MIGRATIONS-24-quotations-mg-units.sql (ใบเสนอราคา QT · หน่วย mg · จอง FG ยกมา)
 *   ชุด 25 → supabase/MIGRATIONS-25-rd-projects.sql (R&D พัฒนาสูตร · คำตอบ PR #31 ใบเสนอราคา)
 *   ชุด 26 → supabase/MIGRATIONS-26-invoices-receipts.sql (มัดจำ/งวดชำระ · ใบแจ้งหนี้ IV · ใบเสร็จ RC · คำตอบ PR #32)
 *   ชุด 27 → supabase/MIGRATIONS-27-accounting-levels.sql (ตำแหน่งบัญชี 3 ระดับ · อนุมัติจ่าย · ล็อกเริ่มผลิต · คำตอบ PR #33)
 *   ชุด 28 → supabase/MIGRATIONS-28-developer-readonly.sql (ตำแหน่งผู้พัฒนาระบบ ดูได้ทุกหน้า แก้ไขไม่ได้)
 *   ชุด 29 → supabase/MIGRATIONS-29-developer-finance-mask.sql (ผู้พัฒนาระบบไม่เห็นราคาขาย/ยอดเงิน · คำตอบ PR #36)
 * เกี่ยวกับใคร: เจ้าของโปรเจกต์/ผู้ดูแลระบบ
 * กติกาสำคัญ:
 *  - ห้ามแก้ไฟล์ .sql ที่สร้างด้วยมือ ให้แก้ไฟล์ใน migrations/ แล้วรัน `npm run build:sql`
 *  - migration ใหม่ทุกไฟล์ต้องอยู่ในชุดใดชุดหนึ่ง (เพิ่มชุดใหม่ใน SQL_EDITOR_BUNDLES) — เทสต์จะแดงถ้าลืม
 *  - ห้ามย้าย migration ที่รันบนฐานข้อมูลจริงแล้วไปชุดอื่น
 *  - แต่ละไฟล์อยู่ใน transaction เดียว: ถ้าส่วนไหนล้ม จะไม่มีอะไรถูกบันทึกเลย
 *  - ตรวจก่อนเริ่ม: ชุดก่อนหน้าต้องรันแล้ว และชุดนี้ต้องยังไม่เคยรัน (ดูจาก supabase_migrations.schema_migrations)
 *  - บันทึกเลข migration ลง schema_migrations เหมือน CLI → ภายหลังเปลี่ยนไปใช้ `supabase db push` ได้โดยไม่รันซ้ำ
 */
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const MIGRATIONS_DIRECTORY = new URL('../supabase/migrations/', import.meta.url);
const SUPABASE_DIRECTORY = new URL('../supabase/', import.meta.url);
// ตัวอย่างชื่อไฟล์: 202611110900_users_and_positions.sql → version 202611110900, name users_and_positions
const MIGRATION_FILE_PATTERN = /^(\d+)_(.+)\.sql$/;

/**
 * ชุดไฟล์สำหรับ SQL Editor (เรียงตามลำดับที่ต้องรัน)
 * firstVersion / lastVersion = ช่วงเลข version ที่อยู่ในชุด (รวมหัวท้าย)
 */
export const SQL_EDITOR_BUNDLES = [
  {
    outputFile: 'ALL-MIGRATIONS.sql',
    title: 'ALL-MIGRATIONS.sql — รวม migration ทั้งหมดของ ERP 2.0 เป็นไฟล์เดียว',
    firstVersion: '202611110900',
    lastVersion: '202611110930',
    nextStep: 'ต่อด้วย supabase/FIRST-ADMIN.sql',
  },
  {
    outputFile: 'MIGRATIONS-02-orders-planning.sql',
    title:
      'MIGRATIONS-02 — ชุดที่ 2: PO ลูกค้า · ใบสั่งผลิต · ตารางงานรวม · แผนจองสาร (เฟส 1 ข้อ 4)',
    firstVersion: '202611241000',
    lastVersion: '202611241030',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-03-bom-formula-reschedule.sql',
    title:
      'MIGRATIONS-03 — ชุดที่ 3: หน้าแก้สูตร BOM แบบ v1.11 (Loss/น้ำหนักต่อซอง) · คำขอเลื่อนแผน',
    firstVersion: '202611271000',
    lastVersion: '202611271010',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-04-purchasing.sql',
    title:
      'MIGRATIONS-04 — ชุดที่ 4: ขอซื้อ · ใบสั่งซื้อ · อนุมัติบนมือถือ · นัดของเข้า (เฟส 1 ข้อ 5)',
    firstVersion: '202611281000',
    lastVersion: '202611281010',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-05-inventory.sql',
    title:
      'MIGRATIONS-05 — ชุดที่ 5: Lot · stock movements · รับของเข้า · QC รับเข้า · คลัง/WIP/FG · ปรับยอด (เฟส 2 ชุด A)',
    firstVersion: '202611291000',
    lastVersion: '202611291020',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-06-requisitions.sql',
    title:
      'MIGRATIONS-06 — ชุดที่ 6: เลขเอกสารปี ค.ศ. · อนุมัติส่งออก FG · รับเข้าไม่มี PO · ใบเบิกวัตถุดิบ (เฟส 2 ชุด B)',
    firstVersion: '202611301000',
    lastVersion: '202611301020',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-07-requisition-rounds.sql',
    title:
      'MIGRATIONS-07 — ชุดที่ 7: ใบเบิกส่งมอบหลายรอบ · สร้างล่วงหน้า N วันทำการ · ซื้อเงินสดอัปเดตราคาซื้อล่าสุด',
    firstVersion: '202612011000',
    lastVersion: '202612011010',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-08-production.sql',
    title:
      'MIGRATIONS-08 — ชุดที่ 8: ผลิต 3 ขั้น ชั่ง → ผสม → บรรจุ + QC ระหว่างผลิต (เฟส 3 ชุด A)',
    firstVersion: '202612021000',
    lastVersion: '202612021000',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-09-production-answers.sql',
    title:
      'MIGRATIONS-09 — ชุดที่ 9: เลข Batch แบบ B-2611-004-2 · ชั่งไม่ต้องรอ QC · บรรจุตัดบรรจุภัณฑ์อัตโนมัติ',
    firstVersion: '202612031000',
    lastVersion: '202612031000',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-10-batch-close.sql',
    title:
      'MIGRATIONS-10 — ชุดที่ 10: ปิด Batch · Yield · ของเสีย · Lot WIP-FG รอแพ็ค · ต้นทุนจริง · ใบสั่งผลิตผลิตครบ (เฟส 3 ชุด B)',
    firstVersion: '202612041000',
    lastVersion: '202612041000',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-11-packing-shipping-billing.sql',
    title:
      'MIGRATIONS-11 — ชุดที่ 11: แพ็ค WIP-FG → Lot FG · ใบส่งของ + อนุมัติปล่อย · ใบวางบิล/รับเงิน · ตำแหน่งการเงิน (เฟส 3 ชุด C)',
    firstVersion: '202612051000',
    lastVersion: '202612051000',
    nextStep:
      'ตั้งค่า → ข้อมูลบริษัท (หัวเอกสาร A4) · กำหนดตำแหน่ง "การเงิน/บัญชี" ให้พนักงานการเงิน',
  },
  {
    outputFile: 'MIGRATIONS-12-payments-autoclose-bom-deduction.sql',
    title:
      'MIGRATIONS-12 — ชุดที่ 12: รับเงินหลายงวด · ปิด PO ลูกค้า/ใบสั่งผลิตอัตโนมัติ · ตัดเศษรอแพ็คเป็นของเสีย · ตัดสต็อค BOM+FIFO',
    firstVersion: '202612061000',
    lastVersion: '202612061000',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-13-flowaccount-master-data.sql',
    title:
      'MIGRATIONS-13 — ชุดที่ 13: บัญชีโรงงาน A · ฟิลด์ผู้ติดต่อ FlowAccount (CU/SP สาขา ธนาคาร) · ผังบัญชี · หมวดค่าใช้จ่าย · บันทึกส่งออก',
    firstVersion: '202612071000',
    lastVersion: '202612071000',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-14-expenses-payables.sql',
    title:
      'MIGRATIONS-14 — ชุดที่ 14: บัญชีโรงงาน B · ค่าใช้จ่ายโรงงาน · บิลซื้อจาก PO อัตโนมัติ · จ่าย Supplier หลายงวด · อายุหนี้ · ส่งออกค่าใช้จ่าย',
    firstVersion: '202612081000',
    lastVersion: '202612081000',
    nextStep: 'ตั้งค่า → ตั้งค่าบัญชี: ใส่ชื่อช่องทางชำระเงินให้ตรงกับ FlowAccount',
  },
  {
    outputFile: 'MIGRATIONS-15-finance-reports-month-close.sql',
    title:
      'MIGRATIONS-15 — ชุดที่ 15: บัญชีโรงงาน C · ส่งออกรายการขาย · รายงานรับ-จ่าย/ยอดยกมา · Dashboard การเงิน · ปิดเดือน + ล็อกเดือน · ผู้รับเงินทั่วไป',
    firstVersion: '202612091000',
    lastVersion: '202612091000',
    nextStep: 'บัญชี → ปิดเดือน: ปิดเดือนที่ผ่านมาเพื่อเตรียมไฟล์ FlowAccount',
  },
  {
    outputFile: 'MIGRATIONS-16-line-notifications.sql',
    title:
      'MIGRATIONS-16 — ชุดที่ 16: เฟส 4 · LINE แจ้งเตือนจริง · กลุ่ม 5 กลุ่ม · เหตุการณ์→กลุ่ม เปิด/ปิด · คิว+ประวัติการส่ง · สรุปรายวัน 08:00',
    firstVersion: '202612101000',
    lastVersion: '202612101000',
    nextStep:
      'ติดตั้ง Edge Function line-notify ตาม docs/DEPLOY-LINE-NOTIFY.md แล้วตั้ง Group ID ที่ ตั้งค่า → การแจ้งเตือน',
  },
  {
    outputFile: 'MIGRATIONS-17-search-tags-trace.sql',
    title:
      'MIGRATIONS-17 — ชุดที่ 17: เฟส 4 · ค้นหากลาง · แท็กเอกสาร · ย้อนรอย Lot ไป-กลับ · ข้อความ LINE 100 ตัวอักษร · ผู้จัดการอ่านประวัติ LINE',
    firstVersion: '202612111000',
    lastVersion: '202612111000',
    nextStep: 'เสร็จ ไม่ต้องทำอะไรต่อ',
  },
  {
    outputFile: 'MIGRATIONS-18-reports-audit-drive.sql',
    title:
      'MIGRATIONS-18 — ชุดที่ 18: เฟส 4 · รายงาน (ผลิต/ตรงเวลา/สต็อก/ใช้สารจริง/QC) · audit log ถาวร + อุปกรณ์ · สถานะ Google Drive',
    firstVersion: '202612121000',
    lastVersion: '202612121000',
    nextStep: 'ติดตั้ง Edge Function drive-sync ตาม docs/DEPLOY-GOOGLE-DRIVE.md',
  },
  {
    outputFile: 'MIGRATIONS-19-report-audit-drive-answers.sql',
    title:
      'MIGRATIONS-19 — ชุดที่ 19: คำตอบ PR #24 · Google Drive แบบ Gmail · ส่งตรงเวลาตามวันออกรถ · เกณฑ์ใช้สารตั้งค่าได้ · audit เก็บ 5 ปี + ไฟล์เก็บถาวร',
    firstVersion: '202612131000',
    lastVersion: '202612131000',
    nextStep:
      'ตั้งค่า Google Drive ตาม docs/DEPLOY-GOOGLE-DRIVE.md (แบบ Gmail) และ Edge Function audit-archive',
  },
  {
    outputFile: 'MIGRATIONS-20-role-switch-dashboards.sql',
    title:
      'MIGRATIONS-20 — ชุดที่ 20: บัญชีสลับมุมมองตำแหน่ง (สิทธิ์ฐานข้อมูลตามตำแหน่งที่เลือก) · Dashboard ต่อฝ่าย',
    firstVersion: '202612141000',
    lastVersion: '202612141000',
    nextStep:
      'ผู้บริหารเปิดสิทธิ์ "สลับมุมมองตำแหน่ง" ให้บัญชีที่ต้องการในหน้า ตั้งค่า → ผู้ใช้และตำแหน่ง',
  },
  {
    outputFile: 'MIGRATIONS-21-executive-switch-drive-archive.sql',
    title:
      'MIGRATIONS-21 — ชุดที่ 21: คำตอบ PR #26 · สลับมุมมองตำแหน่งเฉพาะผู้บริหาร · โฟลเดอร์เก็บถาวร Google Drive (audit)',
    firstVersion: '202612151000',
    lastVersion: '202612151000',
    nextStep:
      'อัปเดต Edge Function drive-sync และ audit-archive ตาม docs/DEPLOY-GOOGLE-DRIVE.md (หัวข้อโฟลเดอร์เก็บถาวร)',
  },
  {
    outputFile: 'MIGRATIONS-22-drive-monthly-archive.sql',
    title:
      'MIGRATIONS-22 — ชุดที่ 22: เก็บถาวรรายเดือนเข้า Google Drive (สำรองข้อมูล · รายงาน · สูตร/BOM · ไฟล์แนบ)',
    firstVersion: '202612161000',
    lastVersion: '202612161000',
    nextStep:
      'อัปเดต Edge Function drive-sync + ตั้ง cron รายวันตาม docs/DEPLOY-GOOGLE-DRIVE.md ขั้นที่ 9',
  },
  {
    outputFile: 'MIGRATIONS-23-initial-data-import.sql',
    title:
      'MIGRATIONS-23 — ชุดที่ 23: นำเข้าข้อมูลตั้งต้นจาก Excel (สาร · Supplier · ลูกค้า · SKU · BOM · ห้อง · ยอดยกมา)',
    firstVersion: '202612171000',
    lastVersion: '202612171000',
    nextStep:
      'ผู้บริหาร: ตั้งค่า → นำเข้าข้อมูลตั้งต้น (Excel) → ดาวน์โหลดแม่แบบ → กรอก → อัปโหลด → ตรวจ → นำเข้า',
  },
  {
    outputFile: 'MIGRATIONS-24-quotations-mg-units.sql',
    title:
      'MIGRATIONS-24 — ชุดที่ 24: ใบเสนอราคา (QT) → PO ลูกค้า · หน่วย mg + ความหนาแน่น · จอง FG ยกมาให้ PO ลูกค้าที่เปิดอยู่',
    firstVersion: '202612181000',
    lastVersion: '202612181000',
    nextStep: 'ผู้บริหาร/การเงิน: บัญชีโรงงาน → ใบเสนอราคา (QT)',
  },
  {
    outputFile: 'MIGRATIONS-25-rd-projects.sql',
    title:
      'MIGRATIONS-25 — ชุดที่ 25: R&D พัฒนาสูตร (รอบทดลอง · ต้นทุนประมาณการ · อนุมัติ→BOM ร่าง · เบิกสารทดลอง) + วางแผนทำร่าง QT · คัดลอก QT · อัปเดตราคาตกลง · LINE ผู้บริหาร',
    firstVersion: '202612191000',
    lastVersion: '202612191000',
    nextStep: 'R&D/ผู้บริหาร: เมนู R&D (ตั้งค่า → งานพัฒนาสูตร R&D)',
  },
  {
    outputFile: 'MIGRATIONS-26-invoices-receipts.sql',
    title:
      'MIGRATIONS-26 — ชุดที่ 26: เงื่อนไขชำระต่อ PO (มัดจำ · งวดก่อนส่ง · เครดิต) · ใบแจ้งหนี้ IV · ใบเสร็จ RC · ใบวางบิลรวมใบแจ้งหนี้ · ยอดค้าง · FlowAccount อ้าง IV + วางแผนไม่เห็นราคา QT · ผู้บริหารเปิดงาน R&D กลับ',
    firstVersion: '202612201000',
    lastVersion: '202612201000',
    nextStep:
      'การเงิน: ใบวางบิล/รับเงิน → แท็บ "รอออกใบแจ้งหนี้" · ตั้งค่า → บัญชี (มัดจำยังไม่เข้า = ยังไม่เริ่มผลิต)',
  },
  {
    outputFile: 'MIGRATIONS-27-accounting-levels.sql',
    title:
      'MIGRATIONS-27 — ชุดที่ 27: ตำแหน่งบัญชี 3 ระดับ (พนักงานบัญชี · หัวหน้าบัญชี · ผู้บริหาร) · อนุมัติจ่ายตามวงเงิน · ล็อกเริ่มผลิตจนกว่ามัดจำเข้า · ยกเลิกใบเสร็จเปิด PO กลับ + LINE · ค้นหา IV/RC',
    firstVersion: '202612211000',
    lastVersion: '202612211000',
    nextStep:
      'ผู้บริหาร: ตั้งค่า → ผู้ใช้ เปลี่ยนตำแหน่งหัวหน้าบัญชี · ตั้งค่า → บัญชี (วงเงินอนุมัติจ่าย · ล็อกเริ่มผลิต)',
  },
  {
    outputFile: 'MIGRATIONS-28-developer-readonly.sql',
    title:
      'MIGRATIONS-28 — ชุดที่ 28: ตำแหน่งผู้พัฒนาระบบ (ดูได้ทุกหน้า สลับ "ดูในฐานะ…" ได้ทุกตำแหน่ง · แก้ไขไม่ได้ทุกกรณี · ชื่อสารจริง/% สูตร/ต้นทุน ยังปิด)',
    firstVersion: '202612221000',
    lastVersion: '202612221000',
    nextStep:
      'ผู้บริหาร: ตั้งค่า → ผู้ใช้ ตั้งตำแหน่ง "ผู้พัฒนาระบบ" ให้บัญชีผู้ดูแลระบบ · deploy Edge Functions invite-employee, drive-sync, audit-archive, line-notify ใหม่',
  },
  {
    outputFile: 'MIGRATIONS-29-developer-finance-mask.sql',
    title:
      'MIGRATIONS-29 — ชุดที่ 29: ผู้พัฒนาระบบไม่เห็นราคาขาย ยอดเงิน ใบแจ้งหนี้ รับเงิน ค่าใช้จ่าย (แม้ดูในฐานะผู้บริหาร/บัญชี) · คำตอบ PR #36',
    firstVersion: '202612231000',
    lastVersion: '202612231000',
    nextStep:
      'ไม่มีขั้นตอนเพิ่ม — ลองเข้าบัญชีผู้พัฒนาระบบ ดูในฐานะผู้บริหาร หน้าใบแจ้งหนี้ต้องว่าง',
  },
  {
    outputFile: 'MIGRATIONS-30-direct-role-access.sql',
    title: 'MIGRATIONS-30 — สิทธิ์ตามบัญชีจริงและจัดการสิทธิ์พนักงาน',
    firstVersion: '202612241000',
    lastVersion: '202612241000',
    nextStep: 'ทดสอบผู้บริหาร ผู้พัฒนาระบบ และบัญชีพนักงานใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-31-employee-credentials.sql',
    title: 'MIGRATIONS-31 — บัญชีพนักงานและการเปลี่ยนรหัสผ่านครั้งแรก',
    firstVersion: '202612251000',
    lastVersion: '202612251000',
    nextStep: 'Deploy Edge Function create-employee และตั้งค่าอีเมลรีเซ็ตรหัสผ่านใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-32-commercial-documents-tax-id.sql',
    title: 'MIGRATIONS-32 — ใบเสนอราคา / PI และเลขประจำตัวผู้เสียภาษี 13 หลัก',
    firstVersion: '202612261000',
    lastVersion: '202612261000',
    nextStep: 'ทดสอบสร้าง QT และ PI และตรวจเลขผู้เสียภาษีจากหน้าลูกค้า',
  },
  {
    outputFile: 'MIGRATIONS-33-developer-workflow-access.sql',
    title: 'MIGRATIONS-33 — สิทธิ์นักพัฒนาและการลบข้อมูลหลัก',
    firstVersion: '202612271000',
    lastVersion: '202612271000',
    nextStep: 'ทดสอบสิทธิ์นักพัฒนากับข้อมูล Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-34-quotation-approval-workflow.sql',
    title: 'MIGRATIONS-34 — ขั้นตอนอนุมัติ QT / PI และสิทธิ์ฝ่ายขาย',
    firstVersion: '202612281000',
    lastVersion: '202612281000',
    nextStep: 'Deploy create-employee แล้วทดสอบโดยใช้บัญชีฝ่ายขายและผู้บริหารคนละบัญชี',
  },
  {
    outputFile: 'MIGRATIONS-35-rm-supplier-price.sql',
    title: 'MIGRATIONS-35 — เพิ่มสาร RM พร้อม Supplier และราคาต่อหน่วย',
    firstVersion: '202612291000',
    lastVersion: '202612291000',
    nextStep: 'ทดสอบสร้างสาร RM พร้อม Supplier และราคาต่อหน่วยใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-36-rd-handoffs.sql',
    title: 'MIGRATIONS-36 — ขั้นตอน R&D และส่งต่อฝ่ายผลิต คลัง และจัดซื้อ',
    firstVersion: '202612301000',
    lastVersion: '202612301000',
    nextStep: 'ทดสอบส่งต่องานและอนุมัติแผนด้วยบัญชีแต่ละฝ่ายใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-37-rd-requirements-trials.sql',
    title: 'MIGRATIONS-37 — Requirement และประเมินรอบทดลอง R&D',
    firstVersion: '202612311000',
    lastVersion: '202612311000',
    nextStep: 'ทดสอบรับ Requirement ขอปรับและประเมินรอบทดลองใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-38-staff-secondary-positions.sql',
    title: 'MIGRATIONS-38 — ตำแหน่งเสริมรายบุคคล',
    firstVersion: '202701011000',
    lastVersion: '202701011000',
    nextStep: 'ทดสอบกำหนดและสลับตำแหน่งเสริมใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-39-combined-staff-access.sql',
    title: 'MIGRATIONS-39 — ใช้สิทธิ์ทุกฝ่ายที่บัญชีได้รับพร้อมกัน',
    firstVersion: '202701021000',
    lastVersion: '202701021000',
    nextStep: 'ทดสอบบัญชีฝ่ายขายและจัดซื้อร่วมกันใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-40-session-profile.sql',
    title: 'MIGRATIONS-40 — โหลดโปรไฟล์บัญชีที่เข้าสู่ระบบ',
    firstVersion: '202701031000',
    lastVersion: '202701031000',
    nextStep: 'ทดสอบเข้าสู่ระบบด้วยบัญชีผู้พัฒนาระบบ',
  },
  {
    outputFile: 'MIGRATIONS-41-rd-tasting-people-assessments.sql',
    title: 'MIGRATIONS-41 — อนุมัติก่อนส่งทีมชิมและแบบประเมินพนักงาน',
    firstVersion: '202701041000',
    lastVersion: '202701041000',
    nextStep: 'ทดสอบอนุมัติรอบทดลองและบันทึกแบบประเมินใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-42-people-checklists-onboarding.sql',
    title: 'MIGRATIONS-42 — เช็กลิสต์ประเมินตนเอง รายงาน และสร้างบัญชีพนักงาน',
    firstVersion: '202701051000',
    lastVersion: '202701051000',
    nextStep: 'Deploy create-employee จาก Build 49 และทดสอบใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-43-people-assessment-forms.sql',
    title: 'MIGRATIONS-43 — แบบประเมินบุคลากร 5 เกณฑ์',
    firstVersion: '202701061000',
    lastVersion: '202701061000',
    nextStep: 'ทดสอบแบบประเมินและสรุปผลใน Supabase Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-44-assessment-rating-scale.sql',
    title: 'MIGRATIONS-44 — คะแนนประเมิน 1–5',
    firstVersion: '202701071000',
    lastVersion: '202701071000',
    nextStep: 'ทดสอบคะแนนประเมินตนเองและประเมินเพื่อนร่วมงานใน Sandbox',
  },
  {
    outputFile: 'MIGRATIONS-45-assessment-submission-lock.sql',
    title: 'MIGRATIONS-45 — ส่งแบบประเมินครั้งเดียวต่อรอบ',
    firstVersion: '202701081000',
    lastVersion: '202701081000',
    nextStep: 'ทดสอบส่งแบบประเมินและตรวจสอบการล็อกคำตอบหลังบันทึก',
  },
  {
    outputFile: 'MIGRATIONS-46-employee-profile-integrity.sql',
    title: 'MIGRATIONS-46 — บันทึกโปรไฟล์พร้อมสร้างบัญชีพนักงาน',
    firstVersion: '202701091000',
    lastVersion: '202701091000',
    nextStep: 'Deploy create-employee จาก Build 53 แล้วทดสอบสร้างบัญชี',
  },
  {
    outputFile: 'MIGRATIONS-47-add-employee-positions.sql',
    title: 'MIGRATIONS-47 — เพิ่มตำแหน่งพนักงาน 4 ตำแหน่ง',
    firstVersion: '202701101000',
    lastVersion: '202701101000',
    nextStep: 'Deploy create-employee และอัปเดตเว็บจาก Build 56',
  },
  {
    outputFile: 'MIGRATIONS-48-people-assessment-dashboard.sql',
    title: 'MIGRATIONS-48 — แดชบอร์ดผลประเมินบุคลากร',
    firstVersion: '202701111000',
    lastVersion: '202701111000',
    nextStep: 'อัปเดตเว็บจาก Build 57',
  },
  {
    outputFile: 'MIGRATIONS-49-assessment-360-workbook.sql',
    title: 'MIGRATIONS-49 — แบบประเมิน 360 จาก Excel',
    firstVersion: '202701121000',
    lastVersion: '202701121000',
    nextStep: 'อัปเดตเว็บจาก Build 64',
  },
  {
    outputFile: 'MIGRATIONS-50-require-assessment-open-answers.sql',
    title: 'MIGRATIONS-50 — บังคับกรอกคำตอบปลายเปิด',
    firstVersion: '202701131000',
    lastVersion: '202701131000',
    nextStep: 'อัปเดตเว็บจาก Build 65',
  },
  {
    outputFile: 'MIGRATIONS-51-assessment-section-notes.sql',
    title: 'MIGRATIONS-51 — หลักฐานและข้อเสนอแนะรายหมวด',
    firstVersion: '202701141000',
    lastVersion: '202701141000',
    nextStep: 'อัปเดตเว็บจาก Build 68',
  },
];

export function listMigrations() {
  return readdirSync(MIGRATIONS_DIRECTORY)
    .filter((fileName) => MIGRATION_FILE_PATTERN.test(fileName))
    .sort()
    .map((fileName) => {
      const [, version, name] = fileName.match(MIGRATION_FILE_PATTERN);
      const sql = readFileSync(new URL(fileName, MIGRATIONS_DIRECTORY), 'utf8');
      return { fileName, version, name, sql };
    });
}

/** migration ในชุดนี้ (เทียบเลข version แบบข้อความได้ เพราะยาวเท่ากันทุกไฟล์) */
export function migrationsInBundle(bundle, migrations = listMigrations()) {
  return migrations.filter(
    (migration) =>
      migration.version >= bundle.firstVersion && migration.version <= bundle.lastVersion
  );
}

/** migration ที่ไม่อยู่ในชุดใดเลย (ต้องว่างเสมอ) */
export function findUnbundledMigrations(migrations = listMigrations()) {
  return migrations.filter(
    (migration) =>
      !SQL_EDITOR_BUNDLES.some((bundle) => migrationsInBundle(bundle, [migration]).length === 1)
  );
}

function sectionHeader(title) {
  const line = '-- ' + '#'.repeat(69);
  return `${line}\n-- ${title}\n${line}\n`;
}

function quoteList(values) {
  return values.map((value) => `'${value}'`).join(', ');
}

// ชุดแรก: ฐานข้อมูลต้องว่าง (ยังไม่มีตาราง positions)
const FIRST_BUNDLE_GUARD = `do $$
begin
  if to_regclass('public.positions') is not null then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว (พบตาราง public.positions) — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;`;

// ชุดถัดไป: ชุดก่อนหน้าต้องครบ และชุดนี้ต้องยังไม่เคยรัน
function laterBundleGuard(previousVersions, ownVersions, previousFile) {
  return `do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in (${quoteList(previousVersions)})) <> ${previousVersions.length} then
    raise exception 'ต้องรัน ${previousFile} (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in (${quoteList(ownVersions)})) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;`;
}

export function buildBundleSql(bundle, allMigrations = listMigrations()) {
  const bundleIndex = SQL_EDITOR_BUNDLES.indexOf(bundle);
  const migrations = migrationsInBundle(bundle, allMigrations);
  const previousVersions = SQL_EDITOR_BUNDLES.slice(0, bundleIndex)
    .flatMap((previousBundle) => migrationsInBundle(previousBundle, allMigrations))
    .map((migration) => migration.version);
  const ownVersions = migrations.map((migration) => migration.version);

  const fileList = migrations
    .map((migration, index) => `--   ${index + 1}. ${migration.fileName}`)
    .join('\n');
  const versionRows = migrations
    .map((migration) => `  ('${migration.version}', '${migration.name}')`)
    .join(',\n');
  const prerequisite =
    bundleIndex === 0
      ? ''
      : `-- ต้องรันก่อน: ${SQL_EDITOR_BUNDLES.slice(0, bundleIndex)
          .map((previousBundle) => previousBundle.outputFile)
          .join(' → ')} (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)\n--\n`;
  const guard =
    bundleIndex === 0
      ? FIRST_BUNDLE_GUARD
      : laterBundleGuard(
          previousVersions,
          ownVersions,
          SQL_EDITOR_BUNDLES[bundleIndex - 1].outputFile
        );

  const parts = [
    `-- =====================================================================
-- ${bundle.title}
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย \`npm run build:sql\` ห้ามแก้ด้วยมือ ***
--
${prerequisite}-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → ${bundle.nextStep}
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย ${migrations.length} migration ตามลำดับ:
${fileList}
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
${guard}
`,
  ];

  migrations.forEach((migration, index) => {
    parts.push(
      '\n' +
        sectionHeader(`ส่วนที่ ${index + 1}/${migrations.length}: ${migration.fileName}`) +
        '\n' +
        migration.sql.trimEnd() +
        '\n'
    );
  });

  parts.push(
    '\n' +
      sectionHeader('บันทึกว่ารัน migration ไหนไปแล้ว (รูปแบบเดียวกับ Supabase CLI)') +
      `
create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (
  version text primary key,
  statements text[],
  name text
);
insert into supabase_migrations.schema_migrations (version, name) values
${versionRows}
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in (${quoteList(ownVersions)})) <> ${migrations.length} then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
`
  );

  return parts.join('');
}

/** ใช้ในเทสต์เดิม: ไฟล์ชุดแรก */
export function buildAllMigrationsSql(migrations = listMigrations()) {
  return buildBundleSql(SQL_EDITOR_BUNDLES[0], migrations);
}

// รันตรงจาก command line: node scripts/build-all-migrations.js
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const unbundled = findUnbundledMigrations();
  if (unbundled.length > 0) {
    console.error(
      `migration ต่อไปนี้ยังไม่อยู่ในชุดใด — เพิ่มใน SQL_EDITOR_BUNDLES: ${unbundled.map((m) => m.fileName).join(', ')}`
    );
    process.exit(1);
  }
  for (const bundle of SQL_EDITOR_BUNDLES) {
    const outputFile = new URL(bundle.outputFile, SUPABASE_DIRECTORY);
    writeFileSync(outputFile, buildBundleSql(bundle));
    console.log(`สร้าง ${fileURLToPath(outputFile)} แล้ว`);
  }
}
