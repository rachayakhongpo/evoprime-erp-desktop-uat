-- =====================================================================
-- MIGRATIONS-13 — ชุดที่ 13: บัญชีโรงงาน A · ฟิลด์ผู้ติดต่อ FlowAccount (CU/SP สาขา ธนาคาร) · ผังบัญชี · หมวดค่าใช้จ่าย · บันทึกส่งออก
-- *** ไฟล์นี้สร้างอัตโนมัติด้วย `npm run build:sql` ห้ามแก้ด้วยมือ ***
--
-- ต้องรันก่อน: ALL-MIGRATIONS.sql → MIGRATIONS-02-orders-planning.sql → MIGRATIONS-03-bom-formula-reschedule.sql → MIGRATIONS-04-purchasing.sql → MIGRATIONS-05-inventory.sql → MIGRATIONS-06-requisitions.sql → MIGRATIONS-07-requisition-rounds.sql → MIGRATIONS-08-production.sql → MIGRATIONS-09-production-answers.sql → MIGRATIONS-10-batch-close.sql → MIGRATIONS-11-packing-shipping-billing.sql → MIGRATIONS-12-payments-autoclose-bom-deduction.sql (ไฟล์จะตรวจให้เอง ถ้ายังไม่รันจะหยุดพร้อมบอก)
--
-- วิธีใช้ (ไม่ต้องติดตั้ง Supabase CLI):
--   1. Supabase Dashboard → SQL Editor → New query
--   2. คัดลอกเนื้อหาไฟล์นี้ทั้งหมด วาง แล้วกด Run (ใช้เวลาไม่กี่วินาที)
--   3. ขึ้น "Success. No rows returned" = เสร็จ → เสร็จ ไม่ต้องทำอะไรต่อ
--
-- ความปลอดภัย:
--   - ทั้งไฟล์อยู่ใน transaction เดียว ถ้ามี error จะไม่มีอะไรถูกบันทึก แก้แล้วรันใหม่ได้
--   - ถ้าเคยรันไฟล์นี้ (หรือ migration ชุดนี้) ไปแล้ว ไฟล์จะหยุดตั้งแต่ต้น ไม่สร้างซ้ำ/ไม่ทับข้อมูล
--   - ถอยกลับ: ดู supabase/rollbacks/README.md
--
-- ประกอบด้วย 1 migration ตามลำดับ:
--   1. 202612071000_flowaccount_master_data.sql
-- =====================================================================

begin;

-- ---------------------------------------------------------------------
-- ตรวจก่อนเริ่ม: ถ้า migration ชุดนี้เคยรันแล้ว ให้หยุด (กันสร้างซ้ำ)
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is null
     or (select count(*) from supabase_migrations.schema_migrations
         where version in ('202611110900', '202611110910', '202611110920', '202611110930', '202611241000', '202611241010', '202611241020', '202611241030', '202611271000', '202611271010', '202611281000', '202611281010', '202611291000', '202611291010', '202611291020', '202611301000', '202611301010', '202611301020', '202612011000', '202612011010', '202612021000', '202612031000', '202612041000', '202612051000', '202612061000')) <> 25 then
    raise exception 'ต้องรัน MIGRATIONS-12-payments-autoclose-bom-deduction.sql (และชุดก่อนหน้า) ให้เสร็จก่อน';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations
             where version in ('202612071000')) then
    raise exception 'ฐานข้อมูลนี้รัน migration ชุดนี้ไปแล้ว — ไม่ต้องรันซ้ำ';
  end if;
end;
$$;

-- #####################################################################
-- ส่วนที่ 1/1: 202612071000_flowaccount_master_data.sql
-- #####################################################################

-- =====================================================================
-- Migration 26: บัญชีโรงงาน ชุด A — ข้อมูลหลักผู้ติดต่อ + ผังบัญชี FlowAccount + หมวดค่าใช้จ่าย + บันทึกการส่งออก
--               (เฟส 3.5 · docs/flowaccount/README.md · แม่แบบ FlowAccount_Contact_Import_Template.xlsx)
-- ทำอะไร:
--   1) customers / suppliers เพิ่มฟิลด์ที่ FlowAccount ใช้: รหัสผู้ติดต่อ CU-0001 / SP-0001 (ออกให้อัตโนมัติ รายเดิมด้วย)
--      · ประเภทกิจการ (นิติบุคคล/บุคคลธรรมดา) · ชื่อ/รหัสสาขา (สำนักงานใหญ่ 00000) · ที่อยู่ออกใบกำกับ (แยกจากที่อยู่จัดส่ง = address เดิม)
--      · รหัสไปรษณีย์ · เบอร์มือถือ (phone เดิม = เบอร์สำนักงาน) · แฟกซ์ · เว็บไซต์ · ธนาคาร 6 ช่อง
--      · suppliers.same_as_customer_id = Supplier รายนี้คือลูกค้ารายเดียวกัน → ส่งออกเป็นรายเดียว "ผู้จำหน่ายและลูกค้า" ใช้รหัส CU
--   2) flowaccount_accounts ผังบัญชีจริงของบริษัท (121 บัญชี จากชีต "ผังบัญชี" ของ Template-Import-Expense.xlsx)
--   3) expense_categories หมวดค่าใช้จ่ายโรงงาน ผูกรหัสผังบัญชี (ตั้งค่าได้) · ชุดเริ่มต้น 10 หมวดตาม README
--   4) flowaccount_exports + flowaccount_contact_exports บันทึกว่าส่งออกอะไร เมื่อไร (เก็บข้อมูลที่ส่งไว้เทียบ "แก้ไขหลังส่ง")
--   5) ตำแหน่ง "การเงิน/บัญชี" แก้ข้อมูลลูกค้า/Supplier ได้ และเห็นรายชื่อ Supplier (ใช้ทำค่าใช้จ่าย/เจ้าหนี้)
-- กติกาสำคัญ:
--   - ERP ไม่ออกเอกสารภาษี — ส่งออก Excel ให้สำนักงานบัญชีนำเข้า FlowAccount (Pro ไม่มี API)
--   - FlowAccount ไม่อัปเดตผู้ติดต่อเดิม → ส่งเฉพาะรายใหม่ + รายงานรายที่แก้หลังส่งให้สำนักงานแก้เอง
--   - ข้อมูลส่งออก/ราคาขาย เห็นเฉพาะผู้บริหาร + การเงิน (can_see_billing)
-- Rollback: supabase/rollbacks/202612071000_flowaccount_master_data.rollback.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ฟิลด์ผู้ติดต่อ
-- ---------------------------------------------------------------------
do $$
declare
  table_name text;
