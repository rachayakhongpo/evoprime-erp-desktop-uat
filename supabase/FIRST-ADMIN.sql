-- =====================================================================
-- FIRST-ADMIN.sql — ตั้ง "ผู้บริหาร" คนแรกของระบบ
-- ทำไมต้องมีไฟล์นี้: ผู้ใช้ใหม่ทุกคนเริ่มแบบ "ยังไม่มีตำแหน่ง" (ไม่เห็นข้อมูลใด ๆ)
--   และมีแต่ผู้บริหารที่กำหนดตำแหน่งให้คนอื่นได้ คนแรกจึงต้องตั้งผ่าน SQL Editor ครั้งเดียว
--
-- ก่อนรัน:
--   1. รัน supabase/ALL-MIGRATIONS.sql เสร็จแล้ว
--   2. Supabase Dashboard → Authentication → Users → Add user → Create new user
--      ใส่อีเมล + รหัสผ่าน (ติ๊ก Auto Confirm User)
--
-- วิธีรัน:
--   1. แก้อีเมลในบรรทัดที่มีลูกศร ← ด้านล่าง (บรรทัดเดียว)
--   2. SQL Editor → New query → วางทั้งไฟล์ → Run
--   3. ตารางผลลัพธ์ด้านล่างต้องแสดงชื่อ + ตำแหน่ง executive
--
-- รันซ้ำได้ปลอดภัย (ผลเหมือนเดิม) · ใช้ตั้งผู้บริหารคนที่ 2, 3 ได้ด้วยการเปลี่ยนอีเมลแล้วรันใหม่
-- (หลังเฟส 1 ข้อ 3 จะกำหนดตำแหน่งในหน้า "ตั้งค่า" ของระบบได้ ไม่ต้องใช้ไฟล์นี้)
-- =====================================================================

do $$
declare
  admin_email constant text := 'earthh.evo@gmail.com';   -- ← แก้อีเมลตรงนี้ (ต้องตรงกับที่สร้างใน Authentication)
  admin_user_id uuid;
  executive_count integer;
begin
  if to_regclass('public.profiles') is null then
    raise exception 'ยังไม่ได้รัน ALL-MIGRATIONS.sql — รันไฟล์นั้นก่อน';
  end if;

  select auth_user.id into admin_user_id
  from auth.users as auth_user
  where lower(auth_user.email) = lower(btrim(admin_email));

  if admin_user_id is null then
    raise exception 'ไม่พบผู้ใช้อีเมล % — สร้างใน Authentication → Users ก่อน แล้วรันไฟล์นี้ใหม่', admin_email;
  end if;

  -- ถ้าสร้าง login ไว้ก่อนรัน migration จะยังไม่มี profile → สร้างให้
  insert into public.profiles (id, full_name)
  values (admin_user_id, admin_email)
  on conflict (id) do nothing;

  update public.profiles
  set position_code = 'executive',
      is_active = true
  where id = admin_user_id;

  select count(*) into executive_count
  from public.profiles
  where position_code = 'executive' and is_active;

  raise notice 'ตั้ง % เป็นผู้บริหารแล้ว (ตอนนี้มีผู้บริหาร % คน)', admin_email, executive_count;
end;
$$;

-- ตรวจผล: รายชื่อผู้บริหารทั้งหมด
select
  auth_user.email as "อีเมล",
  profile.full_name as "ชื่อ",
  profile.position_code as "ตำแหน่ง",
  profile.is_active as "ใช้งานได้"
from public.profiles as profile
join auth.users as auth_user on auth_user.id = profile.id
where profile.position_code = 'executive'
order by auth_user.email;
