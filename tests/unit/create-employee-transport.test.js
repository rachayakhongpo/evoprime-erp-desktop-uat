import { expect, it, vi } from 'vitest';
import { createDataService } from '../../src/shared/api/data-service.js';

it('uses the signed-in user token and reports a missing create-employee function', async () => {
  const invoke = vi.fn().mockResolvedValue({
    error: {
      context: new Response(JSON.stringify({ message: 'Function not found' }), { status: 404 }),
    },
  });
  const service = createDataService({
    functions: { invoke },
    auth: { getSession: async () => ({ data: { session: { access_token: 'employee-session' } } }) },
  });
  const values = { full_name: 'Test Employee' };
  expect(await service.invokeFunction('create-employee', values)).toMatchObject({
    ok: false,
    errorMessage: expect.stringContaining('ไม่พบ Edge Function create-employee'),
  });
  expect(invoke).toHaveBeenCalledWith('create-employee', {
    body: values,
    headers: { Authorization: 'Bearer employee-session' },
  });
});
