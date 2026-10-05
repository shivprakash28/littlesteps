import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { DatabaseSync } from 'node:sqlite';
import pg from 'pg';
import { CentralApi } from './central_api.mjs';

const DEFAULT_PROVIDER_URL = 'https://cpaas.messagecentral.com';
const CHALLENGE_TTL_MS = 5 * 60 * 1000;
const PROOF_TTL_MS = 10 * 60 * 1000;
const RESEND_COOLDOWN_MS = 60 * 1000;
const VERIFY_ATTEMPT_LIMIT = 5;
const SENDS_PER_HOUR_LIMIT = 5;
const IP_REQUESTS_PER_HOUR_LIMIT = 30;
const MAX_BODY_BYTES = 8 * 1024;
const MAX_SYNC_BODY_BYTES = 2 * 1024 * 1024;

export class ApiProblem extends Error {
  constructor(status, code, retryAfterSeconds) {
    super(code);
    this.status = status;
    this.code = code;
    this.retryAfterSeconds = retryAfterSeconds;
  }
}

export function normalizeIndianPhone(input) {
  if (typeof input !== 'string') return null;
  let digits = input.replace(/[\s()+-]/g, '');
  if (digits.startsWith('0091')) digits = digits.slice(4);
  else if (digits.startsWith('91') && digits.length === 12) digits = digits.slice(2);
  else if (digits.startsWith('0') && digits.length === 11) digits = digits.slice(1);
  return /^[6-9]\d{9}$/.test(digits) ? digits : null;
}

const hmac = (key, value) =>
  createHmac('sha256', key).update(value, 'utf8').digest('hex');
const randomRef = () => randomBytes(32).toString('base64url');

function providerCode(response) {
  return Number(response?.data?.responseCode ?? response?.responseCode ?? 0);
}

function safeProviderMessage(message, sensitiveValues) {
  if (typeof message !== 'string') return null;
  let value = message.replace(/[\r\n\t]+/g, ' ').trim().slice(0, 240);
  for (const secret of sensitiveValues
    .filter((item) => typeof item === 'string' && item.length > 0)
    .sort((a, b) => b.length - a.length)) {
    value = value.split(secret).join('[redacted]');
  }
  return value || null;
}

function parseProviderBody(text) {
  try {
    return JSON.parse(text);
  } catch {
    return {};
  }
}

function logVerifyDiagnostic(fields) {
  // Never include OTPs, provider verification IDs, customer IDs, or auth tokens.
  process.stdout.write(`[MessageCentral verify] ${JSON.stringify(fields)}\n`);
}

function logSendDiagnostic(fields) {
  // Recovery-send diagnostics intentionally contain only provider metadata and a phone suffix.
  process.stdout.write(`[MessageCentral send] ${JSON.stringify(fields)}\n`);
}

