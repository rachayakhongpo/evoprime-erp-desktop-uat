-- =====================================================================
-- ข้อมูลตัวอย่างสำหรับคู่มือ (รันหลังชุดเทสต์ฐานข้อมูล tests/db/*.sql ที่เดินขั้นตอนจริงครบวงจร)
-- ทำอะไร: เปลี่ยนชื่อ/ข้อความจากเทสต์ให้เป็น "ข้อมูลตัวอย่าง" ที่อ่านแล้วเข้าใจ · ไม่มีชื่อสารจริง ไม่มีข้อมูลจริง
--   - ผู้ใช้ 1 คนต่อตำแหน่ง (ชื่อสมมติ) · สารทุกตัวเป็น "สารตัวอย่าง …" · ลูกค้า/Supplier เป็นชื่อสมมติ
--   - เปิดกติกาแจ้งเตือน LINE กลับ (เทสต์บางไฟล์ปิดไว้) · ตั้งค่าบัญชีกลับค่าเริ่มต้น
-- ใช้เฉพาะฐานข้อมูลชั่วคราวของสคริปต์ npm run manuals — ห้ามรันบน Supabase จริง
-- =====================================================================
set session_replication_role = replica;  -- ข้าม trigger (audit/ล็อกเดือน) ระหว่างเปลี่ยนชื่อ

-- ---------------------------------------------------------------------
-- ผู้ใช้ตัวอย่าง (ชื่อสมมติ)
-- ---------------------------------------------------------------------
update public.profiles as profile
set full_name = sample.full_name, nickname = sample.nickname, is_active = true
from (values
  ('00000000-0000-0000-0000-000000000001', 'วิภา ศรีสุข', 'วิภา'),
  ('00000000-0000-0000-0000-000000000002', 'ธนา วิจัยดี', 'ธนา'),
  ('00000000-0000-0000-0000-000000000003', 'มาลี จัดหา', 'มาลี'),
  ('00000000-0000-0000-0000-000000000004', 'สมชาย คลังดี', 'ชาย'),
  ('00000000-0000-0000-0000-000000000005', 'อรทัย ตรวจละเอียด', 'อร'),
  ('00000000-0000-0000-0000-000000000006', 'ปิยะ วางแผน', 'ปิยะ'),
  ('00000000-0000-0000-0000-000000000007', 'ประยุทธ ผลิตไว', 'ยุทธ'),
  ('00000000-0000-0000-0000-000000000008', 'สุดา แพ็คสวย', 'สุดา'),
  ('00000000-0000-0000-0000-000000000009', 'นิด ช่วยงาน', 'นิด'),
  ('00000000-0000-0000-0000-00000000000a', 'กิตติ ดูแลโรงงาน', 'กิต'),
  ('00000000-0000-0000-0000-00000000000b', 'พนักงานใหม่ ตัวอย่าง', null),
  ('00000000-0000-0000-0000-00000000000c', 'จันทร์เพ็ญ บัญชีดี', 'เพ็ญ'),
  ('00000000-0000-0000-0000-00000000000d', 'ศิริพร หัวหน้าบัญชี', 'พร'),
  ('00000000-0000-0000-0000-0000000000e2', 'ผู้บริหาร 2 ตัวอย่าง', null),
  ('00000000-0000-0000-0000-00000000000f', 'เดชา ดูแลระบบ', 'เดช')
) as sample (id, full_name, nickname)
where profile.id = sample.id::uuid;
update auth.users set email = replace(replace(email, '@test.local', '@example.com'), 'chief-accountant', 'chief_accountant');

-- ---------------------------------------------------------------------
-- แทนคำจากเทสต์ทุกคอลัมน์ข้อความ (รวม audit_log / jsonb) — ลำดับสำคัญ: คำยาวก่อนคำสั้น
-- ---------------------------------------------------------------------
create temporary table sample_words (sort_order numeric, from_text text, to_text text);
insert into sample_words values
  (1, 'คอลลาเจนผสมวิตามินซี', 'ผงชงตัวอย่าง A'),
  (2, 'คอลลาเจนไดเปปไทด์', 'สารตัวอย่าง B'),
  (3, 'วิตามินซี', 'สารตัวอย่าง A'),
  (4, 'คอลลาเจน', 'สารตัวอย่าง B'),
  (5, 'วิตามินตัวอย่าง', 'สารตัวอย่าง D'),
  (6, 'วิตามิน', 'สารตัวอย่าง'),
  (7, 'ซิลิก้าเจล', 'สารกันชื้น'),
  (8, 'เครื่องดื่มผงรสส้ม', 'ผงชงตัวอย่าง C'),
  (9, 'การไฟฟ้าส่วนภูมิภาค (เทสต์)', 'ค่าไฟฟ้า (ผู้รับเงินตัวอย่าง)'),
  (10, 'ลูกค้าทดสอบ จำกัด', 'บริษัท แบรนด์ตัวอย่าง จำกัด'),
  (11, 'บริษัท ทดสอบซัพพลาย จำกัด', 'บริษัท วัตถุดิบตัวอย่าง จำกัด'),
  (12, 'สินค้าทดสอบ', 'สินค้าตัวอย่าง'),
  (13, 'ทดสอบ', 'ตัวอย่าง'),
  (14, 'เทสต์', 'ตัวอย่าง'),
  (15, 'SKU-TEST', 'SKU-DEMO'),
  (16, '@test.local', '@example.com'),
  -- ค่าใช้จ่ายจากเทสต์ชุด 27 → รายการค่าใช้จ่ายโรงงานที่อ่านเข้าใจ (ก่อนแทน 'ชุด27-')
  (16.1, 'ชุด27-ใหญ่', 'ค่าซ่อมบำรุงเครื่องบรรจุซอง'),
  (16.2, 'ชุด27-เล็ก', 'ค่าวัสดุสิ้นเปลืองไลน์ผลิต'),
  (16.3, 'ชุด27-หัวหน้าบันทึก', 'ค่าอุปกรณ์ความปลอดภัย'),
  (16.4, 'ชุด27-จ่ายเลย', 'ค่าน้ำประปา'),
  (16.5, 'ชุด27-เงินสดย่อย', 'ค่าเครื่องเขียน (เงินสดย่อย)'),
  (16.6, 'ชุด27-แก้ยอด', 'ค่าทำความสะอาดห้องผลิต'),
  (16.7, 'ชุด27-ไม่อนุมัติ', 'ค่ารับรองลูกค้า'),
  (16.8, 'ตกหล่น', 'ค่าไปรษณีย์ส่งเอกสาร'),
  (17, 'ชุด27-', 'บิล ');

do $$
declare
  target record;
  word record;
  expression text;
begin
  for target in
    select c.table_name, c.column_name, c.data_type
    from information_schema.columns as c
    join information_schema.tables as t on t.table_schema = c.table_schema and t.table_name = c.table_name
    where c.table_schema = 'public' and t.table_type = 'BASE TABLE'
      and c.data_type in ('text', 'character varying', 'jsonb')
      and c.is_generated = 'NEVER'
  loop
    expression := case when target.data_type = 'jsonb' then format('%I::text', target.column_name)
                       else format('%I', target.column_name) end;
    for word in select * from sample_words order by sort_order loop
      expression := format('replace(%s, %L, %L)', expression, word.from_text, word.to_text);
    end loop;
    if target.data_type = 'jsonb' then
      expression := expression || '::jsonb';
    end if;
    execute format('update public.%I set %I = %s where %I::text ~ %L',
      target.table_name, target.column_name, expression, target.column_name,
      (select string_agg(regexp_replace(from_text, '([.()@])', '\\\1', 'g'), '|') from sample_words));
  end loop;
end;
$$;

-- ชื่อสารที่ยังไม่มีชื่อ (เทสต์สร้างแบบไม่ใส่ชื่อ) → ตั้งชื่อตัวอย่าง
update public.material_secrets set name = 'สารตัวอย่าง ' || material_id::text
where name is null or btrim(name) = '';

-- ---------------------------------------------------------------------
-- ตั้งค่ากลับค่าเริ่มต้น (เทสต์บางไฟล์เปลี่ยนไว้)
-- ---------------------------------------------------------------------
update public.notification_rules set is_enabled = true;
update public.accounting_settings set payment_approval_limit = 50000, expense_approval_limit = 5000,
  deposit_hold_enabled = true, deposit_production_lock_enabled = false;
update public.profiles set view_as_position = null;
update public.profiles set can_switch_role = true where id = '00000000-0000-0000-0000-000000000001';

-- ---------------------------------------------------------------------
-- ปริมาณให้สมจริง (คำตอบ PR #35 ข้อ 4): เทสต์รับเข้า 100,000-1,000,000 kg เพื่อไม่ให้สต็อกพอ
--   → ปรับยอดรับเข้า/QC ผ่านของ lot นั้นให้คงเหลือหลักร้อย-พัน kg (ยอดคงเหลือคำนวณจาก movements เสมอ)
--   ตัวอย่าง: lot รับ 1,000,000 kg ใช้ไปสุทธิ 304.51 → รับ 1,154.51 kg · คงเหลือ 850 kg
--   (เลข lot ไม่คงที่ระหว่างรอบ → เลือกจากยอดรับเข้าแทนเลข lot)
-- ---------------------------------------------------------------------
-- 1) "เติม WIP ตัวอย่าง" ของสาร kg: 20,000 → 200 และคืน 20,00x → 20x (ผลต่างเท่าเดิม)
create temporary table sample_wip_lots as
select distinct movement.lot_id
from public.stock_movements as movement
join public.lots as lot on lot.id = movement.lot_id
join public.materials as material on material.id = lot.material_id
where movement.reason = 'เติม WIP ตัวอย่าง' and movement.quantity = 20000 and material.stock_unit = 'kg';
update public.stock_movements
set quantity = quantity - 19800
where lot_id in (select lot_id from sample_wip_lots)
  and ((movement_type = 'issue' and reason = 'เติม WIP ตัวอย่าง' and quantity = 20000)
       or (movement_type = 'return' and quantity > 20000));

-- 2) lot ที่รับเข้า ≥ 100,000 → ลดยอดรับเข้า + QC ผ่าน ให้คงเหลือรวมของ lot = เป้าหมาย
--    เป้าหมาย: สาร kg = 1,200 / 850 kg (lot แรก/ถัดไป) · บรรจุภัณฑ์ = 95,000 ชิ้น
create temporary table sample_lot_targets as
select lot.id as lot_id,
       receipt.quantity as received,
       (select coalesce(sum(balance.quantity), 0) from public.v_lot_location_balances as balance
        where balance.lot_id = lot.id) as balance,
       case when material.stock_unit = 'kg'
            then case when row_number() over (partition by material.id order by lot.lot_number) = 1 then 1200 else 850 end
            else 95000 end as target
from public.lots as lot
join public.materials as material on material.id = lot.material_id
join public.stock_movements as receipt on receipt.lot_id = lot.id and receipt.movement_type = 'receive_non_po'
where receipt.quantity >= 100000;
update public.stock_movements as movement
set quantity = movement.quantity - (target.balance - target.target)
from sample_lot_targets as target
where movement.lot_id = target.lot_id and movement.movement_type in ('receive_non_po', 'qc_release')
  and target.balance > target.target;

update public.stock_movements set note = replace(note, 'ระบบ 20002 ชั่งได้ 20001', 'ระบบ 202 ชั่งได้ 201')
where note like '%ระบบ 20002 ชั่งได้ 20001%';
update public.stock_movements set note = replace(note, 'ระบบ 20002 ชั่งได้ 20002', 'ระบบ 202 ชั่งได้ 202')
where note like '%ระบบ 20002 ชั่งได้ 20002%';

-- ต้นทุนต่อ lot ที่เทสต์ใส่ 99 บาททุกชนิด → ราคาตามจริงของสารตัวอย่าง (บาท/kg · ซองบาท/ใบ)
update public.lot_unit_costs as cost
set unit_cost = case material.code when 'M-0001' then 175 when 'M-0002' then 48.5 when 'M-0003' then 0.55 end
from public.lots as lot
join public.materials as material on material.id = lot.material_id
where lot.id = cost.lot_id and cost.unit_cost = 99 and material.code in ('M-0001', 'M-0002', 'M-0003');

set session_replication_role = origin;
