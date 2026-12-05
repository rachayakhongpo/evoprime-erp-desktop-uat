/**
 * QR code (ป้าย Lot) และสแกน QR (ค้นหาสต็อก/เลือก Lot)
 * - ป้าย: QR เก็บเลข Lot อย่างเดียว เช่น "M-0017-2611-004" (Code ไม่ใช่ชื่อสาร — Blueprint 11.2 ฉลาก = Code)
 * - สแกน: ใช้ BarcodeDetector ของเบราว์เซอร์ (Chrome Android/แท็บเล็ต) ถ้ามี · ไม่มี (iPhone/iPad Safari)
 *         ใช้ jsQR อ่านภาพจากกล้องทีละเฟรม (เฟส 4) · ไม่มีกล้องเลยให้พิมพ์เลข Lot แทน
 */
import QRCode from 'qrcode';
import { element } from './dom.js';

/** กล่อง QR (SVG ที่ไลบรารีสร้างจากข้อความ — ไม่มีข้อความจากผู้ใช้ปนใน SVG) */
export function qrCodeElement(text) {
  const holder = element('div', { attributes: { role: 'img', 'aria-label': `QR ${text}` } });
  QRCode.toString(text, { type: 'svg', margin: 1, errorCorrectionLevel: 'M' })
    .then((svg) => {
      holder.innerHTML = svg;
    })
    .catch(() => {
      holder.textContent = text;
    });
  return holder;
}

export function canScanQr() {
  return typeof window !== 'undefined' && !!navigator.mediaDevices?.getUserMedia;
}

/** ตัวอ่าน QR: BarcodeDetector (เร็ว) หรือ jsQR (โหลดเมื่อใช้ครั้งแรก) · คืนฟังก์ชัน (video) => ข้อความ | null */
async function createQrReader() {
  if ('BarcodeDetector' in window) {
    try {
      const formats = await window.BarcodeDetector.getSupportedFormats?.();
      if (!formats || formats.includes('qr_code')) {
        const detector = new window.BarcodeDetector({ formats: ['qr_code'] });
        return async (video) => (await detector.detect(video))[0]?.rawValue ?? null;
      }
    } catch {
      // ใช้ jsQR แทน
    }
  }
  const { default: jsQR } = await import('jsqr');
  const canvas = document.createElement('canvas');
  const context = canvas.getContext('2d', { willReadFrequently: true });
  return async (video) => {
    if (!video.videoWidth) return null;
    // ย่อภาพให้ด้านยาว ≤ 640px (อ่านเร็วบนมือถือ)
    const scale = Math.min(1, 640 / Math.max(video.videoWidth, video.videoHeight));
    canvas.width = Math.round(video.videoWidth * scale);
    canvas.height = Math.round(video.videoHeight * scale);
    context.drawImage(video, 0, 0, canvas.width, canvas.height);
    const image = context.getImageData(0, 0, canvas.width, canvas.height);
    return (
      jsQR(image.data, image.width, image.height, { inversionAttempts: 'dontInvert' })?.data ?? null
    );
  };
}

/** เปิดกล้องสแกน QR → คืนข้อความ หรือ null ถ้ายกเลิก/สแกนไม่ได้ */
export async function scanQrCode() {
  if (!canScanQr()) {
    const typed = window.prompt('อุปกรณ์นี้สแกนไม่ได้ — พิมพ์เลข Lot แทน');
    return typed?.trim() || null;
  }
  const readQr = await createQrReader();
  const stream = await navigator.mediaDevices.getUserMedia({
    video: { facingMode: 'environment' },
  });
  const video = element('video', {
    attributes: { autoplay: true, playsinline: true, muted: true },
    style: { width: '100%' },
  });
  video.srcObject = stream;
  const cancelButton = element('button', {
    className: 'button',
    text: 'ยกเลิก',
    attributes: { type: 'button' },
  });
  const dialog = element('dialog', { className: 'dialog' }, [
    element('div', { className: 'form' }, [
      element('strong', { text: 'สแกน QR (ป้าย Lot / เอกสาร)' }),
      video,
      cancelButton,
    ]),
  ]);
  document.body.append(dialog);
  dialog.showModal();
  return new Promise((resolve) => {
    let active = true;
    const finish = (value) => {
      active = false;
      stream.getTracks().forEach((track) => track.stop());
      dialog.close();
      dialog.remove();
      resolve(value);
    };
    cancelButton.addEventListener('click', () => finish(null));
    const tick = async () => {
      if (!active) return;
      try {
        const text = await readQr(video);
        if (text) return finish(text.trim());
      } catch {
        // วิดีโอยังไม่พร้อม — ลองใหม่รอบถัดไป
      }
      setTimeout(tick, 300);
    };
    tick();
  });
}
