/**
 * สะพาน REST จำลอง Supabase (PostgREST บางส่วน) → PostgreSQL ในเครื่อง — ใช้เฉพาะสร้างคู่มือ/ภาพหน้าจอ
 * ทำอะไร: รับ request ที่แอปส่งไป /rest/v1/... (ดักด้วย Playwright) แล้วแปลงเป็น SQL จริงบนฐานข้อมูลตัวอย่าง
 *   - ทุก request รันใน transaction: set role authenticated + request.jwt.claim.sub = ผู้ใช้ของเล่มนั้น
 *     → RLS / view ความลับสูตร / ฟังก์ชันตรวจสิทธิ์ ทำงานเหมือนของจริง (ภาพหน้าจอของแต่ละตำแหน่งเห็นเท่าที่ตำแหน่งนั้นเห็น)
 *   - รองรับเท่าที่แอปใช้ (src/shared/api/data-service.js): select (+ embed 1 ชั้น/ซ้อน), filter eq/neq/gt/gte/lt/lte/in/is/ilike/not.*,
 *     order, limit/offset, count=exact, insert/update/delete, upsert, rpc
 * ไม่ใช่ PostgREST ตัวจริง — ห้ามใช้กับ production (ไม่มีการตรวจ JWT)
 */
import pg from 'pg';

const relationColumnsCache = new Map();
const functionCache = new Map();
const foreignKeyCache = new Map();

const quoteIdentifier = (name) => `"${String(name).replace(/"/g, '""')}"`;

