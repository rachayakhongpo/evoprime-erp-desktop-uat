/**
 * อ่านไฟล์ Excel (.xlsx) ในเบราว์เซอร์ — คู่กับ xlsx-writer.js (ใช้ fflate แตกไฟล์ zip ไม่ต้องพึ่งไลบรารีใหญ่)
 * ทำอะไร: คืนทุกชีตเป็นตาราง [[ค่าแถว 1], [ค่าแถว 2], ...] · ค่าเป็นข้อความหรือตัวเลขตามที่เก็บในไฟล์
 * รองรับ: ข้อความใช้ร่วม (sharedStrings) · ข้อความในเซลล์ (inlineStr) · สูตร (อ่านผลลัพธ์ที่บันทึกไว้) · TRUE/FALSE
 * กติกาสำคัญ: วันที่ใน Excel เก็บเป็นตัวเลข (เช่น 46600) → แปลงด้วย excelSerialToDate() ตามคอลัมน์ที่รู้ว่าเป็นวันที่
 */
import { strFromU8, unzipSync } from 'fflate';

const decodeXml = (text) =>
  text
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&#(\d+);/g, (_, code) => String.fromCodePoint(Number(code)))
    .replace(/&#x([0-9a-f]+);/gi, (_, code) => String.fromCodePoint(parseInt(code, 16)))
    .replace(/&amp;/g, '&');

/** ข้อความทั้งหมดใน <t> (รวม rich text หลายช่วง) · ตัวอย่าง: '<r><t>ก</t></r><r><t>ข</t></r>' → 'กข' */
function textOf(xml) {
  const parts = [...xml.matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map((match) => match[1]);
  return decodeXml(parts.join(''));
}

/** 'C12' → คอลัมน์ 2 (เริ่ม 0) · 'AA3' → 26 */
export function columnIndex(reference) {
  const letters = String(reference).match(/^[A-Z]+/)?.[0] ?? 'A';
  return [...letters].reduce((total, letter) => total * 26 + letter.charCodeAt(0) - 64, 0) - 1;
}

/** ตัวเลขวันที่ของ Excel → 'YYYY-MM-DD' · ตัวอย่าง: 46600 → '2027-08-01' (ฐาน 1899-12-30) */
export function excelSerialToDate(serial) {
  const days = Math.floor(Number(serial));
  if (!Number.isFinite(days) || days <= 0) return null;
  return new Date(Date.UTC(1899, 11, 30) + days * 864e5).toISOString().slice(0, 10);
}

/**
 * @param {Uint8Array} bytes ไฟล์ .xlsx
 * @returns {{ name: string, rows: (string|number|boolean|null)[][] }[]}
 */
export function readXlsx(bytes) {
  let files;
  try {
    files = unzipSync(bytes);
  } catch {
    throw new Error(
      'ไฟล์นี้ไม่ใช่ Excel (.xlsx) — บันทึกเป็น "Excel Workbook (.xlsx)" แล้วลองใหม่'
    );
  }
  const read = (path) => (files[path] ? strFromU8(files[path]) : null);
  const workbook = read('xl/workbook.xml');
  if (!workbook) throw new Error('ไฟล์ Excel ไม่สมบูรณ์ (ไม่พบ workbook)');
  const relations = Object.fromEntries(
    [...(read('xl/_rels/workbook.xml.rels') ?? '').matchAll(/<Relationship\b[^>]*>/g)].map(
      ([tag]) => [tag.match(/Id="([^"]+)"/)?.[1], tag.match(/Target="([^"]+)"/)?.[1]]
    )
  );
  const shared = [...(read('xl/sharedStrings.xml') ?? '').matchAll(/<si>([\s\S]*?)<\/si>/g)].map(
    (match) => textOf(match[1])
  );
  return [...workbook.matchAll(/<sheet\b[^>]*>/g)].map(([tag]) => {
    const name = decodeXml(tag.match(/name="([^"]*)"/)?.[1] ?? '');
    const relationId = tag.match(/r:id="([^"]+)"/)?.[1];
    const target = (relations[relationId] ?? '').replace(/^\/?xl\//, '');
    const xml = read(`xl/${target}`) ?? '';
    const rows = [];
    for (const rowMatch of xml.matchAll(/<row\b([^>]*)>([\s\S]*?)<\/row>/g)) {
      const rowNumber = Number(rowMatch[1].match(/r="(\d+)"/)?.[1] ?? rows.length + 1);
      const values = [];
      for (const cellMatch of rowMatch[2].matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
        const attributes = cellMatch[1];
        const content = cellMatch[2] ?? '';
        const reference = attributes.match(/r="([A-Z]+)\d+"/)?.[1];
        const index = reference ? columnIndex(reference) : values.length;
        const type = attributes.match(/t="([^"]+)"/)?.[1];
        const raw = content.match(/<v>([\s\S]*?)<\/v>/)?.[1];
        let value = null;
        if (type === 's') value = raw === undefined ? null : (shared[Number(raw)] ?? null);
        else if (type === 'inlineStr') value = textOf(content);
        else if (type === 'str' || type === 'e') value = raw === undefined ? null : decodeXml(raw);
        else if (type === 'b') value = raw === '1';
        else if (raw !== undefined) value = Number(raw);
        values[index] = value;
      }
      rows[rowNumber - 1] = Array.from(values, (value) => value ?? null);
    }
    return { name, rows: Array.from(rows, (row) => row ?? []) };
  });
}
