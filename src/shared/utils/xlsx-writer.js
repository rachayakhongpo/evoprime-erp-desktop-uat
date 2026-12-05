/**
 * เขียนไฟล์ Excel (.xlsx) ในเบราว์เซอร์ — ใช้ส่งออกไฟล์ให้ FlowAccount/สำนักงานบัญชี
 * ทำอะไร: สร้าง xlsx (ZIP ของไฟล์ XML ตามมาตรฐาน Office Open XML) ด้วย fflate ไม่ต้องใช้ไลบรารี Excel ใหญ่
 *   - ข้อความเก็บเป็น inline string → เลขนำหน้าศูนย์ไม่หาย เช่น รหัสสาขา "00000" · เลขผู้เสียภาษี "0105558096348"
 *   - ตัวเลข (number) เก็บเป็นตัวเลขจริง · null/undefined/'' = เซลล์ว่าง
 *   - แถวหัวตาราง (boldRows) ตัวหนา · รวมเซลล์ (merges) · ความกว้างคอลัมน์ (columnWidths)
 *   - รูป PNG ในชีต (images) เช่น กราฟ Dashboard — วาดด้วย canvas แล้วฝังเป็นรูป (ไม่ใช้กราฟ Excel ที่ซับซ้อน)
 * กติกาสำคัญ: ชื่อชีตต้องตรงแม่แบบ (เช่น "เทมเพลตนำเข้า") เพราะ FlowAccount เลือกชีตจากชื่อ
 */
import { strToU8, zipSync } from 'fflate';

const XML_HEADER = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';

