import { createHash, randomBytes, scryptSync, timingSafeEqual } from 'node:crypto';

const json = (res, status, value) => {
  const body = JSON.stringify(value);
  res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'content-length': Buffer.byteLength(body), 'cache-control': 'no-store' });
  res.end(body);
};

export class CentralApi {
  constructor({ pool, adminEmail = '', adminPasswordHash = '', now = () => new Date() }) {
    this.pool = pool;
    this.adminEmail = adminEmail.trim().toLowerCase();
    this.adminPasswordHash = adminPasswordHash;
    this.now = now;
    this.sessions = new Map();
  }

  async initialize() {
    await this.pool.query(`
      CREATE SCHEMA IF NOT EXISTS littlesteps;
      CREATE TABLE IF NOT EXISTS littlesteps.parents (
        id uuid PRIMARY KEY, phone text NOT NULL UNIQUE, name text NOT NULL, email text NOT NULL,
        phone_verified boolean NOT NULL DEFAULT true, created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL,
        last_sync_at timestamptz NOT NULL DEFAULT now()
      );
      CREATE TABLE IF NOT EXISTS littlesteps.children (
        id uuid PRIMARY KEY, parent_id uuid NOT NULL REFERENCES littlesteps.parents(id) ON DELETE CASCADE,
        name text NOT NULL, dob date NOT NULL, gender text NOT NULL, schedule_id text NOT NULL DEFAULT 'uip',
        created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL
      );
      CREATE TABLE IF NOT EXISTS littlesteps.vaccination_records (
        id uuid PRIMARY KEY, child_id uuid NOT NULL REFERENCES littlesteps.children(id) ON DELETE CASCADE,
        vaccine_id text NOT NULL, vaccine_name text NOT NULL, schedule_id text NOT NULL,
        due_date date NOT NULL, given_date date, status text NOT NULL,
        hospital text, batch_number text, created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL
      );
      CREATE TABLE IF NOT EXISTS littlesteps.growth_measurements (
        id uuid PRIMARY KEY, child_id uuid NOT NULL REFERENCES littlesteps.children(id) ON DELETE CASCADE,
        measurement_date timestamptz NOT NULL, height_cm double precision NOT NULL,
        weight_kg double precision NOT NULL, notes text, created_at timestamptz NOT NULL, updated_at timestamptz NOT NULL
      );
      CREATE TABLE IF NOT EXISTS littlesteps.parent_sessions (
        token_hash text PRIMARY KEY, parent_id uuid NOT NULL REFERENCES littlesteps.parents(id) ON DELETE CASCADE,
        expires_at timestamptz NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
      );
      CREATE INDEX IF NOT EXISTS idx_children_parent ON littlesteps.children(parent_id);
      CREATE INDEX IF NOT EXISTS idx_vaccinations_child ON littlesteps.vaccination_records(child_id);
      CREATE INDEX IF NOT EXISTS idx_growth_child ON littlesteps.growth_measurements(child_id);
    `);
  }

