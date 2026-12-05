/**
 * อัปโหลดไฟล์ปิดเดือนเข้า Google Drive ที่แชร์กับสำนักงานบัญชี (เฟส 4 PR #24)
 * ทำอะไร: เรียก Edge Function drive-sync (กุญแจ service account อยู่ใน Supabase secrets — ไม่อยู่ในหน้าเว็บ)
 *         → ฟังก์ชันอัปโหลดไฟล์รอบล่าสุดของเดือนเข้าโฟลเดอร์ "ปี-เดือน" และบันทึกลิงก์
 * กติกาสำคัญ: ห้ามทำให้งานหลัก (ปิดเดือน) ล้มเพราะอัปโหลดล้ม — คืนผลให้หน้าแสดง + กดอัปโหลดซ้ำได้
 * ตัวอย่าง: copyMonthFilesToDrive(dataService, '2026-11') → { ok: true, folderUrl: 'https://drive.google.com/…', uploaded: 5 }
 */
export async function copyMonthFilesToDrive(dataService, month) {
  try {
    const result = await dataService.invokeFunction('drive-sync', { period_month: `${month}-01` });
    if (!result.ok) return { ok: false, errorMessage: result.errorMessage };
    return {
      ok: true,
      folderUrl: result.data?.folder_url ?? null,
      uploaded: result.data?.uploaded ?? 0,
    };
  } catch (error) {
    return { ok: false, errorMessage: String(error?.message ?? error) };
  }
}
