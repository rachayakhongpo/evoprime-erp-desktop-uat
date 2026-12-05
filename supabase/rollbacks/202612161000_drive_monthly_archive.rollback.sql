-- ถอย migration 35: เก็บถาวรรายเดือนเข้า Google Drive
-- คำเตือน: สถานะ/ลิงก์ไฟล์ที่อัปโหลดหาย (ไฟล์ใน Google Drive ยังอยู่ครบ) · รันใหม่จะอัปโหลดซ้ำ (ชื่อเดิม = อัปเดตไฟล์เดิม)
begin;
-- สิทธิ์ service role เรียกรายงาน/ตัวเลข Dashboard (ใน Supabase จริง service role มีสิทธิ์นี้อยู่แล้วโดยปริยาย → ถอนเฉพาะที่ชุดนี้ให้เพิ่มไม่ได้แยก จึงคงไว้)
drop function if exists public.drive_attachment_candidates(integer);
drop function if exists public.drive_backup_rows(text, integer, integer);
drop function if exists public.drive_backup_tables();
drop view if exists public.v_drive_archive_attachment_summary;
drop table if exists public.drive_archive_attachments;
drop table if exists public.drive_archive_files;
delete from supabase_migrations.schema_migrations where version = '202612161000';
commit;