export function createMessageCentralClient({
  customerId,
  authToken,
  fetchImpl = fetch,
  baseUrl = DEFAULT_PROVIDER_URL,
  logger = logVerifyDiagnostic,
  sendLogger = logSendDiagnostic,
}) {
  return {
    async sendOtp(phone, { operation = 'registration-send' } = {}) {
      if (!customerId || !authToken) throw new ApiProblem(503, 'otp_service_not_configured');
      const url = new URL('/verification/v3/send', baseUrl);
      url.search = new URLSearchParams({
        customerId,
        countryCode: '91',
        mobileNumber: phone,
        flowType: 'SMS',
        otpLength: '6',
      }).toString();
      let response;
      try {
        response = await fetchImpl(url, {
          method: 'POST',
          headers: { authToken, accept: 'application/json' },
          signal: AbortSignal.timeout(12000),
        });
      } catch (error) {
        if (operation === 'forgot-password-send') {
          sendLogger({
            operation,
            httpStatus: null,
            providerResponseCode: null,
            providerMessage: null,
            hasVerificationId: false,
            phoneSuffix: phone.slice(-4),
            outcome: typeof error?.name === 'string' ? error.name.slice(0, 60) : 'request_error',
          });
        }
        throw error;
      }
      const responseText = await response.text().catch(() => '');
      const body = parseProviderBody(responseText);
      const code = providerCode(body);
      const data = body?.data ?? body;
      const verificationId = data?.verificationId ?? data?.verficationId;
      if (operation === 'forgot-password-send') {
        const accepted = response.ok && code === 200 && verificationId != null;
        sendLogger({
          operation,
          httpStatus: response.status,
          providerResponseCode: code || null,
          providerMessage: safeProviderMessage(
            data?.errorMessage ?? body?.errorMessage ?? body?.message ?? body?.error ?? responseText,
            [authToken, customerId, phone, `+91${phone}`, verificationId == null ? null : String(verificationId)],
          ),
          hasVerificationId: verificationId != null,
          phoneSuffix: phone.slice(-4),
          outcome: accepted ? 'accepted' : 'rejected',
        });
      }
      if (
        !response.ok ||
        (code && code !== 200) ||
        verificationId == null ||
        (operation === 'forgot-password-send' && code !== 200)
      ) {
        throw new ApiProblem(code === 800 ? 429 : 502, code === 800 ? 'otp_rate_limited' : 'otp_provider_unavailable');
      }
      return { verificationId: String(verificationId), expiresInSeconds: Number(data?.timeout) || 300 };
    },

    async verifyOtp(verificationId, otp, { phone } = {}) {
      if (!customerId || !authToken) throw new ApiProblem(503, 'otp_service_not_configured');
      const url = new URL('/verification/v3/validateOtp', baseUrl);
      url.search = new URLSearchParams({
        verificationId,
        code: otp,
      }).toString();
      let response;
      try {
        response = await fetchImpl(url, {
          method: 'GET',
          headers: { authToken, accept: 'application/json' },
          signal: AbortSignal.timeout(12000),
        });
      } catch (error) {
        logger({
          validationUrlPath: url.pathname,
          outcome: 'request_error',
          authTokenPresent: Boolean(authToken),
          authTokenLength: typeof authToken === 'string' ? authToken.length : 0,
          hasVerificationId: Boolean(verificationId),
          errorType: typeof error?.name === 'string' ? error.name.slice(0, 60) : 'Error',
        });
        throw error;
      }
      const responseText = await response.text().catch(() => '');
      const body = parseProviderBody(responseText);
      const code = providerCode(body);
      const status = String(body?.data?.verificationStatus ?? body?.verificationStatus ?? '').toUpperCase();
      const providerMessage = safeProviderMessage(
        body?.data?.errorMessage ?? body?.errorMessage ?? body?.message ?? body?.error ?? responseText,
        [authToken, customerId, verificationId, otp, phone ? `+91${phone}` : null, phone],
      );
      logger({
        validationUrlPath: url.pathname,
        outcome: response.ok && code === 200 && status === 'VERIFICATION_COMPLETED'
          ? 'verified'
          : 'rejected_or_unexpected',
        authTokenPresent: Boolean(authToken),
        authTokenLength: typeof authToken === 'string' ? authToken.length : 0,
        hasVerificationId: Boolean(verificationId),
        httpStatus: response.status,
        providerResponseCode: code || null,
        providerVerificationStatus: status || null,
        providerErrorMessage: providerMessage,
      });
      if (response.ok && code === 200 && status === 'VERIFICATION_COMPLETED') return { valid: true };
      if (code === 702 || code === 700) return { valid: false, reason: 'invalid_otp' };
      if (code === 705) return { valid: false, reason: 'otp_expired' };
      if (code === 800) return { valid: false, reason: 'otp_attempts_exhausted' };
      if (code === 703) return { valid: false, reason: 'otp_already_used' };
      if (code === 505) return { valid: false, reason: 'otp_invalid_reference' };
      throw new ApiProblem(502, 'otp_provider_unavailable');
    },
  };
}