  #adminSessions = new Map();
  #adminFailures = new Map();
  #parentTokenHash(token) {
    return createHash('sha256').update(token).digest('hex');
  }

  async registerParent({ id, phone, name, email, createdAt, updatedAt }) {
    try {
      await this.pool.query('INSERT INTO littlesteps.parents(id,phone,name,email,phone_verified,created_at,updated_at) VALUES($1,$2,$3,$4,true,$5,$6)', [id, phone, name, email, createdAt, updatedAt]);
    } catch (error) {
      if (error.code === '23505') {
        const duplicate = new Error('account_exists');
        duplicate.statusCode = 409;
        throw duplicate;
      }
      throw error;
    }
    return { accessToken: await this.createParentSession(id) };
  }

  async handle(req, res, url, body) {
    const route = `${req.method} ${url.pathname}`;
    if (route === 'POST /api/admin/login') {
      const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
      const password = typeof body.password === 'string' ? body.password : '';
      const ip = req.socket?.remoteAddress ?? 'unknown';
      const now = this.now().getTime();
      const failures = (this.#adminFailures.get(ip) ?? []).filter((time) => now - time < 15 * 60 * 1000);
      if (failures.length >= 10) return json(res, 429, { error: 'login_rate_limited' });
      if (!this.adminEmail || !this.adminPasswordHash || email !== this.adminEmail || !this.#verifyAdminPassword(password)) {
        failures.push(now);
        this.#adminFailures.set(ip, failures);
        return json(res, 401, { error: 'invalid_credentials' });
      }
      this.#adminFailures.delete(ip);
      const token = randomBytes(32).toString('base64url');
      this.#adminSessions.set(token, this.now().getTime() + 8 * 60 * 60 * 1000);
      return json(res, 200, { token });
    }
    if (url.pathname.startsWith('/api/admin/')) {
      const token = this.#bearer(req);
      if (!token || (this.#adminSessions.get(token) ?? 0) <= this.now().getTime()) {
        if (token) this.#adminSessions.delete(token);
        return json(res, 401, { error: 'admin_authorization_required' });
      }
      return this.#admin(req, res, url);
    }
    if (route === 'POST /api/sync') {
      const parentId = await this.#parentId(req);
      if (!parentId) return json(res, 401, { error: 'parent_authorization_required' });
      return this.#sync(req, res, parentId, body);
    }
    return false;
  }

  async createParentSession(parentId) {
    const token = randomBytes(32).toString('base64url');
    await this.pool.query('INSERT INTO littlesteps.parent_sessions(token_hash,parent_id,expires_at) VALUES($1,$2,$3)', [this.#parentTokenHash(token), parentId, new Date(this.now().getTime() + 30 * 86400000)]);
    return token;
  }

  async #parentId(req) {
    const token = this.#bearer(req);
    if (!token) return null;
    const result = await this.pool.query('SELECT parent_id FROM littlesteps.parent_sessions WHERE token_hash=$1 AND expires_at > now()', [this.#parentTokenHash(token)]);
    return result.rows[0]?.parent_id ?? null;
  }

  #bearer(req) {
    const header = req.headers.authorization ?? '';
    return header.startsWith('Bearer ') ? header.slice(7) : null;
  }

  #verifyAdminPassword(password) {
    const [scheme, salt, expected] = this.adminPasswordHash.split('$');
    if (scheme !== 'scrypt' || !salt || !expected || !password) return false;
    try {
      const actual = scryptSync(password, salt, Buffer.from(expected, 'hex').length);
      const target = Buffer.from(expected, 'hex');
      return actual.length === target.length && timingSafeEqual(actual, target);
    } catch { return false; }
  }

  async #admin(req, res, url) {
    const routes = new Set(['/api/admin/dashboard', '/api/admin/parents', '/api/admin/children', '/api/admin/vaccinations', '/api/admin/growth']);
    if (req.method !== 'GET' || !routes.has(url.pathname)) return json(res, 404, { error: 'not_found' });
    const q = `%${(url.searchParams.get('q') ?? '').slice(0, 120)}%`;
    let sql;
    if (url.pathname.endsWith('/dashboard')) {
      const result = await this.pool.query(`SELECT (SELECT count(*)::int FROM littlesteps.parents) AS parents,(SELECT count(*)::int FROM littlesteps.children) AS children,(SELECT count(*)::int FROM littlesteps.vaccination_records WHERE status='completed') AS completed,(SELECT count(*)::int FROM littlesteps.vaccination_records WHERE status='upcoming') AS upcoming,(SELECT count(*)::int FROM littlesteps.vaccination_records WHERE status='overdue') AS overdue,(SELECT max(last_sync_at) FROM littlesteps.parents) AS last_sync_at`);
      return json(res, 200, result.rows[0]);
    }
    if (url.pathname.endsWith('/parents')) sql = ['SELECT p.id,p.name,p.phone,p.email,count(c.id)::int AS children_count,p.last_sync_at FROM littlesteps.parents p LEFT JOIN littlesteps.children c ON c.parent_id=p.id WHERE p.name ILIKE $1 OR p.phone ILIKE $1 OR p.email ILIKE $1 GROUP BY p.id ORDER BY p.updated_at DESC LIMIT 500', [q]];
    else if (url.pathname.endsWith('/children')) sql = ['SELECT c.*,p.name AS parent_name,p.phone AS parent_phone FROM littlesteps.children c JOIN littlesteps.parents p ON p.id=c.parent_id WHERE c.name ILIKE $1 OR p.name ILIKE $1 OR p.phone ILIKE $1 ORDER BY c.updated_at DESC LIMIT 1000', [q]];
    else if (url.pathname.endsWith('/vaccinations')) sql = ["SELECT v.*,c.name AS child_name,p.name AS parent_name FROM littlesteps.vaccination_records v JOIN littlesteps.children c ON c.id=v.child_id JOIN littlesteps.parents p ON p.id=c.parent_id WHERE c.name ILIKE $1 OR p.name ILIKE $1 OR v.vaccine_name ILIKE $1 ORDER BY v.due_date DESC LIMIT 2000", [q]];
    else sql = ['SELECT g.*,c.name AS child_name,p.name AS parent_name FROM littlesteps.growth_measurements g JOIN littlesteps.children c ON c.id=g.child_id JOIN littlesteps.parents p ON p.id=c.parent_id WHERE c.name ILIKE $1 OR p.name ILIKE $1 ORDER BY g.measurement_date DESC LIMIT 2000', [q]];
    const result = await this.pool.query(sql[0], sql[1]);
    return json(res, 200, { data: result.rows, lastSyncAt: this.now().toISOString() });
  }

  async #sync(req, res, parentId, body) {
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      const parent = await client.query('SELECT id FROM littlesteps.parents WHERE id=$1 FOR UPDATE', [parentId]);
      if (!parent.rowCount) { await client.query('ROLLBACK'); return json(res, 404, { error: 'parent_not_found' }); }
      for (const c of body.children ?? []) {
        await client.query(`INSERT INTO littlesteps.children AS target(id,parent_id,name,dob,gender,schedule_id,created_at,updated_at) VALUES($1,$2,$3,$4,$5,$6,$7,$8) ON CONFLICT(id) DO UPDATE SET name=excluded.name,dob=excluded.dob,gender=excluded.gender,schedule_id=excluded.schedule_id,updated_at=excluded.updated_at WHERE target.parent_id=excluded.parent_id`, [c.id,parentId,c.name,c.dob,c.gender,c.schedule_id ?? 'uip',c.created_at,c.updated_at]);
      }
      for (const v of body.vaccinations ?? []) {
        await client.query(`INSERT INTO littlesteps.vaccination_records AS target(id,child_id,vaccine_id,vaccine_name,schedule_id,due_date,given_date,status,hospital,batch_number,created_at,updated_at) SELECT $1,c.id,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12 FROM littlesteps.children c WHERE c.id=$2 AND c.parent_id=$13 ON CONFLICT(id) DO UPDATE SET vaccine_id=excluded.vaccine_id,vaccine_name=excluded.vaccine_name,schedule_id=excluded.schedule_id,due_date=excluded.due_date,given_date=excluded.given_date,status=excluded.status,hospital=excluded.hospital,batch_number=excluded.batch_number,updated_at=excluded.updated_at WHERE target.child_id=excluded.child_id`, [v.id,v.child_id,v.vaccine_id,v.vaccine_name,v.schedule_id,v.due_date,v.given_date,v.status,v.hospital,v.batch_no,v.created_at,v.updated_at,parentId]);
      }
      for (const g of body.growth ?? []) {
        await client.query(`INSERT INTO littlesteps.growth_measurements AS target(id,child_id,measurement_date,height_cm,weight_kg,notes,created_at,updated_at) SELECT $1,c.id,$3,$4,$5,$6,$7,$8 FROM littlesteps.children c WHERE c.id=$2 AND c.parent_id=$9 ON CONFLICT(id) DO UPDATE SET measurement_date=excluded.measurement_date,height_cm=excluded.height_cm,weight_kg=excluded.weight_kg,notes=excluded.notes,updated_at=excluded.updated_at WHERE target.child_id=excluded.child_id`, [g.id,g.child_id,g.measured_at,g.height_cm,g.weight_kg,g.notes,g.created_at,g.updated_at,parentId]);
      }
      await client.query('UPDATE littlesteps.parents SET last_sync_at=now(),updated_at=now() WHERE id=$1', [parentId]);
      const [children,vaccinations,growth] = await Promise.all([
        client.query('SELECT id,name,dob,gender,schedule_id,created_at,updated_at FROM littlesteps.children WHERE parent_id=$1',[parentId]),
        client.query('SELECT v.* FROM littlesteps.vaccination_records v JOIN littlesteps.children c ON c.id=v.child_id WHERE c.parent_id=$1',[parentId]),
        client.query('SELECT g.* FROM littlesteps.growth_measurements g JOIN littlesteps.children c ON c.id=g.child_id WHERE c.parent_id=$1',[parentId]),
      ]);
      await client.query('COMMIT');
      return json(res,200,{children:children.rows,vaccinations:vaccinations.rows,growth:growth.rows,lastSyncAt:this.now().toISOString()});
    } catch (error) {
      await client.query('ROLLBACK').catch(()=>{});
      throw error;
    } finally { client.release(); }
  }
}

export function hashAdminPassword(password, salt = randomBytes(16).toString('hex')) {
  return `scrypt$${salt}$${scryptSync(password, salt, 32).toString('hex')}`;
}
