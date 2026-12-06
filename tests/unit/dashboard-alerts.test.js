// @vitest-environment jsdom
import { expect, it, vi } from 'vitest';
import { startDashboardAlerts } from '../../src/modules/dashboard/dashboard-alerts.js';

it('opens the alert for the exact quotation awaiting executive approval', async () => {
  const hidden = vi.spyOn(document, 'hidden', 'get').mockReturnValue(false);
  HTMLDialogElement.prototype.showModal = function () {
    this.open = true;
  };
  const host = document.body.appendChild(document.createElement('div'));
  try {
    startDashboardAlerts(
      host,
      {
        sessionStore: {
          getState: () => ({ profile: { id: 'test-executive', positionCode: 'executive' } }),
        },
        dataService: {
          list: async () => ({
            ok: true,
            data: [
              {
                id: 'quote-7',
                document_number: 'QT-007',
                customer_name: 'Test',
                updated_at: '2026-12-07',
              },
            ],
          }),
        },
      },
      []
    );
    await vi.waitFor(() => expect(host.querySelector('dialog[open]')).toBeTruthy());
    expect(host.querySelector('a').getAttribute('href')).toBe('#/quotations/quote-7');
    expect(host.querySelector('button').textContent).toBe('ยกเลิก');
  } finally {
    host.remove();
    hidden.mockRestore();
    delete HTMLDialogElement.prototype.showModal;
  }
});
