import { element } from '../shared/ui/dom.js';
import { isActiveStaff } from './auth/access-control.js';
import './quotation-decision-alerts.css';

export function startQuotationDecisionAlerts({ sessionStore, dataService }) {
  const host = element('section', {
    className: 'quotation-alert-host',
    attributes: { 'aria-label': 'ผลพิจารณาใบเสนอราคา' },
  });
  document.body.append(host);

  let audio;
  let activeUser;
  let displayedId;
  let loading = false;
  const userId = () => {
    const { profile, session } = sessionStore.getState();
    return isActiveStaff(profile) && !profile.mustChangePassword ? session?.user.id : null;
  };
  const syncUser = () => {
    const current = userId();
    if (current === activeUser) return;
    activeUser = current;
    displayedId = undefined;
    host.replaceChildren();
  };

  function unlockSound() {
    if (!userId() || !window.AudioContext) return;
    try {
      audio ??= new window.AudioContext();
      if (audio.state !== 'running') audio.resume().catch(() => {});
    } catch {
      // The on-screen message is still available when audio is blocked.
    }
  }

  function chime() {
    if (audio?.state !== 'running') return;
    const time = audio.currentTime;
    [660, 880].forEach((frequency, index) => {
      const start = time + index * 0.15;
      const tone = audio.createOscillator();
      const volume = audio.createGain();
      tone.frequency.value = frequency;
      volume.gain.setValueAtTime(0.08, start);
      volume.gain.exponentialRampToValueAtTime(0.001, start + 0.2);
      tone.connect(volume);
      volume.connect(audio.destination);
      tone.start(start);
      tone.stop(start + 0.2);
    });
  }

  async function check() {
    syncUser();
    const recipient = activeUser;
    if (!recipient || loading || displayedId || document.hidden) return;
    loading = true;
    const result = await dataService.list('quotation_decision_alerts', {
      filters: [
        ['recipient_id', 'eq', recipient],
        ['dismissed_at', 'is', null],
      ],
      order: [
        ['created_at', true],
        ['id', true],
      ],
      limit: 1,
    });
    loading = false;
    if (recipient !== userId() || displayedId || document.hidden) return;

    const alert = result.data?.[0];
    if (!alert) return;
    displayedId = alert.id;
    const error = element('p', { attributes: { role: 'status' } });
    const dismiss = element('button', {
      className: 'button',
      text: 'ปิด',
      attributes: { type: 'button' },
      on: {
        click: async () => {
          dismiss.disabled = true;
          const saved = await dataService.rpc('dismiss_quotation_decision_alert', {
            alert_id: alert.id,
          });
          if (recipient !== userId() || displayedId !== alert.id) return;
          if (!saved.ok) {
            dismiss.disabled = false;
            error.textContent = 'ปิดการแจ้งเตือนไม่สำเร็จ กรุณาลองอีกครั้ง';
            return;
          }
          displayedId = undefined;
          host.replaceChildren();
          void check();
        },
      },
    });
    host.replaceChildren(
      element('article', { className: 'quotation-alert' }, [
        element('div', { attributes: { role: 'alert' } }, [
          element('strong', {
            text: alert.approved ? 'ใบเสนอราคาได้รับอนุมัติแล้ว' : 'ใบเสนอราคาต้องแก้ไข',
          }),
          element('p', {
            text: alert.decision_note
              ? `${alert.document_number} · ${alert.decision_note}`
              : alert.document_number,
          }),
        ]),
        element('div', { className: 'quotation-alert-actions' }, [
          element('a', {
            className: 'button is-primary',
            text: 'เปิดใบเสนอราคา',
            attributes: { href: `#/quotations/${alert.quotation_id}` },
          }),
          dismiss,
        ]),
        error,
      ])
    );
    chime();
  }

  sessionStore.subscribe(() => void check());
  document.addEventListener('visibilitychange', () => void check());
  document.addEventListener('click', unlockSound, { capture: true });
  document.addEventListener('keydown', unlockSound, { capture: true });
  window.setInterval(() => void check(), 5000);
  void check();
}