export function createRestBridge({ connectionString }) {
  const pool = new pg.Pool({ connectionString, max: 4 });

  async function relationColumns(client, relation) {
    if (relationColumnsCache.has(relation)) return relationColumnsCache.get(relation);
    const { rows } = await client.query(
      `select attname, format_type(atttypid, atttypmod) as type
       from pg_attribute where attrelid = to_regclass($1) and attnum > 0 and not attisdropped`,
      [`public.${quoteIdentifier(relation)}`]
    );
    const columns = new Map(rows.map((row) => [row.attname, row.type]));
    relationColumnsCache.set(relation, columns);
    return columns;
  }

  // หา FK ระหว่างสองตาราง (ใช้ embed เช่น profiles → positions(name_th))
  async function foreignKey(client, fromRelation, toRelation) {
    const key = `${fromRelation}->${toRelation}`;
    if (foreignKeyCache.has(key)) return foreignKeyCache.get(key);
    const { rows } = await client.query(
      `select a.attname as from_column, b.attname as to_column
       from pg_constraint c
       join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
       join pg_attribute b on b.attrelid = c.confrelid and b.attnum = c.confkey[1]
       where c.contype = 'f' and c.conrelid = to_regclass($1) and c.confrelid = to_regclass($2)
       limit 1`,
      [`public.${quoteIdentifier(fromRelation)}`, `public.${quoteIdentifier(toRelation)}`]
    );
    const result = rows[0] ?? null;
    foreignKeyCache.set(key, result);
    return result;
  }

  // แยก select ระดับบนสุดด้วยจุลภาค (ไม่ตัดในวงเล็บ) · ตัวอย่าง "*, skus(code, name)" → ["*", "skus(code, name)"]
  function splitTopLevel(text) {
    const parts = [];
    let depth = 0;
    let current = '';
    for (const character of text) {
      if (character === '(') depth += 1;
      if (character === ')') depth -= 1;
      if (character === ',' && depth === 0) {
        parts.push(current.trim());
        current = '';
      } else current += character;
    }
    if (current.trim()) parts.push(current.trim());
    return parts;
  }

  async function buildSelectList(client, relation, alias, selectText) {
    const items = splitTopLevel(selectText || '*');
    const expressions = [];
    let embedIndex = 0;
    for (const item of items) {
      const embed = item.match(/^(?:(\w+):)?(\w+)(?:!\w+)?\((.*)\)$/s);
      if (!embed) {
        if (item === '*') expressions.push(`${alias}.*`);
        else {
          const [label, column] = item.includes(':') ? item.split(':') : [item, item];
          expressions.push(
            `${alias}.${quoteIdentifier(column.trim())} as ${quoteIdentifier(label.trim())}`
          );
        }
        continue;
      }
      const [, label, target, innerSelect] = embed;
      embedIndex += 1;
      const innerAlias = `${alias}_${embedIndex}`;
      const innerList = await buildSelectList(client, target, innerAlias, innerSelect);
      const manyToOne = await foreignKey(client, relation, target);
      if (manyToOne) {
        expressions.push(
          `(select row_to_json(embedded) from (select ${innerList} from public.${quoteIdentifier(target)} ${innerAlias}
             where ${innerAlias}.${quoteIdentifier(manyToOne.to_column)} = ${alias}.${quoteIdentifier(manyToOne.from_column)}) embedded)
           as ${quoteIdentifier(label ?? target)}`
        );
        continue;
      }
      const oneToMany = await foreignKey(client, target, relation);
      if (!oneToMany)
        throw Object.assign(new Error(`ไม่พบความสัมพันธ์ ${relation} → ${target}`), {
          code: 'PGRST200',
        });
      expressions.push(
        `(select coalesce(json_agg(embedded), '[]'::json) from (select ${innerList} from public.${quoteIdentifier(target)} ${innerAlias}
           where ${innerAlias}.${quoteIdentifier(oneToMany.from_column)} = ${alias}.${quoteIdentifier(oneToMany.to_column)}) embedded)
         as ${quoteIdentifier(label ?? target)}`
      );
    }
    return expressions.join(', ');
  }

  // ค่า in.(a,b,"c d") → ['a','b','c d']
  const parseList = (value) =>
    value
      .replace(/^\(|\)$/g, '')
      .match(/("([^"]*)"|[^,]+)/g)
      ?.map((part) => part.replace(/^"|"$/g, '')) ?? [];

  function buildWhere(searchParams, columns, alias, parameters) {
    const conditions = [];
    for (const [key, raw] of searchParams.entries()) {
      if (['select', 'order', 'limit', 'offset', 'on_conflict', 'columns'].includes(key)) continue;
      let negate = false;
      let [operator, ...rest] = raw.split('.');
      if (operator === 'not') {
        negate = true;
        [operator, ...rest] = rest;
      }
      const value = rest.join('.');
      const type = columns.get(key) ?? 'text';
      const column = `${alias}.${quoteIdentifier(key)}`;
      const push = (expression) => conditions.push(negate ? `not (${expression})` : expression);
      const addParameter = (parameterValue) => {
        parameters.push(parameterValue);
        return `$${parameters.length}`;
      };
      if (operator === 'is') {
        push(`${column} is ${value === 'null' ? 'null' : value === 'true' ? 'true' : 'false'}`);
      } else if (operator === 'in') {
        push(`${column}::text = any(${addParameter(parseList(value))}::text[])`);
      } else if (operator === 'ilike' || operator === 'like') {
        push(`${column}::text ${operator} ${addParameter(value.replace(/\*/g, '%'))}`);
      } else {
        const sqlOperator = { eq: '=', neq: '<>', gt: '>', gte: '>=', lt: '<', lte: '<=' }[
          operator
        ];
        if (!sqlOperator) continue;
        push(`${column} ${sqlOperator} ${addParameter(value)}::${type}`);
      }
    }
    return conditions.length ? `where ${conditions.join(' and ')}` : '';
  }

  function buildOrder(searchParams, alias) {
    const order = searchParams.get('order');
    if (!order) return '';
    return `order by ${order
      .split(',')
      .map((part) => {
        const [column, direction = 'asc', nulls] = part.split('.');
        return `${alias}.${quoteIdentifier(column)} ${direction === 'desc' ? 'desc' : 'asc'}${
          nulls === 'nullsfirst' ? ' nulls first' : nulls === 'nullslast' ? ' nulls last' : ''
        }`;
      })
      .join(', ')}`;
  }

  async function findFunction(client, name, argumentNames) {
    const key = name;
    if (!functionCache.has(key)) {
      const { rows } = await client.query(
        `select p.oid, p.proretset, p.prorettype::regtype::text as return_type,
                coalesce(p.proargnames, '{}') as argument_names, p.pronargs, p.pronargdefaults,
                array(select format_type(t, null) from unnest(p.proargtypes) as t) as argument_types,
                (select typtype from pg_type where oid = p.prorettype) as return_kind
         from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = $1`,
        [name]
      );
      functionCache.set(key, rows);
    }
    const candidates = functionCache.get(key);
    const match = candidates
      .filter((candidate) =>
        argumentNames.every((argument) => candidate.argument_names.includes(argument))
      )
      .filter((candidate) => {
        const required = candidate.argument_names.slice(
          0,
          candidate.pronargs - candidate.pronargdefaults
        );
        return required.every((argument) => argumentNames.includes(argument));
      })
      .sort((a, b) => a.pronargs - b.pronargs)[0];
    if (!match)
      throw Object.assign(new Error(`ไม่พบฟังก์ชัน ${name}(${argumentNames.join(', ')})`), {
        code: 'PGRST202',
      });
    return match;
  }

  async function runRpc(client, name, body) {
    const argumentNames = Object.keys(body ?? {});
    const target = await findFunction(client, name, argumentNames);
    const parameters = [];
    const argumentsSql = argumentNames.map((argument) => {
      const type = target.argument_types[target.argument_names.indexOf(argument)];
      const value = body[argument];
      parameters.push(
        value === null || value === undefined
          ? null
          : ['json', 'jsonb'].includes(type)
            ? JSON.stringify(value)
            : Array.isArray(value)
              ? value
              : typeof value === 'object'
                ? JSON.stringify(value)
                : value
      );
      return `${quoteIdentifier(argument)} => $${parameters.length}::${type}`;
    });
    const call = `public.${quoteIdentifier(name)}(${argumentsSql.join(', ')})`;
    let sql;
    if (target.return_type === 'void') sql = `select ${call}, null::json as result`;
    else if (target.proretset)
      sql =
        target.return_kind === 'c'
          ? `select coalesce(json_agg(r), '[]'::json) as result from ${call} r`
          : `select coalesce(json_agg(r.value), '[]'::json) as result from ${call} as r(value)`;
    else if (target.return_kind === 'c')
      sql = `select case when r is null then null else row_to_json(r) end as result from ${call} r`;
    else sql = `select to_json(${call}) as result`;
    const { rows } = await client.query(sql, parameters);
    return rows[0]?.result ?? null;
  }

  // คืน { status, headers, body }
  async function handle({ method, url, headers, body, userId }) {
    const parsed = new URL(url);
    const relation = decodeURIComponent(parsed.pathname.replace(/^.*\/rest\/v1\//, ''));
    const searchParams = parsed.searchParams;
    const prefer = headers.prefer ?? '';
    const wantsObject = (headers.accept ?? '').includes('vnd.pgrst.object');
    const client = await pool.connect();
    try {
      await client.query('begin');
      await client.query(
        `select set_config('role', 'authenticated', true),
                set_config('request.jwt.claim.sub', $1, true),
                set_config('request.jwt.claims', $2, true),
                set_config('request.headers', $3, true)`,
        [
          userId,
          JSON.stringify({ sub: userId, role: 'authenticated' }),
          JSON.stringify({
            'user-agent': headers['user-agent'] ?? 'คู่มือ',
            'x-forwarded-for': '10.0.0.10',
          }),
        ]
      );
      let result;
      if (relation.startsWith('rpc/')) {
        const data = await runRpc(client, relation.slice(4), body ?? {});
        result = { status: 200, body: data };
      } else {
        const columns = await relationColumns(client, relation);
        if (columns.size === 0)
          throw Object.assign(new Error(`ไม่พบตาราง ${relation}`), { code: '42P01', status: 404 });
        const parameters = [];
        const alias = 't';
        const table = `public.${quoteIdentifier(relation)}`;
        if (method === 'GET' || method === 'HEAD') {
          const where = buildWhere(searchParams, columns, alias, parameters);
          const selectList = await buildSelectList(
            client,
            relation,
            alias,
            searchParams.get('select')
          );
          const limit = searchParams.get('limit');
          const offset = searchParams.get('offset');
          const inner = `select ${selectList} from ${table} ${alias} ${where} ${buildOrder(searchParams, alias)}
            ${limit ? `limit ${Number(limit)}` : ''} ${offset ? `offset ${Number(offset)}` : ''}`;
          const { rows } = await client.query(
            `select coalesce(json_agg(x), '[]'::json) as rows from (${inner}) x`,
            parameters
          );
          const data = rows[0].rows;
          const responseHeaders = {};
          if (prefer.includes('count=exact')) {
            const countParameters = [];
            const countWhere = buildWhere(searchParams, columns, alias, countParameters);
            const { rows: countRows } = await client.query(
              `select count(*)::int as total from ${table} ${alias} ${countWhere}`,
              countParameters
            );
            responseHeaders['content-range'] =
              `${data.length ? `0-${data.length - 1}` : '*'}/${countRows[0].total}`;
          }
          if (method === 'HEAD') result = { status: 200, headers: responseHeaders, body: null };
          else if (wantsObject) {
            if (data.length !== 1)
              result = {
                status: 406,
                body: {
                  code: 'PGRST116',
                  message: 'JSON object requested, multiple (or no) rows returned',
                  details: `${data.length} rows`,
                },
              };
            else result = { status: 200, headers: responseHeaders, body: data[0] };
          } else result = { status: 200, headers: responseHeaders, body: data };
        } else if (method === 'POST') {
          const records = Array.isArray(body) ? body : [body];
          const keys = [...new Set(records.flatMap((record) => Object.keys(record)))].filter(
            (key) => columns.has(key)
          );
          parameters.push(JSON.stringify(records));
          const columnList = keys.map(quoteIdentifier).join(', ');
          const conflict = searchParams.get('on_conflict');
          const onConflict = prefer.includes('resolution=merge-duplicates')
            ? `on conflict (${(conflict ?? 'id').split(',').map(quoteIdentifier).join(', ')}) do update set ${keys
                .map((key) => `${quoteIdentifier(key)} = excluded.${quoteIdentifier(key)}`)
                .join(', ')}`
            : prefer.includes('resolution=ignore-duplicates')
              ? 'on conflict do nothing'
              : '';
          const { rows } = await client.query(
            `with saved as (insert into ${table} (${columnList})
               select ${columnList} from json_populate_recordset(null::${table}, $1::json) ${onConflict} returning *)
             select coalesce(json_agg(saved), '[]'::json) as rows from saved`,
            parameters
          );
          const data = rows[0].rows;
          result = { status: 201, body: wantsObject ? (data[0] ?? null) : data };
        } else if (method === 'PATCH') {
          const keys = Object.keys(body ?? {}).filter((key) => columns.has(key));
          parameters.push(JSON.stringify(body));
          const where = buildWhere(searchParams, columns, alias, parameters);
          const { rows } = await client.query(
            `with saved as (update ${table} ${alias} set ${keys
              .map((key) => `${quoteIdentifier(key)} = patch.${quoteIdentifier(key)}`)
              .join(
                ', '
              )} from json_populate_record(null::${table}, $1::json) patch ${where} returning ${alias}.*)
             select coalesce(json_agg(saved), '[]'::json) as rows from saved`,
            parameters
          );
          const data = rows[0].rows;
          result = {
            status: 200,
            body: wantsObject ? (data.length === 1 ? data[0] : null) : data,
          };
          if (wantsObject && data.length !== 1)
            result = {
              status: 406,
              body: { code: 'PGRST116', message: 'no rows', details: `${data.length} rows` },
            };
        } else if (method === 'DELETE') {
          const where = buildWhere(searchParams, columns, alias, parameters);
          const { rows } = await client.query(
            `with removed as (delete from ${table} ${alias} ${where} returning ${alias}.*)
             select coalesce(json_agg(removed), '[]'::json) as rows from removed`,
            parameters
          );
          result = { status: 200, body: rows[0].rows };
        }
      }
      await client.query('commit');
      return result;
    } catch (error) {
      await client.query('rollback').catch(() => {});
      const status =
        error.status ??
        { 42501: 403, 23505: 409, 23503: 409, PGRST116: 406, PGRST202: 404, '42P01': 404 }[
          error.code
        ] ??
        400;
      return {
        status,
        body: {
          code: error.code ?? 'XX000',
          message: error.message,
          details: error.detail ?? null,
          hint: error.hint ?? null,
        },
      };
    } finally {
      client.release();
    }
  }

  // ใช้คำสั่ง SQL ตรง (ผู้ดูแล ไม่ผ่าน RLS) — สำหรับเตรียมสถานะก่อนถ่ายภาพ
  async function adminQuery(sql, parameters = []) {
    const { rows } = await pool.query(sql, parameters);
    return rows;
  }

  return { handle, adminQuery, close: () => pool.end() };
}