export function createOtpServer({
  config = {},
  provider,
  now = Date.now,
  registrySecret = randomBytes(32),
  database = new DatabaseSync(':memory:'),
  centralApi,
} = {}) {
  const challenges = new Map();
  const expiredChallenges = new Map();
  const registrationProofs = new Map();
  const resetProofs = new Map();
  const phoneSends = new Map();
  const ipSends = new Map();
  const inFlightSends = new Set();

  database.exec(`CREATE TABLE IF NOT EXISTS registered_phones (
    phone_hash TEXT PRIMARY KEY,
    proof_hash TEXT NOT NULL UNIQUE,
    created_at INTEGER NOT NULL
  )`);

  const phoneHash = (phone) => hmac(registrySecret, `phone:${phone}`);
  const proofHash = (proof) => hmac(registrySecret, `registration:${proof}`);
  const safeProvider = provider ?? createMessageCentralClient(config);

  function prune() {
    const time = now();
    for (const [key, value] of challenges) {
      if (value.expiresAt <= time) {
        challenges.delete(key);
        expiredChallenges.set(key, { kind: value.kind, expiresAt: time + PROOF_TTL_MS });
      }
    }
    for (const [key, value] of expiredChallenges) if (value.expiresAt <= time) expiredChallenges.delete(key);
    for (const [key, value] of registrationProofs) if (value.expiresAt <= time) registrationProofs.delete(key);
    for (const [key, value] of resetProofs) if (value.expiresAt <= time) resetProofs.delete(key);
    for (const [key, value] of phoneSends) {
      value.timestamps = value.timestamps.filter((stamp) => time - stamp < 60 * 60 * 1000);
      if (value.timestamps.length === 0 && value.cooldownUntil <= time) phoneSends.delete(key);
    }
    for (const [key, value] of ipSends) {
      value.timestamps = value.timestamps.filter((stamp) => time - stamp < 60 * 60 * 1000);
      if (value.timestamps.length === 0) ipSends.delete(key);
    }
  }

  function registered(phone) {
    return database.prepare('SELECT phone_hash FROM registered_phones WHERE phone_hash = ?').get(phoneHash(phone)) != null;
  }

  async function sendOtp(kind, rawPhone, ip) {
    prune();
    const phone = normalizeIndianPhone(rawPhone);
    if (!phone) throw new ApiProblem(400, 'invalid_phone');
    if (kind === 'registration' && registered(phone)) throw new ApiProblem(409, 'account_exists');
    const nowValue = now();
    const rateKey = `${kind}:${phone}`;
    const sendKey = `${ip}:${kind}`;
    const sent = phoneSends.get(rateKey) ?? { cooldownUntil: 0, timestamps: [] };
    const fromIp = ipSends.get(sendKey) ?? { timestamps: [] };
    if (inFlightSends.has(rateKey)) throw new ApiProblem(429, 'otp_wait_before_resending', 60);
    if (sent.cooldownUntil > nowValue) throw new ApiProblem(429, 'otp_wait_before_resending', Math.ceil((sent.cooldownUntil - nowValue) / 1000));
    if (sent.timestamps.length >= SENDS_PER_HOUR_LIMIT || fromIp.timestamps.length >= IP_REQUESTS_PER_HOUR_LIMIT) {
      throw new ApiProblem(429, 'otp_rate_limited', 3600);
    }

    inFlightSends.add(rateKey);
    sent.cooldownUntil = nowValue + RESEND_COOLDOWN_MS;
    phoneSends.set(rateKey, sent);
    try {
      const result = await safeProvider.sendOtp(
        phone,
        kind === 'reset' ? { operation: 'forgot-password-send' } : undefined,
      );
      const current = now();
      sent.timestamps.push(current);
      sent.cooldownUntil = current + RESEND_COOLDOWN_MS;
      const currentIp = ipSends.get(sendKey) ?? { timestamps: [] };
      currentIp.timestamps.push(current);
      ipSends.set(sendKey, currentIp);
      for (const [id, challenge] of challenges) {
        if (challenge.kind === kind && challenge.phone === phone) challenges.delete(id);
      }
      const verificationId = randomRef();
      challenges.set(verificationId, {
        kind,
        phone,
        providerVerificationId: result.verificationId,
        expiresAt: current + Math.min(Math.max(result.expiresInSeconds * 1000, 60_000), CHALLENGE_TTL_MS),
        attempts: 0,
      });
      return { success: true, verificationId, resendAfterSeconds: 60 };
    } catch (error) {
      sent.cooldownUntil = 0;
      if (error instanceof ApiProblem) throw error;
      throw new ApiProblem(503, 'otp_provider_unavailable');
    } finally {
      inFlightSends.delete(rateKey);
    }
  }

  async function verifyOtp(kind, rawId, rawOtp) {
    prune();
    const challenge = typeof rawId === 'string' ? challenges.get(rawId) : null;
    if (!challenge || challenge.kind !== kind) {
      if (expiredChallenges.get(rawId)?.kind === kind) throw new ApiProblem(410, 'otp_expired');
      throw new ApiProblem(400, 'otp_invalid_reference');
    }
    if (challenge.expiresAt <= now()) {
      challenges.delete(rawId);
      throw new ApiProblem(410, 'otp_expired');
    }
    if (typeof rawOtp !== 'string' || !/^\d{6}$/.test(rawOtp)) throw new ApiProblem(400, 'invalid_otp');
    let result;
    try {
      result = await safeProvider.verifyOtp(challenge.providerVerificationId, rawOtp, {
        phone: challenge.phone,
      });
    } catch (error) {
      if (error instanceof ApiProblem) throw error;
      throw new ApiProblem(503, 'otp_provider_unavailable');
    }
    challenge.attempts += 1;
    if (!result.valid) {
      if (result.reason === 'otp_expired') {
        challenges.delete(rawId);
        throw new ApiProblem(410, 'otp_expired');
      }
      if (result.reason === 'otp_attempts_exhausted') {
        challenges.delete(rawId);
        throw new ApiProblem(429, 'otp_attempts_exhausted');
      }
      if (challenge.attempts >= VERIFY_ATTEMPT_LIMIT) {
        challenges.delete(rawId);
        throw new ApiProblem(429, 'otp_attempts_exhausted');
      }
      throw new ApiProblem(400, result.reason === 'otp_already_used' ? 'otp_already_used' : 'invalid_otp');
    }

    challenges.delete(rawId);
    const reference = randomRef();
    const proof = { phone: challenge.phone, expiresAt: now() + PROOF_TTL_MS };
    if (kind === 'registration') registrationProofs.set(reference, proof);
    else resetProofs.set(reference, proof);
    return kind === 'registration'
      ? { success: true, registrationVerificationReference: reference }
      : { success: true, resetVerificationReference: reference };
  }

  async function completeRegistration(rawPhone, rawReference, profile) {
    prune();
    const phone = normalizeIndianPhone(rawPhone);
    const proof = typeof rawReference === 'string' ? registrationProofs.get(rawReference) : null;
    if (!phone || !proof || proof.phone !== phone || proof.expiresAt <= now()) {
      throw new ApiProblem(403, 'phone_verification_required');
    }
    let central = {};
    if (profile && centralApi) {
      if (typeof profile.id !== 'string' || typeof profile.name !== 'string' || typeof profile.email !== 'string') throw new ApiProblem(400, 'invalid_registration');
      try {
        central = await centralApi.registerParent({
          id: profile.id,
          phone: `+91${phone}`,
          name: profile.name.trim().slice(0, 120),
          email: profile.email.trim().toLowerCase().slice(0, 254),
          createdAt: new Date(now()).toISOString(),
          updatedAt: new Date(now()).toISOString(),
        });
      } catch (error) {
        if (error?.statusCode === 409) throw new ApiProblem(409, 'account_exists');
        throw new ApiProblem(503, 'central_database_unavailable');
      }
    }
    const pHash = phoneHash(phone);
    const tHash = proofHash(rawReference);
    const previous = database.prepare('SELECT proof_hash FROM registered_phones WHERE phone_hash = ?').get(pHash);
    if (previous) {
      if (timingSafeEqual(Buffer.from(previous.proof_hash, 'hex'), Buffer.from(tHash, 'hex'))) {
        registrationProofs.delete(rawReference);
        return { success: true };
      }
      throw new ApiProblem(409, 'account_exists');
    }
    try {
      database.prepare('INSERT INTO registered_phones(phone_hash, proof_hash, created_at) VALUES(?, ?, ?)').run(pHash, tHash, now());
    } catch {
      throw new ApiProblem(409, 'account_exists');
    }
    registrationProofs.delete(rawReference);
    return { success: true, ...central };
  }

  function consumeResetProof(rawPhone, rawReference) {
    prune();
    const phone = normalizeIndianPhone(rawPhone);
    const proof = typeof rawReference === 'string' ? resetProofs.get(rawReference) : null;
    if (!phone || !proof || proof.phone !== phone || proof.expiresAt <= now()) {
      throw new ApiProblem(403, 'password_reset_verification_required');
    }
    const pHash = phoneHash(phone);
    const tHash = hmac(registrySecret, `reset:${rawReference}`);
    database.prepare('INSERT OR IGNORE INTO registered_phones(phone_hash, proof_hash, created_at) VALUES(?, ?, ?)').run(pHash, tHash, now());
    resetProofs.delete(rawReference);
    return { success: true };
  }

  const server = createServer(async (req, res) => {
    res.setHeader('Cache-Control', 'no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    try {
      const url = new URL(req.url ?? '/', 'http://otp.local');
      if (req.method === 'GET' && url.pathname === '/health') {
        return sendJson(res, 200, { status: 'ok', providerConfigured: Boolean(config.customerId && config.authToken) });
      }
      if (centralApi && (url.pathname.startsWith('/api/admin/') || url.pathname === '/api/sync')) {
        const body = req.method === 'POST' ? await readJson(req, url.pathname === '/api/sync' ? MAX_SYNC_BODY_BYTES : MAX_BODY_BYTES) : {};
        const handled = await centralApi.handle(req, res, url, body);
        if (handled !== false) return;
      }
      if (req.method !== 'POST' || !url.pathname.startsWith('/api/auth/')) {
        throw new ApiProblem(404, 'not_found');
      }
      const body = await readJson(req);
      const ip = req.socket.remoteAddress ?? 'unknown';
      let result;
      switch (url.pathname) {
        case '/api/auth/send-registration-otp':
          result = await sendOtp('registration', body.phone, ip);
          break;
        case '/api/auth/verify-registration-otp':
          result = await verifyOtp('registration', body.verificationId, body.otp);
          break;
        case '/api/auth/complete-registration':
          result = await completeRegistration(body.phone, body.registrationVerificationReference, body.parent);
          break;
        case '/api/auth/send-reset-otp':
          result = await sendOtp('reset', body.phone, ip);
          break;
        case '/api/auth/verify-reset-otp':
          result = await verifyOtp('reset', body.verificationId, body.otp);
          break;
        case '/api/auth/reset-password':
          result = consumeResetProof(body.phone, body.resetVerificationReference);
          break;
        default:
          throw new ApiProblem(404, 'not_found');
      }
      sendJson(res, 200, result);
    } catch (error) {
      if (error instanceof ApiProblem) {
        return sendJson(res, error.status, {
          success: false,
          error: error.code,
          retryAfterSeconds: error.retryAfterSeconds,
        });
      }
      const status = error?.statusCode === 413 ? 413 : 400;
      sendJson(res, status, { success: false, error: status === 413 ? 'request_too_large' : 'invalid_request' });
    }
  });

  return { server, database, close: () => database.close() };
}

