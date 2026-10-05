import pg from 'pg';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const { Pool, types } = pg;
const SCHEMA = 'littlesteps';
const TABLES = [
  'parents',
  'children',
  'vaccination_records',
  'growth_measurements',
  'parent_sessions',
];
const DELETE_ORDER = [
  'parent_sessions',
  'growth_measurements',
  'vaccination_records',
  'children',
  'parents',
];
let migrationStage = 'environment validation';

// Keep PostgreSQL date/time values as strings so node-postgres does not truncate
// sub-millisecond timestamp precision while copying them through JavaScript Date.
for (const oid of [1082, 1114, 1184]) types.setTypeParser(oid, (value) => value);

function requiredUrl(name) {
  const value = process.env[name];
  if (typeof value !== 'string' || value.trim() === '') {
    throw new Error(`Required environment variable is missing: ${name}`);
  }
  return new URL(value);
}

function assertSafeEndpoints(localUrl, neonUrl) {
  const localHost = localUrl.hostname.toLowerCase().replace(/^\[|\]$/g, '');
  const isLocal = ['localhost', '127.0.0.1', '::1'].includes(localHost);
  if (!isLocal) throw new Error('DATABASE_URL must point to local PostgreSQL.');

  const neonHost = neonUrl.hostname.toLowerCase();
  if (!neonHost.endsWith('.neon.tech')) {
    throw new Error('NEON_DATABASE_URL must point to a Neon PostgreSQL host.');
  }
  if (neonUrl.searchParams.get('sslmode') === 'disable') {
    throw new Error('NEON_DATABASE_URL must not disable TLS.');
  }

  const endpointKey = (url) => JSON.stringify({
    host: url.hostname.toLowerCase(),
    port: url.port || '5432',
    database: decodeURIComponent(url.pathname.replace(/^\//, '')),
    user: decodeURIComponent(url.username),
  });
  if (endpointKey(localUrl) === endpointKey(neonUrl)) {
    throw new Error('Source and destination resolve to the same database endpoint.');
  }
}

function quoteIdentifier(identifier) {
  if (!/^[a-z_][a-z0-9_]*$/.test(identifier)) {
    throw new Error('Unexpected database identifier; migration stopped safely.');
  }
  return `"${identifier}"`;
}

function qualifiedTable(table) {
  return `${quoteIdentifier(SCHEMA)}.${quoteIdentifier(table)}`;
}

async function columnsFor(client, table) {
  const result = await client.query(
    `SELECT column_name
       FROM information_schema.columns
      WHERE table_schema = $1 AND table_name = $2
      ORDER BY ordinal_position`,
    [SCHEMA, table],
  );
  const columns = result.rows.map((row) => row.column_name);
  if (columns.length === 0) {
    throw new Error(`Required table is missing: ${SCHEMA}.${table}`);
  }
  columns.forEach(quoteIdentifier);
  return columns;
}

async function assertSameColumns(client, table, expectedColumns) {
  const columns = await columnsFor(client, table);
  if (JSON.stringify(columns) !== JSON.stringify(expectedColumns)) {
    throw new Error(`Source and destination columns differ for ${SCHEMA}.${table}.`);
  }
}

async function insertRows(client, table, columns, rows) {
  if (rows.length === 0) return;
  const names = columns.map(quoteIdentifier).join(', ');
  const placeholders = columns.map((_, index) => `$${index + 1}`).join(', ');
  const sql = `INSERT INTO ${qualifiedTable(table)} (${names}) VALUES (${placeholders})`;
  for (const row of rows) {
    await client.query(sql, columns.map((column) => row[column]));
  }
}

async function countRows(client, table) {
  const result = await client.query(`SELECT count(*)::bigint AS count FROM ${qualifiedTable(table)}`);
  return Number(result.rows[0].count);
}

async function migrate() {
  // DATABASE_URL is read-only source configuration. This script never assigns
  // to process.env and uses NEON_DATABASE_URL exclusively for the destination.
  const localUrl = requiredUrl('DATABASE_URL');
  const neonUrl = requiredUrl('NEON_DATABASE_URL');
  migrationStage = 'endpoint validation';
  assertSafeEndpoints(localUrl, neonUrl);

  migrationStage = 'connection pool initialization';
  const localPool = new Pool({ connectionString: localUrl.toString(), max: 1 });
  const neonPool = new Pool({
    connectionString: neonUrl.toString(),
    ssl: { rejectUnauthorized: true },
    max: 1,
  });
  let localClient;
  let neonClient;
  let localReadTransaction = false;
  let neonTransaction = false;

  try {
    console.log('Connecting to the local source and Neon destination.');
    migrationStage = 'local source connection';
    localClient = await localPool.connect();
    migrationStage = 'Neon destination connection';
    neonClient = await neonPool.connect();

    migrationStage = 'database identity validation';
    const [localIdentity, neonIdentity] = await Promise.all([
      localClient.query('SELECT current_database() AS database_name'),
      neonClient.query('SELECT current_database() AS database_name'),
    ]);
    if (localIdentity.rows[0].database_name !== 'littlesteps' ||
        neonIdentity.rows[0].database_name !== 'neondb') {
      throw new Error('Source must select littlesteps and Neon must select neondb.');
    }

    await localClient.query('BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY');
    localReadTransaction = true;
    const sourceTables = new Map();
    const sourceCounts = {};
    for (const table of TABLES) {
      migrationStage = `schema/column validation and local read: ${table}`;
      const columns = await columnsFor(localClient, table);
      await assertSameColumns(neonClient, table, columns);
      const result = await localClient.query(
        `SELECT ${columns.map(quoteIdentifier).join(', ')} FROM ${qualifiedTable(table)}`,
      );
      sourceTables.set(table, { columns, rows: result.rows });
      sourceCounts[table] = result.rowCount;
      console.log(`Read ${table}: ${result.rowCount} rows.`);
    }

    migrationStage = 'Neon transaction start';
    await neonClient.query('BEGIN');
    neonTransaction = true;
    migrationStage = 'Neon target-table clearing';
    for (const table of DELETE_ORDER) {
      await neonClient.query(`DELETE FROM ${qualifiedTable(table)}`);
    }
    console.log('Cleared only the five LittleSteps destination tables.');

    for (const table of TABLES) {
      migrationStage = `Neon row insertion: ${table}`;
      const { columns, rows } = sourceTables.get(table);
      await insertRows(neonClient, table, columns, rows);
      console.log(`Inserted ${table}: ${rows.length} rows.`);
    }

    const verifiedCounts = {};
    for (const table of TABLES) {
      migrationStage = `Neon row-count verification: ${table}`;
      verifiedCounts[table] = await countRows(neonClient, table);
      if (verifiedCounts[table] !== sourceCounts[table]) {
        throw new Error(`Row-count verification failed for ${table}.`);
      }
    }

    migrationStage = 'Neon transaction commit';
    await neonClient.query('COMMIT');
    neonTransaction = false;
    await localClient.query('COMMIT');
    localReadTransaction = false;
    console.log('Neon transaction committed. Verified destination counts:');
    for (const table of TABLES) {
      console.log(`${table}: ${verifiedCounts[table]} rows.`);
    }
  } catch (error) {
    if (neonTransaction && neonClient) {
      await neonClient.query('ROLLBACK').catch(() => {});
      neonTransaction = false;
    }
    if (localReadTransaction && localClient) {
      await localClient.query('ROLLBACK').catch(() => {});
      localReadTransaction = false;
    }
    // Do not print driver error messages; they can contain connection details.
    const code = typeof error?.code === 'string' && /^[A-Z0-9_-]{1,32}$/.test(error.code)
      ? ` code=${error.code}`
      : '';
    console.error(`Migration stopped safely during ${migrationStage} (${error?.name || 'Error'}).${code}`);
    process.exitCode = 1;
  } finally {
    localClient?.release();
    neonClient?.release();
    await Promise.all([localPool.end(), neonPool.end()]);
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  migrate().catch((error) => {
    const safeReasons = new Set([
      'DATABASE_URL must point to local PostgreSQL.',
      'NEON_DATABASE_URL must point to a Neon PostgreSQL host.',
      'NEON_DATABASE_URL must not disable TLS.',
      'Source and destination resolve to the same database endpoint.',
    ]);
    const message = typeof error?.message === 'string' &&
      (/^Required environment variable is missing: (DATABASE_URL|NEON_DATABASE_URL)$/.test(error.message) ||
       safeReasons.has(error.message))
      ? ` ${error.message}`
      : '';
    const code = typeof error?.code === 'string' && /^[A-Z0-9_-]{1,32}$/.test(error.code)
      ? ` code=${error.code}`
      : '';
    console.error(`Migration stopped safely during ${migrationStage} (${error?.name || 'Error'}).${code}${message}`);
    process.exitCode = 1;
  });
}
