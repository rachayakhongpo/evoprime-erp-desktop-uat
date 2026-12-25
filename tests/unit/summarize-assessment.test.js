import { expect, it, vi } from 'vitest';
import { summarizeAssessment } from '../../supabase/functions/summarize-assessment/index.ts';

const config = { supabaseUrl: 'https://db.example.test', anonKey: 'test-key', openaiKey: 'ai-key' };
const employeeId = 'a0000000-0000-0000-0000-000000000001';
const request = () =>
  new Request('https://example.test', {
    method: 'POST',
    headers: { Authorization: 'Bearer test-user' },
    body: JSON.stringify({ report_month: '2026-12-01', employee_id: employeeId }),
  });

it('does not call the AI provider when the database denies the caller', async () => {
  const fetcher = vi.fn().mockResolvedValue(new Response(null, { status: 403 }));
  expect((await summarizeAssessment(request(), config, fetcher)).status).toBe(403);
  expect(fetcher).toHaveBeenCalledTimes(1);
});

it('summarizes only the requested employee and omits identifiers from the provider request', async () => {
  const summary = {
    strengths: 'ส่งงานครบ',
    development: 'ไม่มีข้อมูลในคำตอบ',
    support: 'ช่วยจัดคู่มือ',
  };
  const fetcher = vi
    .fn()
    .mockResolvedValueOnce(
      Response.json([
        {
          employee_id: employeeId,
          employee_name: 'Employee One',
          comments: [
            {
              self: true,
              strengths: 'Employee One ส่งงานครบ ติดต่อ one@example.test',
              improvement: 'ช่วยจัดคู่มือ',
            },
          ],
        },
        {
          employee_id: 'other',
          employee_name: 'Other Person',
          comments: [{ strengths: 'unrelated' }],
        },
      ])
    )
    .mockResolvedValueOnce(
      Response.json({
        status: 'completed',
        output: [
          { type: 'message', content: [{ type: 'output_text', text: JSON.stringify(summary) }] },
        ],
      })
    );
  const result = await summarizeAssessment(request(), config, fetcher);
  expect(await result.json()).toEqual({ summary });
  const provider = JSON.parse(fetcher.mock.calls[1][1].body);
  expect(provider.store).toBe(false);
  expect(provider.input).toContain('ส่งงานครบ');
  for (const excluded of ['Employee One', 'one@example.test', 'unrelated', employeeId])
    expect(provider.input).not.toContain(excluded);
  expect(fetcher.mock.calls[0][1].headers.authorization).toBe('Bearer test-user');
});