function sendJson(res, status, body) {
  const payload = JSON.stringify(body);
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': Buffer.byteLength(payload) });
  res.end(payload);
}

async function readJson(req, maxBytes = MAX_BODY_BYTES) {
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > maxBytes) {
      const error = new Error('too large');
      error.statusCode = 413;
      throw error;
    }
    chunks.push(chunk);
  }
  try {
    const value = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('invalid body');
    return value;
  } catch {
    throw new ApiProblem(400, 'invalid_request');
  }
}

async function loadOrCreateRegistrySecret(path) {
  await mkdir(dirname(path), { recursive: true });
  try {
    return await readFile(path);
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
  }
  const secret = randomBytes(32);
  try {
    await writeFile(path, secret, { flag: 'wx', mode: 0o600 });
    return secret;
  } catch (error) {
    if (error.code !== 'EEXIST') throw error;
    return readFile(path);
  }
}

async function start() {
  const root = dirname(fileURLToPath(import.meta.url));
  const dataDirectory = resolve(process.env.OTP_DATA_DIR || resolve(root, 'data'));
  const databasePath = resolve(dataDirectory, 'phone-registry.sqlite');
  const registrySecretPath = resolve(dataDirectory, 'phone-registry.key');
  const registrySecret = await loadOrCreateRegistrySecret(registrySecretPath);
  const database = new DatabaseSync(databasePath);
  let centralApi;
  let postgresPool;
  if (process.env.DATABASE_URL) {
    postgresPool = new pg.Pool({ connectionString: process.env.DATABASE_URL, max: 8, connectionTimeoutMillis: 5000, idleTimeoutMillis: 30000 });
    centralApi = new CentralApi({
      pool: postgresPool,
      adminEmail: process.env.ADMIN_EMAIL,
      adminPasswordHash: process.env.ADMIN_PASSWORD_HASH,
    });
    await centralApi.initialize();
  }
  const service = createOtpServer({
    config: {
      customerId: process.env.MESSAGECENTRAL_CUSTOMER_ID,
      authToken: process.env.MESSAGECENTRAL_AUTH_TOKEN,
      baseUrl: process.env.MESSAGECENTRAL_BASE_URL || DEFAULT_PROVIDER_URL,
    },
    registrySecret,
    database,
    centralApi,
  });
  const host = process.env.PORT ? '0.0.0.0' : (process.env.OTP_HOST || '127.0.0.1');
  const port = Number(process.env.PORT || process.env.OTP_PORT || 8081);
  service.server.listen(port, host, () => {
    // Deliberately avoid logging request contents, credentials, numbers, or OTPs.
    process.stdout.write(`LittleSteps OTP service listening on ${host}:${port}\n`);
  });
  const stop = () => {
    service.server.close();
    postgresPool?.end();
  };
  process.once('SIGINT', stop);
  process.once('SIGTERM', stop);
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  start().catch((error) => {
    const name = error instanceof Error ? error.name : 'UnknownError';
    const message = error instanceof Error ? error.message : String(error);

    process.stderr.write(
      `LittleSteps OTP service could not start: ${name}: ${message}\n`
    );

    if (error instanceof AggregateError && Array.isArray(error.errors)) {
      for (const [index, child] of error.errors.entries()) {
        const childName = child instanceof Error ? child.name : 'UnknownError';
        const childMessage = child instanceof Error ? child.message : String(child);
        process.stderr.write(
          `Startup sub-error ${index + 1}: ${childName}: ${childMessage}\n`
        );
      }
    }

    process.exitCode = 1;
  });
}