/**
 * ตัวกลางอ่าน/เขียนฐานข้อมูล (ใช้ร่วมทุกโมดูล)
 * ทำอะไร: ห่อ supabase.from(...) / rpc(...) ให้คืนผลแบบเดียวกัน { ok, data, errorMessage }
 *         หน้าจอแสดง errorMessage (ไทย) ได้ทันที ไม่ต้องจัดการ error เองทุกจุด
 * กติกาสำคัญ:
 *  - สิทธิ์ทั้งหมดตัดสินที่ฐานข้อมูล (RLS) — ไฟล์นี้ไม่ตรวจสิทธิ์เอง
 *  - ไม่มีคำสั่งลบ (ข้อมูลหลักใช้ is_active = false แทน) ยกเว้นที่ระบุชัด เช่น รายการใน BOM ร่าง
 *  - บัญชีอ่านอย่างเดียว (ผู้พัฒนาระบบ ชุด 28): เพิ่ม/แก้/ลบ/อัปโหลด/Edge Function ที่เขียน → ไม่ส่งไปเลย
 *    ขึ้น "บัญชีผู้พัฒนาระบบดูได้อย่างเดียว" + จดลง audit (log_read_only_denial)
 *    RPC ส่งไปให้ฐานข้อมูลตัดสิน (รายงาน = อ่าน ผ่าน · อนุมัติ/ปิดเดือน = ฐานข้อมูลปฏิเสธ → แปลงเป็นข้อความเดียวกัน + จด)
 */
import { translateDatabaseError } from './db-errors.js';
import {
  READ_ONLY_MESSAGE,
  currentScreen,
  isAlwaysAllowedRpc,
  isReadOnlyDatabaseError,
  isWriteFunction,
} from './read-only.js';

function success(data) {
  return { ok: true, data, errorMessage: null };
}

function failure(error) {
  console.error(error);
  return { ok: false, data: null, errorMessage: translateDatabaseError(error) };
}

async function run(buildQuery) {
  try {
    const { data, error } = await buildQuery();
    return error ? failure(error) : success(data);
  } catch (error) {
    return failure(error);
  }
}

/**
 * @param {object} client supabase client
 * @param {{ isReadOnly?: () => boolean }} [options] isReadOnly = ผู้ใช้ตอนนี้เป็นบัญชีอ่านอย่างเดียวไหม (ดูตำแหน่งจริง)
 */