begin
  foreach table_name in array array['customers', 'suppliers'] loop
    execute format($sql$
      alter table public.%1$I
        add column contact_code text unique,
        add column business_type text not null default 'juristic' check (business_type in ('juristic', 'individual')),
        add column branch_name text not null default 'สำนักงานใหญ่',
        add column branch_code text not null default '00000' check (branch_code ~ '^[0-9]{5}$'),
        add column billing_address text,
        add column postal_code text check (postal_code is null or postal_code ~ '^[0-9]{5}$'),
        add column mobile_phone text,
        add column fax text,
        add column website text,
        add column bank_name text,
        add column bank_account_name text,
        add column bank_account_number text,
        add column bank_branch_code text,
        add column bank_branch_name text,
        add column bank_account_type text check (bank_account_type is null or bank_account_type in ('ออมทรัพย์', 'กระแสรายวัน'))
    $sql$, table_name);
    execute format('comment on column public.%I.contact_code is %L', table_name,
      'รหัสผู้ติดต่อ (CU-0001 ลูกค้า / SP-0001 Supplier) ใช้ตรงกันทุกไฟล์ FlowAccount — ระบบออกให้ แก้ไม่ได้');
    execute format('comment on column public.%I.address is %L', table_name, 'ที่อยู่จัดส่ง (ใช้บนใบส่งของ)');
    execute format('comment on column public.%I.billing_address is %L', table_name, 'ที่อยู่ออกใบกำกับภาษี (ว่าง = ใช้ที่อยู่จัดส่ง)');
    execute format('comment on column public.%I.phone is %L', table_name, 'เบอร์สำนักงาน');
  end loop;
end;
$$;

alter table public.suppliers add column same_as_customer_id uuid unique references public.customers (id);
comment on column public.suppliers.same_as_customer_id is 'Supplier รายนี้คือลูกค้ารายเดียวกัน → FlowAccount 1 ราย ประเภท "ผู้จำหน่ายและลูกค้า" รหัส CU';

-- รหัสผู้ติดต่อ: CU-0001 / SP-0001 (ตัวนับใช้ lot_number_counters prefix 'CU' / 'SP') · แก้ไม่ได้
create function public.assign_contact_code()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  code_prefix text := tg_argv[0];
begin
  if tg_op = 'INSERT' then
    new.contact_code := code_prefix || '-' || public.next_lot_sequence(code_prefix, 4);
  elsif new.contact_code is distinct from old.contact_code then
    raise exception 'ห้ามแก้รหัสผู้ติดต่อ (% → %)', old.contact_code, new.contact_code using errcode = 'check_violation';
  end if;
  return new;
end;
$$;
revoke all on function public.assign_contact_code() from public, anon, authenticated;

-- รายเดิม: ออกรหัสตามลำดับวันที่สร้าง · ที่อยู่ออกใบกำกับเริ่มต้น = ที่อยู่เดิม
update public.customers as target
set contact_code = 'CU-' || lpad(numbered.position::text, 4, '0'), billing_address = coalesce(target.billing_address, target.address)
from (select id, row_number() over (order by created_at, name) as position from public.customers) as numbered
where numbered.id = target.id;
update public.suppliers as target
set contact_code = 'SP-' || lpad(numbered.position::text, 4, '0'), billing_address = coalesce(target.billing_address, target.address)
from (select id, row_number() over (order by created_at, name) as position from public.suppliers) as numbered
where numbered.id = target.id;
insert into public.lot_number_counters (prefix, last_number)
values ('CU', (select count(*) from public.customers)), ('SP', (select count(*) from public.suppliers))
on conflict (prefix) do update set last_number = greatest(public.lot_number_counters.last_number, excluded.last_number);
alter table public.customers alter column contact_code set not null;
alter table public.suppliers alter column contact_code set not null;
create trigger customers_assign_contact_code before insert or update on public.customers
  for each row execute function public.assign_contact_code('CU');
create trigger suppliers_assign_contact_code before insert or update on public.suppliers
  for each row execute function public.assign_contact_code('SP');

