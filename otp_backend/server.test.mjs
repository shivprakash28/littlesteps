import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { DatabaseSync } from 'node:sqlite';
import { ApiProblem, createMessageCentralClient, createOtpServer, normalizeIndianPhone } from './server.mjs';

async function fixture({ now = () => Date.now(), providerOverrides = {}, config = {}, providerEnabled = true, centralApi } = {}) {
  const calls = { sends: [], sendOperations: [], verifications: [] };
  const provider = {
    async sendOtp(phone, options = {}) {
      calls.sends.push(phone);
      calls.sendOperations.push(options.operation ?? 'registration-send');
      return { verificationId: `provider-${calls.sends.length}`, expiresInSeconds: 300 };
    },
    async verifyOtp(verificationId, otp) {
      calls.verifications.push({ verificationId, otp });
      return otp === '123456' ? { valid: true } : { valid: false, reason: 'invalid_otp' };
    },
    ...providerOverrides,
  };
  const service = createOtpServer({
    config: { customerId: 'customer-test', authToken: 'test-token', ...config },
    provider: providerEnabled ? provider : undefined,
    now,
    registrySecret: Buffer.alloc(32, 7),
    database: new DatabaseSync(':memory:'),
    centralApi,
  });
  service.server.listen(0, '127.0.0.1');
  await once(service.server, 'listening');
  const address = service.server.address();
  const baseUrl = `http://127.0.0.1:${address.port}`;
  async function post(path, body) {
    const response = await fetch(`${baseUrl}${path}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });
    return { status: response.status, body: await response.json() };
  }
  return {
    calls,
    post,
    service,
    async close() {
      service.server.close();
      await once(service.server, 'close');
      service.close();
    },
  };
}

test('verified registration creates one central parent without sending credentials and returns a device token', async () => {
  const created = [];
  const app = await fixture({ centralApi: { async registerParent(parent) { created.push(parent); return { accessToken: 'parent-session-test' }; } } });
  try {
    const sent = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
    const verified = await app.post('/api/auth/verify-registration-otp', { verificationId: sent.body.verificationId, otp: '123456' });
    const completed = await app.post('/api/auth/complete-registration', {
      phone: '9876543210', registrationVerificationReference: verified.body.registrationVerificationReference,
      parent: { id: 'parent-uuid-test', name: 'Parent', email: 'parent@example.test' },
    });
    assert.equal(completed.status, 200);
    assert.equal(completed.body.accessToken, 'parent-session-test');
    assert.equal(created.length, 1);
    assert.equal(created[0].phone, '+919876543210');
    assert.equal(created[0].id, 'parent-uuid-test');
    assert.equal(Object.keys(created[0]).some((key) => /password|hash|otp|pin/i.test(key)), false);
  } finally { await app.close(); }
});

test('Indian phone numbers normalize to one ten-digit representation', () => {
  assert.equal(normalizeIndianPhone('9876543210'), '9876543210');
  assert.equal(normalizeIndianPhone('+91 98765-43210'), '9876543210');
  assert.equal(normalizeIndianPhone('09876543210'), '9876543210');
  assert.equal(normalizeIndianPhone('1234567890'), null);
  assert.equal(normalizeIndianPhone('987654321'), null);
});

test('VerifyNow calls use the official paths and keep the auth token in a server header', async () => {
  const requests = [];
  const client = createMessageCentralClient({
    customerId: 'customer-private',
    authToken: 'rotated-token-private',
    fetchImpl: async (url, init) => {
      requests.push({ url: new URL(url), init });
      return new Response(JSON.stringify({ responseCode: 200, data: { verificationId: 'provider-id' } }), { status: 200 });
    },
  });
  const result = await client.sendOtp('9876543210');
  assert.equal(result.verificationId, 'provider-id');
  assert.equal(requests[0].url.origin, 'https://cpaas.messagecentral.com');
  assert.equal(requests[0].url.pathname, '/verification/v3/send');
  assert.equal(requests[0].url.searchParams.get('customerId'), 'customer-private');
  assert.equal(requests[0].url.searchParams.get('countryCode'), '91');
  assert.equal(requests[0].url.searchParams.get('otpLength'), '6');
  assert.equal(requests[0].init.headers.authToken, 'rotated-token-private');

  requests.length = 0;
  const validating = createMessageCentralClient({
    customerId: 'customer-private',
    authToken: 'rotated-token-private',
    logger() {},
    fetchImpl: async (url, init) => {
      requests.push({ url: new URL(url), init });
      return new Response(JSON.stringify({ responseCode: 200, data: { verificationStatus: 'VERIFICATION_COMPLETED' } }), { status: 200 });
    },
  });
  assert.deepEqual(await validating.verifyOtp('provider-id', '123456'), { valid: true });
  assert.equal(requests[0].url.pathname, '/verification/v3/validateOtp');
  assert.equal(requests[0].url.searchParams.get('code'), '123456');
  assert.equal(requests[0].init.headers.authToken, 'rotated-token-private');
});

test('forgot-password send uses registration provider request contract and logs only safe metadata', async () => {
  const requests = [];
  const diagnostics = [];
  const authToken = 'test-auth-token-private';
  const customerId = 'test-customer-id-private';
  const providerVerificationId = 'test-provider-verification-id-private';
  const phone = '9876543210';
  const client = createMessageCentralClient({
    customerId,
    authToken,
    sendLogger: (event) => diagnostics.push(event),
    fetchImpl: async (url, init) => {
      requests.push({ url: new URL(url), init });
      return new Response(JSON.stringify({
        responseCode: 200,
        message: 'SUCCESS',
        data: { responseCode: '200', verificationId: providerVerificationId, timeout: '60' },
      }), { status: 200 });
    },
  });

  const registrationResult = await client.sendOtp(phone);
  const resetResult = await client.sendOtp(phone, { operation: 'forgot-password-send' });
  assert.equal(registrationResult.verificationId, providerVerificationId);
  assert.equal(resetResult.verificationId, providerVerificationId);
  assert.equal(requests.length, 2);
  assert.deepEqual(requests[0].url, requests[1].url);
  assert.equal(requests[0].url.origin, 'https://cpaas.messagecentral.com');
  assert.equal(requests[0].url.pathname, '/verification/v3/send');
  assert.equal(requests[0].url.searchParams.get('customerId'), customerId);
  assert.equal(requests[0].url.searchParams.get('countryCode'), '91');
  assert.equal(requests[0].url.searchParams.get('flowType'), 'SMS');
  assert.equal(requests[0].url.searchParams.get('mobileNumber'), phone);
  assert.equal(requests[0].url.searchParams.get('otpLength'), '6');
  assert.equal(requests[0].init.method, 'POST');
  assert.equal(requests[0].init.headers.authToken, authToken);
  assert.equal(requests[1].init.headers.authToken, requests[0].init.headers.authToken);
  assert.deepEqual(diagnostics, [{
    operation: 'forgot-password-send',
    httpStatus: 200,
    providerResponseCode: 200,
    providerMessage: 'SUCCESS',
    hasVerificationId: true,
    phoneSuffix: '3210',
    outcome: 'accepted',
  }]);
  const logged = JSON.stringify(diagnostics);
  for (const secret of [authToken, customerId, phone, providerVerificationId]) {
    assert.equal(logged.includes(secret), false);
  }
});

test('forgot-password send does not accept a response without provider responseCode 200', async () => {
  const diagnostics = [];
  const client = createMessageCentralClient({
    customerId: 'customer-test',
    authToken: 'token-test',
    sendLogger: (event) => diagnostics.push(event),
    fetchImpl: async () => new Response(JSON.stringify({ data: { verificationId: 'provider-id' } }), { status: 200 }),
  });
  await assert.rejects(
    client.sendOtp('9876543210', { operation: 'forgot-password-send' }),
    (error) => error instanceof ApiProblem && error.code === 'otp_provider_unavailable',
  );
  assert.equal(diagnostics[0].providerResponseCode, null);
  assert.equal(diagnostics[0].hasVerificationId, true);
  assert.equal(diagnostics[0].outcome, 'rejected');
});

test('VerifyNow validation maps wrong, expired, and limited codes to safe results', async () => {
  for (const [code, reason] of [[702, 'invalid_otp'], [705, 'otp_expired'], [800, 'otp_attempts_exhausted']]) {
    const client = createMessageCentralClient({
      customerId: 'customer-test',
      authToken: 'test-placeholder-only',
      logger() {},
      fetchImpl: async () => new Response(JSON.stringify({ responseCode: code }), { status: 200 }),
    });
    assert.deepEqual(await client.verifyOtp('provider-id', '000000'), { valid: false, reason });
  }
});

test('VerifyNow diagnostics include response metadata and redact OTP and credentials', async () => {
  const diagnostics = [];
  const otp = '654321';
  const authToken = 'test-auth-token-private';
  const customerId = 'test-customer-id-private';
  const providerVerificationId = 'test-provider-id-private';
  const phone = '9876543210';
  const client = createMessageCentralClient({
    customerId,
    authToken,
    logger: (event) => diagnostics.push(event),
    fetchImpl: async () => new Response(JSON.stringify({
      message: `bad code=${otp} phone=+91${phone} token=${authToken} customer=${customerId} id=${providerVerificationId}`,
    }), { status: 401 }),
  });

  await assert.rejects(
    client.verifyOtp(providerVerificationId, otp, { phone }),
    (error) => error instanceof ApiProblem && error.code === 'otp_provider_unavailable',
  );
  assert.deepEqual(diagnostics, [{
    validationUrlPath: '/verification/v3/validateOtp',
    outcome: 'rejected_or_unexpected',
    authTokenPresent: true,
    authTokenLength: authToken.length,
    hasVerificationId: true,
    httpStatus: 401,
    providerResponseCode: null,
    providerVerificationStatus: null,
    providerErrorMessage: `bad code=[redacted] phone=[redacted] token=[redacted] customer=[redacted] id=[redacted]`,
  }]);
  const serialized = JSON.stringify(diagnostics);
  for (const secret of [otp, authToken, customerId, providerVerificationId, phone]) {
    assert.equal(serialized.includes(secret), false);
  }
});

test('VerifyNow validation request uses exact V3 contract and URL-encodes parameters', async () => {
  const requests = [];
  const authToken = 'same-token-with-space ';
  const client = createMessageCentralClient({
    customerId: 'customer-unused-by-validate',
    authToken,
    baseUrl: 'https://cpaas.messagecentral.com',
    logger() {},
    fetchImpl: async (url, init) => {
      requests.push({ url: new URL(url), init });
      return new Response(JSON.stringify({ responseCode: 200, data: { verificationStatus: 'VERIFICATION_COMPLETED' } }), { status: 200 });
    },
  });
  const verificationId = 'id +/?&';
  const code = '12 +/?&';
  assert.deepEqual(await client.verifyOtp(verificationId, code), { valid: true });
  const request = requests[0];
  assert.equal(request.url.origin, 'https://cpaas.messagecentral.com');
  assert.equal(request.url.pathname, '/verification/v3/validateOtp');
  assert.equal(request.init.method, 'GET');
  assert.equal(request.init.headers.authToken, authToken);
  assert.equal(request.url.searchParams.get('verificationId'), verificationId);
  assert.equal(request.url.searchParams.get('code'), code);
  assert.match(request.url.search, /verificationId=id\+%2B%2F%3F%26/);
  assert.match(request.url.search, /code=12\+%2B%2F%3F%26/);
});

test('registration send validates the phone and hides provider verification IDs', async (t) => {
  const app = await fixture();
  t.after(app.close);
  const invalid = await app.post('/api/auth/send-registration-otp', { phone: '12345' });
  assert.equal(invalid.status, 400);
  const sent = await app.post('/api/auth/send-registration-otp', { phone: '+91 98765 43210' });
  assert.equal(sent.status, 200);
  assert.match(sent.body.verificationId, /^[A-Za-z0-9_-]{40,}$/);
  assert.equal(sent.body.resendAfterSeconds, 60);
  assert.equal(JSON.stringify(sent.body).includes('provider-'), false);
  assert.deepEqual(app.calls.sends, ['9876543210']);
});

test('registration requires verified OTP and phone-bound one-time proof', async (t) => {
  const app = await fixture();
  t.after(app.close);
  const premature = await app.post('/api/auth/complete-registration', {
    phone: '9876543210', registrationVerificationReference: 'forged',
  });
  assert.equal(premature.status, 403);
  const sent = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  const verified = await app.post('/api/auth/verify-registration-otp', {
    verificationId: sent.body.verificationId, otp: '123456',
  });
  assert.equal(verified.status, 200);
  const wrongPhone = await app.post('/api/auth/complete-registration', {
    phone: '9000000000', registrationVerificationReference: verified.body.registrationVerificationReference,
  });
  assert.equal(wrongPhone.status, 403);
  const completed = await app.post('/api/auth/complete-registration', {
    phone: '+91 98765 43210', registrationVerificationReference: verified.body.registrationVerificationReference,
  });
  assert.equal(completed.status, 200);
  assert.equal(completed.body.success, true);
});

test('already registered normalized phones are rejected before sending SMS', async (t) => {
  const app = await fixture();
  t.after(app.close);
  const sent = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  const verified = await app.post('/api/auth/verify-registration-otp', { verificationId: sent.body.verificationId, otp: '123456' });
  await app.post('/api/auth/complete-registration', { phone: '9876543210', registrationVerificationReference: verified.body.registrationVerificationReference });
  const duplicate = await app.post('/api/auth/send-registration-otp', { phone: '+91 98765 43210' });
  assert.equal(duplicate.status, 409);
  assert.equal(duplicate.body.error, 'account_exists');
  assert.equal(app.calls.sends.length, 1);
});

test('wrong OTP attempts are limited and challenge is invalidated at five', async (t) => {
  const app = await fixture();
  t.after(app.close);
  const sent = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  for (let attempt = 1; attempt <= 4; attempt += 1) {
    const result = await app.post('/api/auth/verify-registration-otp', { verificationId: sent.body.verificationId, otp: '000000' });
    assert.equal(result.status, 400);
    assert.equal(result.body.error, 'invalid_otp');
  }
  const fifth = await app.post('/api/auth/verify-registration-otp', { verificationId: sent.body.verificationId, otp: '000000' });
  assert.equal(fifth.status, 429);
  assert.equal(fifth.body.error, 'otp_attempts_exhausted');
  const reuse = await app.post('/api/auth/verify-registration-otp', { verificationId: sent.body.verificationId, otp: '123456' });
  assert.equal(reuse.status, 400);
});

test('registration and reset challenges cannot be used across flows', async (t) => {
  const app = await fixture();
  t.after(app.close);
  const sent = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  const crossFlow = await app.post('/api/auth/verify-reset-otp', { verificationId: sent.body.verificationId, otp: '123456' });
  assert.equal(crossFlow.status, 400);
});

test('verified reset proof is phone-bound and one-time', async (t) => {
  const app = await fixture();
  t.after(app.close);
  const sent = await app.post('/api/auth/send-reset-otp', { phone: '9876543210' });
  const verified = await app.post('/api/auth/verify-reset-otp', { verificationId: sent.body.verificationId, otp: '123456' });
  const reference = verified.body.resetVerificationReference;
  assert.ok(reference);
  assert.equal((await app.post('/api/auth/reset-password', { phone: '9000000000', resetVerificationReference: reference })).status, 403);
  assert.equal((await app.post('/api/auth/reset-password', { phone: '9876543210', resetVerificationReference: reference })).status, 200);
  assert.equal((await app.post('/api/auth/reset-password', { phone: '9876543210', resetVerificationReference: reference })).status, 403);
});

test('resend cooldown prevents duplicate provider sends', async (t) => {
  const app = await fixture();
  t.after(app.close);
  await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  const second = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  assert.equal(second.status, 429);
  assert.equal(second.body.error, 'otp_wait_before_resending');
  assert.equal(app.calls.sends.length, 1);
});

test('expired challenges cannot be verified', async (t) => {
  let clock = 100000;
  const app = await fixture({ now: () => clock });
  t.after(app.close);
  const sent = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  clock += 5 * 60 * 1000 + 1;
  const result = await app.post('/api/auth/verify-registration-otp', { verificationId: sent.body.verificationId, otp: '123456' });
  assert.equal(result.status, 410);
  assert.equal(result.body.error, 'otp_expired');
});

test('verification after an in-memory challenge is lost returns an explicit invalid reference', async (t) => {
  const beforeRestart = await fixture();
  const sent = await beforeRestart.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  await beforeRestart.close();

  const afterRestart = await fixture();
  t.after(afterRestart.close);
  const result = await afterRestart.post('/api/auth/verify-registration-otp', {
    verificationId: sent.body.verificationId,
    otp: '123456',
  });
  assert.equal(result.status, 400);
  assert.equal(result.body.success, false);
  assert.equal(result.body.error, 'otp_invalid_reference');
});

test('provider failure is returned as a generic message and never leaks details', async (t) => {
  const app = await fixture({ providerOverrides: { async sendOtp() { throw new Error('private provider credential data'); } } });
  t.after(app.close);
  const result = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  assert.equal(result.status, 503);
  assert.equal(result.body.error, 'otp_provider_unavailable');
  assert.equal(JSON.stringify(result.body).includes('private provider'), false);
});

test('unconfigured provider returns a safe service error', async (t) => {
  const app = await fixture({ providerEnabled: false, config: { customerId: '', authToken: '' } });
  t.after(app.close);
  const result = await app.post('/api/auth/send-registration-otp', { phone: '9876543210' });
  assert.equal(result.status, 503);
  assert.equal(result.body.error, 'otp_service_not_configured');
});

test('health response exposes readiness only, not configured values', async (t) => {
  const app = await fixture({ config: { customerId: 'customer-private', authToken: 'token-private' } });
  t.after(app.close);
  const response = await fetch(`${app.service.server.address().address === '::' ? 'http://127.0.0.1' : 'http://127.0.0.1'}:${app.service.server.address().port}/health`);
  const body = await response.json();
  assert.deepEqual(body, { status: 'ok', providerConfigured: true });
});

test('reset send does not disclose account-existence details', async (t) => {
  const app = await fixture();
  t.after(app.close);
  const result = await app.post('/api/auth/send-reset-otp', { phone: '9876543210' });
  assert.equal(result.status, 200);
  assert.deepEqual(Object.keys(result.body).sort(), ['resendAfterSeconds', 'success', 'verificationId']);
  assert.deepEqual(app.calls.sendOperations, ['forgot-password-send']);
});