/** ตัดอักขระที่ XML ไม่รับ + escape · ตัวอย่าง: 'A & B' → 'A &amp; B' */
export function escapeXml(value) {
  // ตัดอักขระควบคุม (ยกเว้น tab ขึ้นบรรทัด) ที่ XML 1.0 ไม่อนุญาต
  const cleaned = [...String(value)]
    .filter((character) => {
      const code = character.charCodeAt(0);
      return code >= 32 || code === 9 || code === 10 || code === 13;
    })
    .join('');
  return cleaned
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

/** เลขคอลัมน์ (0 = A) → ตัวอักษร · ตัวอย่าง: 0 → A · 25 → Z · 26 → AA */
export function columnLetter(index) {
  let letters = '';
  let remaining = index + 1;
  while (remaining > 0) {
    const modulo = (remaining - 1) % 26;
    letters = String.fromCharCode(65 + modulo) + letters;
    remaining = Math.floor((remaining - 1) / 26);
  }
  return letters;
}

function cellXml(value, reference, styleIndex) {
  const style = styleIndex ? ` s="${styleIndex}"` : '';
  if (value === null || value === undefined || value === '') return '';
  if (typeof value === 'number' && Number.isFinite(value))
    return `<c r="${reference}"${style}><v>${value}</v></c>`;
  return `<c r="${reference}" t="inlineStr"${style}><is><t xml:space="preserve">${escapeXml(value)}</t></is></c>`;
}

function sheetXml({ rows, columnWidths = [], boldRows = [], merges = [], images = [] }) {
  const columns = columnWidths.length
    ? `<cols>${columnWidths
        .map((width, index) =>
          width
            ? `<col min="${index + 1}" max="${index + 1}" width="${width}" customWidth="1"/>`
            : ''
        )
        .join('')}</cols>`
    : '';
  const body = rows
    .map((row, rowIndex) => {
      const rowNumber = rowIndex + 1;
      const style = boldRows.includes(rowNumber) ? 1 : 0;
      const cells = row
        .map((value, columnIndex) =>
          cellXml(value, `${columnLetter(columnIndex)}${rowNumber}`, style)
        )
        .join('');
      return `<row r="${rowNumber}">${cells}</row>`;
    })
    .join('');
  const mergeXml = merges.length
    ? `<mergeCells count="${merges.length}">${merges.map((range) => `<mergeCell ref="${range}"/>`).join('')}</mergeCells>`
    : '';
  const drawing = images.length ? '<drawing r:id="rId1"/>' : '';
  return `${XML_HEADER}<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">${columns}<sheetData>${body}</sheetData>${mergeXml}${drawing}</worksheet>`;
}

// 1 pixel = 9,525 EMU (หน่วยวัดของ Office)
const EMU_PER_PIXEL = 9525;

/** ตำแหน่งรูปในชีต: มุมซ้ายบนที่เซลล์ (คอลัมน์/แถวเริ่ม 0) + ขนาดเป็น pixel */
function drawingXml(images, firstRelationId) {
  const anchors = images
    .map((image, index) => {
      const id = index + 1;
      return `<xdr:oneCellAnchor><xdr:from><xdr:col>${image.column ?? 0}</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>${image.row ?? 0}</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from><xdr:ext cx="${Math.round(image.width * EMU_PER_PIXEL)}" cy="${Math.round(image.height * EMU_PER_PIXEL)}"/><xdr:pic><xdr:nvPicPr><xdr:cNvPr id="${id + 1}" name="${escapeXml(image.name ?? `รูป ${id}`)}"/><xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr></xdr:nvPicPr><xdr:blipFill><a:blip r:embed="rId${firstRelationId + index}"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill><xdr:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="${Math.round(image.width * EMU_PER_PIXEL)}" cy="${Math.round(image.height * EMU_PER_PIXEL)}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic><xdr:clientData/></xdr:oneCellAnchor>`;
    })
    .join('');
  return `${XML_HEADER}<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">${anchors}</xdr:wsDr>`;
}

/**
 * สร้างไฟล์ xlsx
 * @param {{ name: string, rows: (string|number|null)[][], columnWidths?: number[], boldRows?: number[], merges?: string[],
 *           images?: { bytes: Uint8Array, width: number, height: number, column?: number, row?: number, name?: string }[] }[]} sheets
 * @returns {Uint8Array}
 */
export function buildXlsx(sheets) {
  if (!sheets.length) throw new Error('ต้องมีอย่างน้อย 1 ชีต');
  const binaryFiles = {};
  const drawingOverrides = [];
  let imageCounter = 0;
  let drawingCounter = 0;
  const sheetRelations = {};
  sheets.forEach((sheet, index) => {
    if (!sheet.images?.length) return;
    drawingCounter += 1;
    const drawingName = `drawing${drawingCounter}.xml`;
    sheetRelations[index] = drawingName;
    drawingOverrides.push(
      `<Override PartName="/xl/drawings/${drawingName}" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>`
    );
    const imageRelations = sheet.images.map((image, imageIndex) => {
      imageCounter += 1;
      binaryFiles[`xl/media/image${imageCounter}.png`] = image.bytes;
      return `<Relationship Id="rId${imageIndex + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image${imageCounter}.png"/>`;
    });
    binaryFiles[`xl/drawings/${drawingName}`] = strToU8(drawingXml(sheet.images, 1));
    binaryFiles[`xl/drawings/_rels/${drawingName}.rels`] = strToU8(
      `${XML_HEADER}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${imageRelations.join('')}</Relationships>`
    );
  });
  const files = {
    '[Content_Types].xml': `${XML_HEADER}<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>${sheets
      .map(
        (_, index) =>
          `<Override PartName="/xl/worksheets/sheet${index + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`
      )
      .join('')}${drawingOverrides.join('')}</Types>`,
    '_rels/.rels': `${XML_HEADER}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
    'xl/workbook.xml': `${XML_HEADER}<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>${sheets
      .map(
        (sheet, index) =>
          `<sheet name="${escapeXml(sheet.name.slice(0, 31))}" sheetId="${index + 1}" r:id="rId${index + 1}"/>`
      )
      .join('')}</sheets></workbook>`,
    'xl/_rels/workbook.xml.rels': `${XML_HEADER}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${sheets
      .map(
        (_, index) =>
          `<Relationship Id="rId${index + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${index + 1}.xml"/>`
      )
      .join(
        ''
      )}<Relationship Id="rId${sheets.length + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>`,
    'xl/styles.xml': `${XML_HEADER}<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Tahoma"/></font><font><b/><sz val="11"/><name val="Tahoma"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`,
  };
  sheets.forEach((sheet, index) => {
    files[`xl/worksheets/sheet${index + 1}.xml`] = sheetXml(sheet);
    if (sheetRelations[index])
      files[`xl/worksheets/_rels/sheet${index + 1}.xml.rels`] =
        `${XML_HEADER}<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/${sheetRelations[index]}"/></Relationships>`;
  });
  return zipSync({
    ...Object.fromEntries(Object.entries(files).map(([path, text]) => [path, strToU8(text)])),
    ...binaryFiles,
  });
}

/**
 * ดาวน์โหลดไฟล์ในเบราว์เซอร์ · ตัวอย่าง: downloadBytes('FlowAccount-Contacts-2026-12-02.xlsx', bytes)
 * ชื่อไฟล์ใช้ภาษาอังกฤษ/ตัวเลข — บางเบราว์เซอร์ (Chrome แบบไม่มีหน้าจอ ฯลฯ) ทิ้งชื่อไทยแล้วตั้งเป็น "download"
 */
export function downloadBytes(
  fileName,
  bytes,
  mimeType = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
) {
  const url = URL.createObjectURL(new Blob([bytes], { type: mimeType }));
  const link = document.createElement('a');
  link.href = url;
  link.download = fileName;
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}
