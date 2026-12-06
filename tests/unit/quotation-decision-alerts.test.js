// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { startQuotationDecisionAlerts } from '../../src/app/quotation-decision-alerts.js';

it('plays the decision sound, lets the requester close the alert and clears it after switching users', async () => {
  vi.spyOn(document, 'hidden', 'get').mockReturnValue(false);
  const startTone = vi.fn();
  const resume = vi.fn();
  vi.stubGlobal(
    'AudioContext',
    class {
      state = 'suspended';
      currentTime = 0;
      resume() {
        this.state = 'running';
        resume();
        return Promise.resolve();
      }
      createOscillator() {
        return { frequency: {}, connect: vi.fn(), start: startTone, stop: vi.fn() };
      }
      createGain() {
        return {
          gain: { setValueAtTime: vi.fn(), exponentialRampToValueAtTime: vi.fn() },
          connect: vi.fn(),
        };
      }
    }
  );

  let notify;
  const state = {
    session: { user: { id: 'sender' } },
    profile: { isActive: true, positionCode: 'sales' },
  };
  const alert = { id: 'alert', quotation_id: 'quote', document_number: 'QT-TEST', approved: true };
  const dataService = {
    list: vi.fn().mockResolvedValue({ data: [alert] }),
    rpc: vi.fn().mockResolvedValue({ ok: true }),
  };
  const sessionStore = {
    getState: () => state,
    subscribe(listener) {
      notify = listener;
    },
  };

  startQuotationDecisionAlerts({ sessionStore, dataService });
  document.body.click();
  await vi.waitFor(() =>
    expect(document.querySelector('[role="alert"]')?.textContent).toContain('QT-TEST')
  );
  expect(resume).toHaveBeenCalledOnce();
  expect(startTone).toHaveBeenCalledTimes(2);
  expect(dataService.list.mock.calls[0][1].filters).toContainEqual([
    'recipient_id',
    'eq',
    'sender',
  ]);

  dataService.list.mockResolvedValueOnce({ data: [] });
  document.querySelector('.quotation-alert button').click();
  await vi.waitFor(() => expect(document.querySelector('.quotation-alert')).toBeNull());
  expect(dataService.rpc).toHaveBeenCalledWith('dismiss_quotation_decision_alert', {
    alert_id: 'alert',
  });

  notify();
  await vi.waitFor(() => expect(document.querySelector('.quotation-alert')).not.toBeNull());
  state.session = null;
  state.profile = null;
  notify();
  expect(document.querySelector('.quotation-alert')).toBeNull();
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});