-- ลูกค้าที่เป็น Supplier ด้วย: จับคู่รายเดิมอัตโนมัติเมื่อเลขผู้เสียภาษี + สาขาตรงกันแบบหนึ่งต่อหนึ่ง (แก้/ยกเลิกได้ที่หน้าบัญชี)
update public.suppliers as supplier
set same_as_customer_id = customer.id
from public.customers as customer
where nullif(btrim(supplier.tax_id), '') is not null
  and btrim(customer.tax_id) = btrim(supplier.tax_id) and customer.branch_code = supplier.branch_code
  and (select count(*) from public.customers as other where btrim(other.tax_id) = btrim(supplier.tax_id)) = 1
  and (select count(*) from public.suppliers as other where btrim(other.tax_id) = btrim(supplier.tax_id)) = 1;

-- การเงินแก้ข้อมูลลูกค้า/Supplier ได้ + เห็นรายชื่อ Supplier (ทำค่าใช้จ่าย/เจ้าหนี้)
drop policy customers_insert on public.customers;
drop policy customers_update on public.customers;
create policy customers_insert on public.customers for insert to authenticated with check (public.has_position('executive', 'planner', 'finance'));
create policy customers_update on public.customers for update to authenticated
  using (public.has_position('executive', 'planner', 'finance')) with check (public.has_position('executive', 'planner', 'finance'));
drop policy suppliers_select on public.suppliers;
drop policy suppliers_insert on public.suppliers;
drop policy suppliers_update on public.suppliers;
create policy suppliers_select on public.suppliers for select to authenticated
  using (public.has_position('executive', 'rd', 'purchasing', 'warehouse', 'qc', 'planner', 'factory_manager', 'finance'));
create policy suppliers_insert on public.suppliers for insert to authenticated with check (public.has_position('executive', 'purchasing', 'finance'));
create policy suppliers_update on public.suppliers for update to authenticated
  using (public.has_position('executive', 'purchasing', 'finance')) with check (public.has_position('executive', 'purchasing', 'finance'));

