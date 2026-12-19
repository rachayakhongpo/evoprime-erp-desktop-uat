/**
 * ตัวผู้ยื่นอนุมัติอาจเป็นคนละคนกับผู้สร้างร่าง
 * ใบที่ส่งตรงใช้ผู้ส่ง หากยังเป็นร่างจึงแสดงชื่อผู้สร้าง
 */
export async function attachQuotationSubmitters(dataService, quotations) {
  const rows = quotations.filter(({ id, created_by, sent_by }) => id && (created_by || sent_by));
  if (!rows.length) return quotations;

  const fetchBatches = async (relation, ids, select) => {
    const records = [];
    for (let i = 0; i < ids.length; i += 100) {
      const batch = ids.slice(i, i + 100);
      const result = await dataService.list(relation, {
        select,
        filters: [['id', 'in', `(${batch.join(',')})`]],
      });
      if (result.ok) records.push(...(result.data ?? []));
    }
    return records;
  };

  const requests = await fetchBatches(
    'quotations',
    rows.map(({ id }) => id),
    'id,approval_requested_by'
  );
  const requesters = new Map(requests.map((row) => [row.id, row.approval_requested_by]));
  const employeeId = (quote) => requesters.get(quote.id) || quote.sent_by || quote.created_by;
  const employeeIds = [...new Set(rows.map(employeeId).filter(Boolean))];
  const profiles = await fetchBatches('profiles', employeeIds, 'id,full_name,nickname');
  const names = new Map(
    profiles.map((row) => [row.id, row.full_name?.trim() || row.nickname?.trim()])
  );
  return quotations.map((quote) => {
    const id = employeeId(quote);
    return {
      ...quote,
      submitter_name: names.get(id) || (id === quote.created_by ? quote.created_by_name : '—'),
    };
  });
}