export function createDataService(client, { isReadOnly = () => false } = {}) {
  // จดว่ากดเขียนแล้วถูกปฏิเสธ (ไม่รอผล · จดไม่สำเร็จก็ไม่กระทบหน้าจอ)
  function logDenial(action) {
    Promise.resolve()
      .then(() =>
        client.rpc('log_read_only_denial', {
          denied_action: action,
          denied_target: currentScreen(),
        })
      )
      .catch((error) => console.error(error));
  }

  function denied(action) {
    logDenial(action);
    return { ok: false, data: null, errorMessage: READ_ONLY_MESSAGE, readOnly: true };
  }

  // ห่อคำสั่งเขียน: บัญชีอ่านอย่างเดียว = ไม่ส่งไปฐานข้อมูล
  function write(action, buildQuery) {
    if (isReadOnly()) return Promise.resolve(denied(action));
    return run(buildQuery);
  }

  return {
    /**
     * อ่านหลายแถว
     * @param {string} relation ตารางหรือ view
     * @param {{ select?: string, order?: [string, boolean?][], filters?: [string, string, unknown][], limit?: number, offset?: number }} [options]
     *   offset: ข้ามกี่แถว (โหลดหน้าถัดไป · ใช้คู่กับ limit)
     *   filters: [['status', 'eq', 'open'], ['planned_start', 'gte', '2026-11-01']]
     */
    list(relation, { select = '*', order = [], filters = [], limit, offset = 0 } = {}) {
      return run(() => {
        let query = client.from(relation).select(select);
        for (const [column, operator, value] of filters)
          query = query.filter(column, operator, value);
        for (const [column, ascending = true] of order) query = query.order(column, { ascending });
        if (limit && offset) query = query.range(offset, offset + limit - 1);
        else if (limit) query = query.limit(limit);
        return query;
      });
    },

    /** อ่านแถวเดียวตาม id (ไม่พบ = data null) */
    getById(relation, id, select = '*') {
      return run(() => client.from(relation).select(select).eq('id', id).maybeSingle());
    },

    /** นับจำนวนแถว (ไม่ดึงข้อมูลจริง) */
    async count(relation, filters = []) {
      return run(async () => {
        let query = client.from(relation).select('id', { count: 'exact', head: true });
        for (const [column, operator, value] of filters)
          query = query.filter(column, operator, value);
        const { count, error } = await query;
        return { data: count ?? 0, error };
      });
    },

    insert(table, values, select = '*') {
      return write(`insert:${table}`, () =>
        client.from(table).insert(values).select(select).single()
      );
    },

    insertMany(table, rows) {
      return write(`insert:${table}`, () => client.from(table).insert(rows).select());
    },

    update(table, id, values, select = '*') {
      return write(`update:${table}`, () =>
        client.from(table).update(values).eq('id', id).select(select).maybeSingle()
      );
    },

    /** แก้แถวตามเงื่อนไข (ตารางที่ไม่มีคอลัมน์ id เช่น notification_rules) · ตัวอย่าง: updateWhere('t', [['event_type', 'eq', 'x']], {...}) */
    updateWhere(table, filters, values) {
      return write(`update:${table}`, () => {
        let query = client.from(table).update(values);
        for (const [column, operator, value] of filters)
          query = query.filter(column, operator, value);
        return query.select();
      });
    },

    /** ลบแถวตามเงื่อนไข (เช่น เหตุการณ์ → กลุ่ม ที่เป็นคีย์คู่) — ฐานข้อมูลตรวจสิทธิ์ด้วย RLS */
    removeWhere(table, filters) {
      return write(`delete:${table}`, () => {
        let query = client.from(table).delete();
        for (const [column, operator, value] of filters)
          query = query.filter(column, operator, value);
        return query;
      });
    },

    /** ลบได้เฉพาะตารางที่ฐานข้อมูลอนุญาต (เช่น รายการใน BOM ร่าง) */
    remove(table, id) {
      return write(`delete:${table}`, () => client.from(table).delete().eq('id', id));
    },

    /**
     * อัปโหลดไฟล์เข้า Storage (bucket ส่วนตัว) — สิทธิ์ตรวจด้วย policy ของ storage.objects
     * ตัวอย่าง: uploadFile('erp-attachments', 'restricted/lot/2026-11/abc.jpg', blob)
     */
    uploadFile(bucket, path, file, contentType = 'image/jpeg') {
      return write(`upload:${bucket}`, () =>
        client.storage.from(bucket).upload(path, file, { contentType, upsert: false })
      );
    },

    /** ลิงก์ชั่วคราวสำหรับเปิดรูป (หมดอายุใน expiresInSeconds) — ไฟล์ที่ไม่มีสิทธิ์จะไม่ได้ลิงก์ */
    signedUrls(bucket, paths, expiresInSeconds = 3600) {
      return run(() => client.storage.from(bucket).createSignedUrls(paths, expiresInSeconds));
    },

    /**
     * เรียก Edge Function (ส่ง token ของคนที่ login อยู่ไปให้อัตโนมัติ)
     * error จากฟังก์ชันของเราเป็น JSON { error: 'ข้อความไทย' } → อ่านมาแสดง
     */
    async invokeFunction(functionName, body) {
      if (isReadOnly() && isWriteFunction(functionName)) return denied(`function:${functionName}`);
      const externalFunctions = ['line-notify', 'drive-sync', 'audit-archive'];
      const enabled = (import.meta.env.VITE_UAT_EXTERNAL_FUNCTIONS ?? '')
        .split(',')
        .map((name) => name.trim());
      if (
        functionName === 'invite-employee' ||
        (externalFunctions.includes(functionName) && !enabled.includes(functionName))
      ) {
        return { ok: false, data: null, errorMessage: 'ยังไม่ได้เปิดบริการนี้สำหรับ Sandbox' };
      }
      try {
        const request = { body };
        if (functionName === 'create-employee') {
          const { data: auth, error: sessionError } = await client.auth.getSession();
          if (sessionError || !auth?.session?.access_token)
            return {
              ok: false,
              data: null,
              errorMessage: 'กรุณาเข้าสู่ระบบใหม่ก่อนสร้างบัญชีพนักงาน',
            };
          request.headers = { Authorization: `Bearer ${auth.session.access_token}` };
        }
        const { data, error } = await client.functions.invoke(functionName, request);
        if (!error) return success(data);
        let message = null;
        try {
          message = (await error.context?.json?.())?.error ?? null;
        } catch {
          message = null;
        }
        if (functionName === 'create-employee' && !message) {
          const status = error.context?.status;
          message =
            {
              401: 'Supabase ไม่รับเซสชันสำหรับสร้างบัญชี กรุณาเข้าสู่ระบบใหม่และลองอีกครั้ง',
              403: 'Supabase ปฏิเสธสิทธิ์เรียกบริการสร้างบัญชีพนักงาน',
              404: 'ไม่พบ Edge Function create-employee ใน Supabase Sandbox',
              429: 'ส่งคำขอถี่เกินไป กรุณารอสักครู่แล้วลองใหม่',
            }[status] ??
            (status >= 500 || error.name === 'FunctionsRelayError'
              ? 'บริการสร้างบัญชีมีปัญหา กรุณาตรวจ Logs ของ create-employee ใน Supabase Sandbox'
              : 'ติดต่อบริการสร้างบัญชีไม่ได้ กรุณาตรวจว่า deploy create-employee ใน Supabase Sandbox แล้ว');
        }
        if (functionName === 'check-recovery-email' && !message) {
          const status = error.context?.status;
          message =
            status === 404
              ? 'ไม่พบบริการตรวจสอบอีเมลใน Supabase Sandbox กรุณาติดต่อเจ้าหน้าที่'
              : status === 401 || status === 403
                ? 'Supabase ปฏิเสธการเรียกบริการตรวจสอบอีเมล กรุณาติดต่อเจ้าหน้าที่'
                : 'ติดต่อบริการตรวจสอบอีเมลไม่ได้ กรุณาลองใหม่หรือติดต่อเจ้าหน้าที่';
        }
        if (functionName !== 'create-employee') console.error(error);
        return { ok: false, data: null, errorMessage: message ?? translateDatabaseError(error) };
      } catch (error) {
        return failure(error);
      }
    },

    /** RPC: ฐานข้อมูลตัดสินเอง · บัญชีอ่านอย่างเดียวถูกปฏิเสธ → ข้อความเดียวกับปุ่มอื่น + จด */
    async rpc(functionName, parameters = {}) {
      if (!isReadOnly() || isAlwaysAllowedRpc(functionName)) {
        return run(() => client.rpc(functionName, parameters));
      }
      try {
        const { data, error } = await client.rpc(functionName, parameters);
        if (!error) return success(data);
        if (isReadOnlyDatabaseError(error)) return denied(`rpc:${functionName}`);
        return failure(error);
      } catch (error) {
        return failure(error);
      }
    },
  };
}
