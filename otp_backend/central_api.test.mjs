import test from 'node:test';
import assert from 'node:assert/strict';
import { CentralApi, hashAdminPassword } from './central_api.mjs';

class FakePool {
  calls = [];
  async query(sql, values = []) {
    this.calls.push({ sql: String(sql), values });
    if (String(sql).includes('SELECT parent_id FROM littlesteps.parent_sessions')) return { rows: [{ parent_id: 'parent-a' }], rowCount: 1 };
    if (String(sql).includes('SELECT id FROM littlesteps.parents WHERE')) return { rows: [{ id: 'parent-a' }], rowCount: 1 };
    if (String(sql).includes('SELECT (SELECT count(*)')) return { rows: [{ parents: 1, children: 2, completed: 0, upcoming: 0, overdue: 0 }], rowCount: 1 };
    if (String(sql).includes('SELECT p.id,p.name')) return { rows: [], rowCount: 0 };
    return { rows: [], rowCount: 0 };
  }
  async connect() {
    return { query: (sql, values) => this.query(sql, values), release() {} };
  }
}

function response() {
  return { status: 0, headers: {}, writeHead(status, headers) { this.status = status; this.headers = headers; }, end(text) { this.body = JSON.parse(text); } };
}
const request = (authorization = '') => ({ method: 'GET', headers: { authorization } });

test('central schema uses a separate namespaced schema and protects server-side data fields', async () => {
  const pool = new FakePool();
  await new CentralApi({ pool }).initialize();
  const sql = pool.calls[0].sql;
  assert.match(sql, /CREATE SCHEMA IF NOT EXISTS littlesteps/);
  for (const table of ['parents', 'children', 'vaccination_records', 'growth_measurements', 'parent_sessions']) assert.match(sql, new RegExp(`littlesteps\\.${table}`));
  assert.doesNotMatch(sql, /password_hash|password_salt|otp|pin/i);
});

test('Admin reads are rejected unless an Admin session token is supplied', async () => {
  const pool = new FakePool();
  const api = new CentralApi({ pool, adminEmail: 'admin@example.test', adminPasswordHash: hashAdminPassword('test-password-only', 'aabbccdd') });
  let res = response();
  await api.handle(request(), res, new URL('http://local/api/admin/dashboard'), {});
  assert.equal(res.status, 401);
  res = response();
  await api.handle({ method: 'POST', headers: {}, }, res, new URL('http://local/api/admin/login'), { email: 'admin@example.test', password: 'wrong-password' });
  assert.equal(res.status, 401);
  res = response();
  await api.handle({ method: 'POST', headers: {}, }, res, new URL('http://local/api/admin/login'), { email: 'admin@example.test', password: 'test-password-only' });
  assert.equal(res.status, 200);
  const token = res.body.token;
  res = response();
  await api.handle(request(`Bearer ${token}`), res, new URL('http://local/api/admin/dashboard'), {});
  assert.equal(res.status, 200);
});

test('parent sync scopes all writes and reads to the authenticated parent and is idempotent', async () => {
  const pool = new FakePool();
  const api = new CentralApi({ pool });
  const res = response();
  await api.handle({ method: 'POST', headers: { authorization: 'Bearer parent-token' } }, res, new URL('http://local/api/sync'), {
    parent_id: 'parent-b',
    children: [{ id: 'child-1', name: 'Child', dob: '2024-01-01', gender: 'female', created_at: '2024-01-01T00:00:00.000Z', updated_at: '2024-01-01T00:00:00.000Z' }],
    vaccinations: [{ id: 'vax-1', child_id: 'child-1', vaccine_id: 'bcg', vaccine_name: 'BCG', schedule_id: 'uip', due_date: '2024-01-01', given_date: null, status: 'upcoming', created_at: '2024-01-01T00:00:00.000Z', updated_at: '2024-01-01T00:00:00.000Z' }],
    growth: [{ id: 'growth-1', child_id: 'child-1', measured_at: '2024-02-01T00:00:00.000Z', height_cm: 55, weight_kg: 4.2, notes: null, created_at: '2024-02-01T00:00:00.000Z', updated_at: '2024-02-01T00:00:00.000Z' }],
  });
  assert.equal(res.status, 200);
  assert.equal(res.body.children.length, 0);
  const childWrite = pool.calls.find((x) => x.sql.includes('INSERT INTO littlesteps.children'));
  const vaccineWrite = pool.calls.find((x) => x.sql.includes('INSERT INTO littlesteps.vaccination_records'));
  const growthWrite = pool.calls.find((x) => x.sql.includes('INSERT INTO littlesteps.growth_measurements'));
  assert.equal(childWrite.values[1], 'parent-a');
  assert.match(childWrite.sql, /ON CONFLICT\(id\)/);
  assert.match(vaccineWrite.sql, /c\.parent_id=\$13/);
  assert.equal(vaccineWrite.values[12], 'parent-a');
  assert.match(growthWrite.sql, /c\.parent_id=\$9/);
  assert.equal(growthWrite.values[8], 'parent-a');
  assert.deepEqual(pool.calls.find((x) => x.sql === 'COMMIT')?.values, []);
});