-- ---------------------------------------------------------------------
-- 2) ผังบัญชี FlowAccount (ชีต "ผังบัญชี" ของ Template-Import-Expense.xlsx ดาวน์โหลด 1 ธ.ค. 2026)
-- ---------------------------------------------------------------------
create table public.flowaccount_accounts (
  code text primary key,                 -- เช่น 51111.01 (ข้อความ — 53031.10 ต้องไม่กลายเป็น 53031.1)
  name text not null,
  account_type text not null,
  sort_order integer not null,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.flowaccount_accounts is 'ผังบัญชีของบริษัทใน FlowAccount — ส่งออกในรูปแบบ "รหัส / ชื่อบัญชี" เช่น 51111.01 / ซื้อสินค้า';
insert into public.flowaccount_accounts (code, name, account_type, sort_order) values
  ('11511', 'สินค้าสำเร็จรูปคงเหลือ', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 1),
  ('11512', 'สินค้าระหว่างขนส่ง', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 2),
  ('11591', 'ชิ้นส่วนและอะไหล่', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 3),
  ('11592', 'สินค้าตัวอย่างและของแจกแถม', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 4),
  ('11911.01', 'กรมธรรม์ประกันภัย-สินค้าและอาคาร', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 5),
  ('11911.02', 'กรมธรรม์ประกันภัย-ยานพาหนะ', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 6),
  ('11911.03', 'กรมธรรม์ประกันภัย-พนักงาน', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 7),
  ('11912', 'วัสดุสิ้นเปลือง/ของรอการเบิกใช้', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 8),
  ('11919', 'ค่าใช้จ่ายจ่ายล่วงหน้าอื่นๆ', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 9),
  ('11921', 'เงินมัดจำ', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 10),
  ('11922', 'เงินประกัน', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 11),
  ('11923', 'เงินจ่ายล่วงหน้าค่าเช่า', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 12),
  ('11924', 'เงินจ่ายล่วงหน้าค่าสินค้า', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 13),
  ('11925', 'เงินจ่ายล่วงหน้าค่าบริการ', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 14),
  ('11930', 'ดอกเบี้ยค้างรับ', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 15),
  ('12611', 'อุปกรณ์สำนักงาน', 'สินทรัพย์ถาวร (สร้าง Fixed Asset + ค่าเสื่อม)', 16),
  ('12612', 'คอมพิวเตอร์', 'สินทรัพย์ถาวร (สร้าง Fixed Asset + ค่าเสื่อม)', 17),
  ('12613', 'เครื่องตกแต่งสำนักงาน', 'สินทรัพย์ถาวร (สร้าง Fixed Asset + ค่าเสื่อม)', 18),
  ('12614', 'ยานพาหนะ', 'สินทรัพย์ถาวร (สร้าง Fixed Asset + ค่าเสื่อม)', 19),
  ('12710', 'ซอฟต์แวร์คอมพิวเตอร์', 'สินทรัพย์ถาวร (สร้าง Fixed Asset + ค่าเสื่อม)', 20),
  ('12915', 'สิทธิการเช่า/สิทธิการใช้ทรัพย์สิน', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 21),
  ('12921', 'เงินมัดจำระยะยาว', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 22),
  ('12922', 'เงินประกันระยะยาว', 'สินทรัพย์ (ไม่สร้าง Fixed Asset)', 23),
  ('51111.01', 'ซื้อสินค้า', 'ค่าใช้จ่าย', 24),
  ('51113', 'ส่งคืน', 'ค่าใช้จ่าย', 25),
  ('51114', 'ส่วนลดรับ', 'ค่าใช้จ่าย', 26),
  ('51118', 'ต้นทุนขายสินค้าสำเร็จรูป', 'ค่าใช้จ่าย', 27),
  ('51119', 'ส่วนเปลี่ยนแปลงสินค้าสำเร็จรูป (ต้น-ปลาย)', 'ค่าใช้จ่าย', 28),
  ('51210', 'ต้นทุนการให้บริการ', 'ค่าใช้จ่าย', 29),
  ('52011', 'ค่าใช้จ่ายเดินทางและยานพาหนะ', 'ค่าใช้จ่าย', 30),
  ('52019', 'ค่าพาหนะ/ค่าใช้จ่ายเดินทาง/ที่พัก อื่นๆ', 'ค่าใช้จ่าย', 31),
  ('52020', 'เบี้ยเลี้ยงเดินทาง', 'ค่าใช้จ่าย', 32),
  ('52031', 'ค่าขนส่ง', 'ค่าใช้จ่าย', 33),
  ('52032', 'ค่าประกันภัยสินค้า', 'ค่าใช้จ่าย', 34),
  ('52040', 'ค่ารับรองลูกค้า', 'ค่าใช้จ่าย', 35),
  ('52050', 'ค่านายหน้าและส่วนแบ่งการขาย', 'ค่าใช้จ่าย', 36),
  ('52061', 'ค่าส่งเสริมการขาย', 'ค่าใช้จ่าย', 37),
  ('52062', 'ค่าสินค้าตัวอย่าง', 'ค่าใช้จ่าย', 38),
  ('52070', 'ค่าติดต่อสื่อสาร/ลูกค้าสัมพันธ์', 'ค่าใช้จ่าย', 39),
  ('52990', 'ค่าใช้จ่ายในการขายอื่นๆ', 'ค่าใช้จ่าย', 40),
  ('53011.01', 'เงินเดือน ค่าแรง', 'ค่าใช้จ่าย', 41),
  ('53011.02', 'ค่าล่วงเวลา', 'ค่าใช้จ่าย', 42),
  ('53011.03', 'โบนัส', 'ค่าใช้จ่าย', 43),
  ('53011.04', 'เงินเพิ่มพิเศษ/ประโยชน์ส่วนเพิ่ม', 'ค่าใช้จ่าย', 44),
  ('53011.05', 'คอมมิชชั่นพนักงาน', 'ค่าใช้จ่าย', 45),
  ('53012.01', 'เงินสมทบประกันสังคม', 'ค่าใช้จ่าย', 46),
  ('53012.02', 'กองทุนเงินทดแทน', 'ค่าใช้จ่าย', 47),
  ('53012Z.01', 'เงินสะสมกองทุนสงเคราะห์ลูกจ้าง', 'ค่าใช้จ่าย', 48),
  ('53012Z.02', 'เงินสะสมกองทุนสำรองเลี้ยงชีพ', 'ค่าใช้จ่าย', 49),
  ('53013.01', 'ค่าเบี้ยเลี้ยง/ค่าครองชีพ', 'ค่าใช้จ่าย', 50),
  ('53013.02', 'ค่ารักษาพยาบาลและยา', 'ค่าใช้จ่าย', 51),
  ('53013.03', 'ค่าที่พักอาศัยพนักงาน', 'ค่าใช้จ่าย', 52),
  ('53013.04', 'ค่าแบบฟอร์มพนักงาน', 'ค่าใช้จ่าย', 53),
  ('53013.05', 'ค่าอบรมและสัมมนา', 'ค่าใช้จ่าย', 54),
  ('53013.06', 'ค่าเบี้ยประกันพนักงาน', 'ค่าใช้จ่าย', 55),
  ('53013.07', 'ค่าอาหารและเครื่องดื่มพนักงาน', 'ค่าใช้จ่าย', 56),
  ('53013.08', 'ค่าจัดเลี้ยงและสันทนาการ', 'ค่าใช้จ่าย', 57),
  ('53013.99', 'สวัสดิการอื่นๆ', 'ค่าใช้จ่าย', 58),
  ('53014', 'ค่าใช้จ่ายและค่าตอบแทนกรรมการ', 'ค่าใช้จ่าย', 59),
  ('53019', 'ค่าใช้จ่ายผลประโยชน์พนักงานหลังออกจากงาน', 'ค่าใช้จ่าย', 60),
  ('53021', 'ค่าโฆษณาสื่อ/สิ่งพิมพ์', 'ค่าใช้จ่าย', 61),
  ('53022', 'ค่าใช้จ่ายการตลาดออนไลน์', 'ค่าใช้จ่าย', 62),
  ('53023', 'ค่าจ้างด้านโฆษณาและการตลาด', 'ค่าใช้จ่าย', 63),
  ('53024', 'ค่าบริการโฮสติ้ง เว็บไซต์ และเซิร์ฟเวอร์', 'ค่าใช้จ่าย', 64),
  ('53029', 'ค่าใช้จ่ายด้านโฆษณาและการตลาดอื่นๆ', 'ค่าใช้จ่าย', 65),
  ('53031.01', 'ค่าไฟฟ้า', 'ค่าใช้จ่าย', 66),
  ('53031.02', 'ค่าน้ำประปา', 'ค่าใช้จ่าย', 67),
  ('53031.03', 'ค่าโทรศัพท์', 'ค่าใช้จ่าย', 68),
  ('53031.04', 'ค่าอินเทอร์เน็ต', 'ค่าใช้จ่าย', 69),
  ('53031.99', 'ค่าสาธารณูปโภคอื่นๆ', 'ค่าใช้จ่าย', 70),
  ('53032.01', 'ค่าไปรษณีย์และเมสเซนเจอร์', 'ค่าใช้จ่าย', 71),
  ('53032.02', 'ค่าเช่าสำนักงาน', 'ค่าใช้จ่าย', 72),
  ('53032.03', 'ค่าเครื่องเขียนแบบพิมพ์/วัสดุสิ้นเปลืองใช้ไป', 'ค่าใช้จ่าย', 73),
  ('53032.04', 'ค่าบริการและส่วนกลางสำนักงาน', 'ค่าใช้จ่าย', 74),
  ('53032.05', 'ค่ารักษาความปลอดภัย', 'ค่าใช้จ่าย', 75),
  ('53032.06', 'ค่ารักษาความสะอาด', 'ค่าใช้จ่าย', 76),
  ('53032.07', 'ค่าวารสารและสมาชิก', 'ค่าใช้จ่าย', 77),
  ('53032.99', 'ค่าใช้จ่ายสำนักงานอื่นๆ', 'ค่าใช้จ่าย', 78),
  ('53041', 'ค่าเบี้ยประกันภัย-สินค้าและอาคาร', 'ค่าใช้จ่าย', 79),
  ('53042', 'ค่าเบี้ยประกันภัย-ยานพาหนะ', 'ค่าใช้จ่าย', 80),
  ('53043', 'ค่าเบี้ยประกันภัย-พนักงาน', 'ค่าใช้จ่าย', 81),
  ('53049', 'ค่าเบี้ยประกันภัยอื่นๆ', 'ค่าใช้จ่าย', 82),
  ('53050', 'ค่าเช่า', 'ค่าใช้จ่าย', 83),
  ('53060', 'ค่าซ่อมแซมและบำรุงรักษา', 'ค่าใช้จ่าย', 84),
  ('53070', 'ค่าใช้จ่ายในการวิจัยและพัฒนา', 'ค่าใช้จ่าย', 85),
  ('53101', 'ค่าทำบัญชี', 'ค่าใช้จ่าย', 86),
  ('53102', 'ค่าสอบบัญชี', 'ค่าใช้จ่าย', 87),
  ('53103', 'ค่าบริการด้านกฎหมาย', 'ค่าใช้จ่าย', 88),
  ('53111', 'ค่าบริการให้คำแนะนำและปรึกษา', 'ค่าใช้จ่าย', 89),
  ('53112', 'ค่าบริหารจัดการ', 'ค่าใช้จ่าย', 90),
  ('53113', 'ค่าโปรแกรมและแอปพลิเคชัน', 'ค่าใช้จ่าย', 91),
  ('53114', 'ค่าจ้างฟรีแลนซ์', 'ค่าใช้จ่าย', 92),
  ('53115', 'ค่าจ้างรับเหมา', 'ค่าใช้จ่าย', 93),
  ('53116', 'ค่าจ้างตามสัญญาจ้างทำของ', 'ค่าใช้จ่าย', 94),
  ('53119', 'ค่าบริการอื่นๆ', 'ค่าใช้จ่าย', 95),
  ('53211', 'ค่าธรรมเนียมธนาคาร', 'ค่าใช้จ่าย', 96),
  ('53212', 'ค่าธรรมเนียมบัตรเครดิต', 'ค่าใช้จ่าย', 97),
  ('53219', 'ค่าธรรมเนียมอื่นๆ', 'ค่าใช้จ่าย', 98),
  ('53731', 'ค่าภาษีโรงเรือนและบำรุงท้องที่', 'ค่าใช้จ่าย', 99),
  ('53732', 'ค่าภาษีป้าย', 'ค่าใช้จ่าย', 100),
  ('53733', 'ค่าภาษียานพาหนะ', 'ค่าใช้จ่าย', 101),
  ('53738', 'ค่าใช้จ่ายภาษีเงินได้รอการตัดบัญชี', 'ค่าใช้จ่าย', 102),
  ('53739', 'ค่าภาษีอื่นๆ', 'ค่าใช้จ่าย', 103),
  ('54100', 'ดอกเบี้ยจ่าย', 'ค่าใช้จ่าย', 104),
  ('54300', 'ค่าธรรมเนียมเงินกู้', 'ค่าใช้จ่าย', 105),
  ('55000', 'ภาษีเงินได้นิติบุคคล', 'ค่าใช้จ่าย', 106),
  ('58311', 'หนี้สงสัยจะสูญ', 'ค่าใช้จ่าย', 107),
  ('58312', 'หนี้สูญ', 'ค่าใช้จ่าย', 108),
  ('58611', 'ค่าเสื่อมราคา อุปกรณ์สำนักงาน', 'ค่าใช้จ่าย', 109),
  ('58612', 'ค่าเสื่อมราคา คอมพิวเตอร์', 'ค่าใช้จ่าย', 110),
  ('58613', 'ค่าเสื่อมราคา เครื่องตกแต่งสำนักงาน', 'ค่าใช้จ่าย', 111),
  ('58614', 'ค่าเสื่อมราคา ยานพาหนะ', 'ค่าใช้จ่าย', 112),
  ('58711', 'ค่าตัดจำหน่าย ซอฟต์แวร์คอมพิวเตอร์', 'ค่าใช้จ่าย', 113),
  ('59880', 'กำไร/ขาดทุนจากอัตราแลกเปลี่ยนที่ยังไม่รับรู้', 'ค่าใช้จ่าย', 114),
  ('59910', 'ค่าใช้จ่ายเบ็ดเตล็ด', 'ค่าใช้จ่าย', 115),
  ('59970', 'ค่าบริจาคการกุศล', 'ค่าใช้จ่าย', 116),
  ('59991', 'รายจ่ายต้องห้าม', 'ค่าใช้จ่าย', 117),
  ('59992', 'ภาษีซื้อขอคืนไม่ได้/ต้องห้าม', 'ค่าใช้จ่าย', 118),
  ('59993', 'ภาษีซื้อไม่ขอคืน', 'ค่าใช้จ่าย', 119),
  ('59994', 'เครดิตภาษีซื้อไม่ขอคืน', 'ค่าใช้จ่าย', 120),
  ('59995', 'เบี้ยปรับเงินเพิ่ม', 'ค่าใช้จ่าย', 121)
;

-- ---------------------------------------------------------------------
-- 3) หมวดค่าใช้จ่ายโรงงาน → ผังบัญชี (ตั้งค่าได้ · ผู้บริหาร/การเงิน)
-- ---------------------------------------------------------------------
create table public.expense_categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  account_code text not null references public.flowaccount_accounts (code),
  is_active boolean not null default true,
  sort_order integer not null default 100,
  notes text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.expense_categories is 'หมวดค่าใช้จ่ายโรงงาน ผูกรหัสผังบัญชี FlowAccount (เช่น ค่าไฟฟ้า → 53031.01)';
