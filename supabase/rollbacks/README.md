# Rollback ของ migration

Supabase CLI ไม่มีคำสั่งถอย migration อัตโนมัติ — ไฟล์ในโฟลเดอร์นี้คือสคริปต์ถอยของแต่ละ migration (ชื่อเดียวกัน + `.rollback.sql`)

**คำเตือน:** การถอย migration ที่สร้างตาราง = ลบตารางนั้นพร้อมข้อมูลข้างใน
ใช้เฉพาะเมื่อ migration เพิ่งรันและยังไม่มีข้อมูลจริง หรือหลัง backup แล้วเท่านั้น

วิธีใช้: ถอยจากไฟล์ใหม่สุดไปเก่าสุดทีละไฟล์ (Supabase Dashboard → SQL Editor → วางเนื้อหาไฟล์ → Run)
แล้วลบแถวของ migration นั้นใน `supabase_migrations.schema_migrations` (สคริปต์ทำให้แล้วในบรรทัดท้าย)