create unique index expense_categories_name_idx on public.expense_categories (lower(btrim(name)));
insert into public.expense_categories (name, account_code, sort_order) values
  ('ซื้อวัตถุดิบ/บรรจุภัณฑ์', '51111.01', 1),
  ('ค่าขนส่ง', '52031', 2),
  ('ค่าไฟฟ้า', '53031.01', 3),
  ('ค่าน้ำประปา', '53031.02', 4),
  ('ค่าซ่อมแซมและบำรุงรักษา', '53060', 5),
  ('เงินเดือน ค่าแรง', '53011.01', 6),
  ('ค่าวิจัยและพัฒนา (R&D)', '53070', 7),
  ('ค่าจ้างรับเหมา', '53115', 8),
  ('วัสดุสิ้นเปลือง', '53032.03', 9),
  ('ค่าใช้จ่ายเบ็ดเตล็ด', '59910', 10);

-- ---------------------------------------------------------------------
-- 4) บันทึกการส่งออก FlowAccount
-- ---------------------------------------------------------------------
create table public.flowaccount_exports (
  id uuid primary key default gen_random_uuid(),
  export_type text not null check (export_type in ('contacts', 'products', 'contact_changes', 'expenses', 'sales', 'reports')),
  period_start date,
  period_end date,
  row_count integer not null check (row_count >= 0),
  file_name text not null,
  note text,
  device text,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
comment on table public.flowaccount_exports is 'ประวัติไฟล์ที่ส่งออกให้ FlowAccount (ชนิด จำนวนแถว ผู้ส่ง เวลา)';
create index flowaccount_exports_type_idx on public.flowaccount_exports (export_type, created_at);

create table public.flowaccount_contact_exports (
  id uuid primary key default gen_random_uuid(),
  export_id uuid not null references public.flowaccount_exports (id),
  contact_kind text not null check (contact_kind in ('customer', 'supplier')),
  contact_id uuid not null,
  contact_code text not null,
  row_snapshot jsonb not null,           -- ค่าที่ส่งออกไปจริง (ใช้เทียบ "แก้ไขหลังส่ง") — บันทึกประวัติ ไม่ใช่ข้อมูลหลัก
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now(),
  updated_by uuid
);
create index flowaccount_contact_exports_contact_idx on public.flowaccount_contact_exports (contact_kind, contact_id, created_at);

do $$
declare
  table_name text;
begin
  foreach table_name in array array['flowaccount_accounts', 'expense_categories', 'flowaccount_exports', 'flowaccount_contact_exports'] loop
    execute format(
      'create trigger %I before insert or update on public.%I
         for each row execute function public.set_audit_columns()',
      table_name || '_set_audit_columns', table_name);
    execute format(
      'create trigger %I after insert or update or delete on public.%I
         for each row execute function public.write_audit_log()',
      table_name || '_write_audit_log', table_name);
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on public.%I from anon', table_name);
  end loop;
end;
$$;
create policy flowaccount_accounts_select on public.flowaccount_accounts for select to authenticated using (public.is_active_staff());
create policy expense_categories_select on public.expense_categories for select to authenticated using (public.is_active_staff());
create policy expense_categories_insert on public.expense_categories for insert to authenticated with check (public.can_see_billing());
create policy expense_categories_update on public.expense_categories for update to authenticated
  using (public.can_see_billing()) with check (public.can_see_billing());
create policy flowaccount_exports_select on public.flowaccount_exports for select to authenticated using (public.can_see_billing());
create policy flowaccount_contact_exports_select on public.flowaccount_contact_exports for select to authenticated using (public.can_see_billing());

-- ---------------------------------------------------------------------
-- 5) ฟังก์ชัน
-- ---------------------------------------------------------------------

-- แถวผู้ติดต่อพร้อมส่งออก (1 แถว = 1 รายใน FlowAccount) · เฉพาะผู้บริหาร/การเงิน
--   ลูกค้า → ประเภท "ลูกค้า" · Supplier → "ผู้จำหน่าย" · Supplier ที่จับคู่ลูกค้าแล้ว → รวมกับลูกค้าเป็น "ผู้จำหน่ายและลูกค้า" (รหัส CU)
--   เครดิต: ลูกค้า = customer_finance_terms · Supplier = payment_terms_days · รวมกัน = ของลูกค้า
--   last_* = การส่งออกครั้งล่าสุดของรายนี้ (ว่าง = ยังไม่เคยส่ง)
create function public.flowaccount_contact_rows()
returns table (
  contact_kind text,
  contact_id uuid,
  linked_supplier_id uuid,
  contact_code text,
  business_name text,
  contact_type text,
  business_type text,
  tax_id text,
  branch_name text,
  branch_code text,
  billing_address text,
  postal_code text,
  shipping_address text,
  office_phone text,
  fax text,
  website text,
  contact_person text,
  email text,
  mobile_phone text,
  credit_days integer,
  bank_name text,
  bank_account_name text,
  bank_account_number text,
  bank_branch_code text,
  bank_branch_name text,
  bank_account_type text,
  note text,
  is_active boolean,
  last_exported_at timestamptz,
  last_snapshot jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.can_see_billing() then
    raise exception 'เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
  return query
  with contacts as (
    select 'customer'::text as kind, customer.id, linked.id as linked_id, customer.contact_code, customer.name,
           case when linked.id is null then 'ลูกค้า' else 'ผู้จำหน่ายและลูกค้า' end as type_text,
           customer.business_type, customer.tax_id, customer.branch_name, customer.branch_code,
           coalesce(nullif(btrim(customer.billing_address), ''), customer.address) as billing,
           customer.postal_code, customer.address as shipping, customer.phone, customer.fax, customer.website,
           customer.contact_name, customer.email, customer.mobile_phone,
           coalesce(terms.credit_days, linked.payment_terms_days) as credit,
           coalesce(customer.bank_name, linked.bank_name) as bank,
           case when customer.bank_name is not null then customer.bank_account_name else linked.bank_account_name end as account_name,
           case when customer.bank_name is not null then customer.bank_account_number else linked.bank_account_number end as account_number,
           case when customer.bank_name is not null then customer.bank_branch_code else linked.bank_branch_code end as bank_branch_code,
           case when customer.bank_name is not null then customer.bank_branch_name else linked.bank_branch_name end as bank_branch_name,
           case when customer.bank_name is not null then customer.bank_account_type else linked.bank_account_type end as account_type,
           customer.notes, customer.is_active
    from public.customers as customer
    left join public.customer_finance_terms as terms on terms.customer_id = customer.id
    left join public.suppliers as linked on linked.same_as_customer_id = customer.id
    union all
    select 'supplier', supplier.id, null, supplier.contact_code, supplier.name, 'ผู้จำหน่าย',
           supplier.business_type, supplier.tax_id, supplier.branch_name, supplier.branch_code,
           coalesce(nullif(btrim(supplier.billing_address), ''), supplier.address), supplier.postal_code, supplier.address,
           supplier.phone, supplier.fax, supplier.website, supplier.contact_name, supplier.email, supplier.mobile_phone,
           supplier.payment_terms_days, supplier.bank_name, supplier.bank_account_name, supplier.bank_account_number,
           supplier.bank_branch_code, supplier.bank_branch_name, supplier.bank_account_type, supplier.notes, supplier.is_active
    from public.suppliers as supplier
    where supplier.same_as_customer_id is null
  )
  select contacts.kind, contacts.id, contacts.linked_id, contacts.contact_code, contacts.name, contacts.type_text,
         case when contacts.business_type = 'individual' then 'บุคคลธรรมดา' else 'นิติบุคคล' end,
         contacts.tax_id, contacts.branch_name, contacts.branch_code, contacts.billing, contacts.postal_code, contacts.shipping,
         contacts.phone, contacts.fax, contacts.website, contacts.contact_name, contacts.email, contacts.mobile_phone,
         contacts.credit, contacts.bank, contacts.account_name, contacts.account_number, contacts.bank_branch_code,
         contacts.bank_branch_name, contacts.account_type, contacts.notes, contacts.is_active,
         last_export.created_at, last_export.row_snapshot
  from contacts
  left join lateral (
    select item.created_at, item.row_snapshot from public.flowaccount_contact_exports as item
    where item.contact_kind = contacts.kind and item.contact_id = contacts.id
    order by item.created_at desc limit 1
  ) as last_export on true
  order by contacts.contact_code;
end;
$$;

-- บันทึกว่าส่งออกแล้ว · contacts = [{ "contact_kind": "customer", "contact_id": uuid, "contact_code": "CU-0001", "snapshot": {...} }]
-- export_type: contacts (ผู้ติดต่อใหม่) · products · contact_changes (รายงานแก้ไขหลังส่ง — บันทึก snapshot ใหม่ = รับทราบแล้ว)
create function public.record_flowaccount_export(
  export_type text,
  file_name text,
  row_count integer,
  contacts jsonb default '[]'::jsonb,
  period_start date default null,
  period_end date default null,
  note text default null,
  device text default null
)
returns public.flowaccount_exports
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_export public.flowaccount_exports;
  item jsonb;
begin
  if not public.can_see_billing() then
    raise exception 'ส่งออกได้เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
  if nullif(btrim(file_name), '') is null or row_count is null or row_count < 0 then
    raise exception 'ข้อมูลไฟล์ส่งออกไม่ครบ' using errcode = 'check_violation';
  end if;
  insert into public.flowaccount_exports (export_type, period_start, period_end, row_count, file_name, note, device, created_by)
  values (record_flowaccount_export.export_type, period_start, period_end, row_count, btrim(file_name),
          nullif(btrim(note), ''), left(nullif(btrim(device), ''), 300), auth.uid())
  returning * into saved_export;
  for item in select * from jsonb_array_elements(coalesce(contacts, '[]'::jsonb)) loop
    if item ->> 'contact_kind' not in ('customer', 'supplier') then
      raise exception 'ชนิดผู้ติดต่อไม่ถูกต้อง' using errcode = 'check_violation';
    end if;
    insert into public.flowaccount_contact_exports (export_id, contact_kind, contact_id, contact_code, row_snapshot, created_by)
    values (saved_export.id, item ->> 'contact_kind', (item ->> 'contact_id')::uuid, item ->> 'contact_code',
            coalesce(item -> 'snapshot', '{}'::jsonb), auth.uid());
  end loop;
  return saved_export;
end;
$$;

-- จับคู่/ยกเลิกจับคู่ Supplier = ลูกค้ารายเดียวกัน (ผู้บริหาร/การเงิน) · target_customer_id ว่าง = ยกเลิก
create function public.link_supplier_to_customer(target_supplier_id uuid, target_customer_id uuid)
returns public.suppliers
language plpgsql
security definer
set search_path = ''
as $$
declare
  saved_row public.suppliers;
begin
  if not public.can_see_billing() then
    raise exception 'จับคู่ได้เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
  if target_customer_id is not null and exists (
    select 1 from public.suppliers where same_as_customer_id = target_customer_id and id <> target_supplier_id) then
    raise exception 'ลูกค้ารายนี้จับคู่กับ Supplier อื่นแล้ว' using errcode = 'unique_violation';
  end if;
  update public.suppliers set same_as_customer_id = target_customer_id where id = target_supplier_id returning * into saved_row;
  if saved_row.id is null then
    raise exception 'ไม่พบ Supplier' using errcode = 'no_data_found';
  end if;
  return saved_row;
end;
$$;

-- สินค้าสำหรับ FlowAccount (ตั้งเป็น "ไม่นับสต็อก/บริการ") · ราคาขายล่าสุดต่อหน่วยเล็กสุด (ซอง) ก่อน VAT
--   ราคาตั้งที่ชั้นใหญ่ (เช่น 4,050 บาท/ลัง 900 ซอง) → แปลงเป็น 4.50 บาท/ซอง · ไม่มีราคา = ว่าง
create function public.flowaccount_product_rows()
returns table (sku_id uuid, sku_code text, sku_name text, unit_name text, unit_price numeric, customer_name text, is_active boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not public.can_see_billing() then
    raise exception 'เฉพาะผู้บริหารหรือการเงิน' using errcode = 'insufficient_privilege';
  end if;
  return query
  select sku.id, sku.code, sku.name,
         (select level_row.unit_name from public.sku_packaging_levels as level_row where level_row.sku_id = sku.id and level_row.level = 1),
         (select round(price.unit_price / nullif(public.sku_base_units_per_level(sku.id, price.packaging_level), 0), 4)
          from public.sku_prices as price
          where price.sku_id = sku.id and price.effective_from <= (now() at time zone 'Asia/Bangkok')::date
          order by price.effective_from desc, price.created_at desc limit 1),
         customer.name, sku.is_active
  from public.skus as sku
  left join public.customers as customer on customer.id = sku.customer_id
  order by sku.code;
end;
$$;

do $$
declare
  function_signature text;
begin
  foreach function_signature in array array[
    'public.flowaccount_contact_rows()',
    'public.record_flowaccount_export(text, text, integer, jsonb, date, date, text, text)',
    'public.link_supplier_to_customer(uuid, uuid)',
    'public.flowaccount_product_rows()'
  ] loop
    execute format('revoke all on function %s from public, anon', function_signature);
    execute format('grant execute on function %s to authenticated', function_signature);
  end loop;
end;
$$;

-- ประวัติการส่งออก + ชื่อผู้ส่ง
create view public.v_flowaccount_exports
with (security_invoker = true)
as
select export_row.*, coalesce(nullif(actor.nickname, ''), actor.full_name) as created_by_name
from public.flowaccount_exports as export_row
left join public.profiles as actor on actor.id = export_row.created_by
where public.can_see_billing();
revoke all on public.v_flowaccount_exports from anon, public;
grant select on public.v_flowaccount_exports to authenticated;

-- #####################################################################
-- บันทึกว่ารัน migration ไหนไปแล้ว (รูปแบบเดียวกับ Supabase CLI)
-- #####################################################################

create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (
  version text primary key,
  statements text[],
  name text
);
insert into supabase_migrations.schema_migrations (version, name) values
  ('202612071000', 'flowaccount_master_data')
on conflict (version) do nothing;

-- ตรวจครั้งสุดท้าย: ต้องมีครบทุกเลข
do $$
begin
  if (select count(*) from supabase_migrations.schema_migrations
      where version in ('202612071000')) <> 1 then
    raise exception 'บันทึกเลข migration ไม่ครบ';
  end if;
end;
$$;

commit;
