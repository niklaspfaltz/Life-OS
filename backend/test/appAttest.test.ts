import { createHash, createPrivateKey, createPublicKey, sign, X509Certificate } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { afterEach, describe, expect, it } from 'vitest';
import { AppAttestError, verifyAssertion, verifyAttestation } from '../src/attest/appAttest.js';
import { APPLE_APP_ATTESTATION_ROOT_CA, APPLE_APP_ATTESTATION_ROOT_SHA256 } from '../src/attest/appleRoot.js';
import { CborError, decodeCbor, encodeCbor } from '../src/attest/cbor.js';
import { appAttestNonce, certificateExtension, encodeOid } from '../src/attest/der.js';
import { assertionClientData } from '../src/attest/guard.js';
import type { AssistantModel } from '../src/assistant/service.js';
import type { AppAttestConfig } from '../src/attest/service.js';
import { loadConfig } from '../src/config.js';
import { json, startServer, TEST_KEY, type TestServer } from './helpers.js';

interface Attested {
  keyId: string;
  challenge: string;
  attestationObject: string;
  privateKeyPem: string;
}

const fixture = JSON.parse(readFileSync(new URL('./fixtures/app-attest.json', import.meta.url), 'utf8')) as {
  appId: string;
  validAt: string;
  rootPem: string;
  development: Attested;
  production: Attested;
};

const root = new X509Certificate(fixture.rootPem);
const now = Date.parse(fixture.validAt);
const sha256 = (...parts: Buffer[]) => parts.reduce((h, p) => h.update(p), createHash('sha256')).digest();

function check(attested: Attested, overrides: Partial<{ challenge: Buffer; keyId: string; attestationObject: Buffer }> = {}) {
  return {
    attestationObject: overrides.attestationObject ?? Buffer.from(attested.attestationObject, 'base64'),
    challenge: overrides.challenge ?? Buffer.from(attested.challenge, 'base64url'),
    keyId: overrides.keyId ?? attested.keyId,
  };
}

const policy = (overrides: Partial<{ appId: string; allowDevelopment: boolean; root: X509Certificate; now: number }> = {}) => ({
  appId: fixture.appId, allowDevelopment: true, root, now, ...overrides,
});

/** An assertion as `DCAppAttestService.generateAssertion` builds it. */
function assertion(attested: Attested, clientData: Buffer, counter: number, appId = fixture.appId): Buffer {
  const counterBytes = Buffer.alloc(4);
  counterBytes.writeUInt32BE(counter);
  const authenticatorData = Buffer.concat([sha256(Buffer.from(appId)), Buffer.from([0x40]), counterBytes]);
  const nonce = sha256(authenticatorData, sha256(clientData));
  const signature = sign('sha256', nonce, createPrivateKey(attested.privateKeyPem));
  return encodeCbor(new Map<string, Buffer>([['signature', signature], ['authenticatorData', authenticatorData]]));
}

describe('App Attest verification', () => {
  it('accepts a development attestation and returns the credential key', () => {
    const result = verifyAttestation(check(fixture.development), policy());
    expect(result.environment).toBe('development');
    expect(result.receipt.toString()).toBe('test receipt');
    const expected = createPublicKey(createPrivateKey(fixture.development.privateKeyPem)).export({ format: 'pem', type: 'spki' });
    expect(result.publicKeyPem).toBe(expected);
  });

  it('accepts a production attestation', () => {
    expect(verifyAttestation(check(fixture.production), policy({ allowDevelopment: false })).environment).toBe('production');
  });

  it('refuses development attestations unless allowed', () => {
    expect(() => verifyAttestation(check(fixture.development), policy({ allowDevelopment: false }))).toThrow(/Development/);
  });

  it('refuses a different challenge, app, key or root', () => {
    expect(() => verifyAttestation(check(fixture.development, { challenge: Buffer.alloc(32, 1) }), policy())).toThrow(/Nonce/);
    expect(() => verifyAttestation(check(fixture.development), policy({ appId: 'ABCDE12345.other.app' }))).toThrow(/different app/);
    expect(() => verifyAttestation(check(fixture.development, { keyId: fixture.production.keyId }), policy())).toThrow(/Key identifier/);
    const apple = new X509Certificate(APPLE_APP_ATTESTATION_ROOT_CA);
    expect(() => verifyAttestation(check(fixture.development), policy({ root: apple }))).toThrow(/root/);
  });

  it('refuses certificates outside their validity period', () => {
    expect(() => verifyAttestation(check(fixture.development), policy({ now: Date.parse('2090-01-01') }))).toThrow(/not valid now/);
  });

  it('refuses tampered or malformed objects with AppAttestError', () => {
    const object = Buffer.from(fixture.development.attestationObject, 'base64');
    const tampered = Buffer.from(object);
    tampered[tampered.length - 40]! ^= 0xff; // inside authData
    expect(() => verifyAttestation(check(fixture.development, { attestationObject: tampered }), policy())).toThrow(AppAttestError);
    expect(() => verifyAttestation(check(fixture.development, { attestationObject: object.subarray(0, 50) }), policy())).toThrow(AppAttestError);
    expect(() => verifyAttestation(check(fixture.development, { keyId: 'short' }), policy())).toThrow(AppAttestError);
    const wrongFormat = encodeCbor(new Map([['fmt', 'packed']]));
    expect(() => verifyAttestation(check(fixture.development, { attestationObject: wrongFormat }), policy())).toThrow(/format/);
  });

  it('checks assertions: signature, client data, app and an increasing counter', () => {
    const publicKeyPem = verifyAttestation(check(fixture.development), policy()).publicKeyPem;
    const data = Buffer.from('POST /v1/assistant/conversations\n');
    const base = { clientData: data, publicKeyPem, appId: fixture.appId, previousCounter: 0 };
    expect(verifyAssertion({ ...base, assertion: assertion(fixture.development, data, 1) })).toBe(1);
    expect(() => verifyAssertion({ ...base, previousCounter: 1, assertion: assertion(fixture.development, data, 1) })).toThrow(/counter/);
    expect(() => verifyAssertion({ ...base, assertion: assertion(fixture.development, Buffer.from('other'), 2) })).toThrow(/signature/);
    expect(() => verifyAssertion({ ...base, assertion: assertion(fixture.production, data, 2) })).toThrow(/signature/);
    expect(() => verifyAssertion({ ...base, assertion: assertion(fixture.development, data, 2, 'X.other') })).toThrow(/different app/);
    expect(() => verifyAssertion({ ...base, assertion: Buffer.from([0xa0]) })).toThrow(AppAttestError);
  });

  it('bundles Apple’s App Attestation root CA', () => {
    const apple = new X509Certificate(APPLE_APP_ATTESTATION_ROOT_CA);
    expect(apple.fingerprint256).toBe(APPLE_APP_ATTESTATION_ROOT_SHA256);
    expect(apple.subject).toContain('CN=Apple App Attestation Root CA');
    expect(apple.ca).toBe(true);
    expect(apple.verify(apple.publicKey)).toBe(true);
  });

  it('decodes CBOR and DER safely', () => {
    const value = new Map<unknown, unknown>([['a', [1, -2, Buffer.from([1, 2]), 'text', true, null]], [3, new Map()]]);
    expect(decodeCbor(encodeCbor(value))).toEqual(value);
    expect(() => decodeCbor(Buffer.from([0x5a, 0, 0, 0, 9, 1]))).toThrow(CborError); // truncated
    expect(() => decodeCbor(Buffer.from([0x01, 0x02]))).toThrow(CborError); // trailing
    expect(() => decodeCbor(Buffer.from([0x9f]))).toThrow(CborError); // indefinite length
    expect(encodeOid('1.2.840.113635.100.8.2').toString('hex')).toBe('2a864886f763640802');
    const leaf = (decodeCbor(Buffer.from(fixture.development.attestationObject, 'base64')) as Map<string, any>).get('attStmt').get('x5c')[0];
    expect(appAttestNonce(certificateExtension(leaf, '1.2.840.113635.100.8.2')!)).toHaveLength(32);
    expect(certificateExtension(leaf, '1.2.3.4')).toBeNull();
  });
});

describe('App Attest configuration', () => {
  const base = { PUBLIC_BASE_URL: 'http://localhost:8787', DATA_ENCRYPTION_KEY: TEST_KEY, APPLE_BUNDLE_ID: 'app.standard' };

  it('is off by default and needs the app identity when on', () => {
    expect(loadConfig(base).appAttest).toBeNull();
    expect(() => loadConfig({ ...base, APP_ATTEST: 'required' })).toThrow(/APPLE_TEAM_ID/);
    const config = loadConfig({ ...base, APP_ATTEST: 'required', APPLE_TEAM_ID: 'ABCDE12345' });
    expect(config.appAttest).toMatchObject({ mode: 'required', appId: 'ABCDE12345.app.standard', allowDevelopment: false });
    expect(config.appAttest!.rootPem).toBe(APPLE_APP_ATTESTATION_ROOT_CA);
    expect(() => loadConfig({ ...base, APP_ATTEST: 'optional', APPLE_TEAM_ID: 'ABCDE12345', APP_ATTEST_ROOT_CA: 'nope' })).toThrow(/ROOT_CA/);
    const escaped = fixture.rootPem.trim().replace(/\n/g, '\\n');
    const custom = loadConfig({ ...base, APP_ATTEST: 'optional', APPLE_TEAM_ID: 'ABCDE12345', APP_ATTEST_ROOT_CA: escaped });
    expect(custom.appAttest!.rootPem).toBe(fixture.rootPem.trim());
    const encoded = Buffer.from(fixture.rootPem).toString('base64');
    expect(loadConfig({ ...base, APP_ATTEST: 'optional', APPLE_TEAM_ID: 'ABCDE12345', APP_ATTEST_ROOT_CA: encoded }).appAttest!.rootPem)
      .toBe(fixture.rootPem.trim());
  });
});

describe('App Attest in the app API', () => {
  let server: TestServer | null = null;
  afterEach(async () => {
    await server?.close();
    server = null;
  });

  const fakeModel: AssistantModel = { send: async () => { throw new Error('not called'); } };

  async function start(mode: AppAttestConfig['mode'] | 'off') {
    server = await startServer({
      model: fakeModel,
      apple: async (token) => ({ sub: `apple-${token.slice(0, 20)}` }),
      appAttest: mode === 'off' ? null : { mode, appId: fixture.appId, allowDevelopment: true, rootPem: fixture.rootPem },
    });
    return server;
  }

  /** The fixture was attested over a fixed challenge; register it as if the server had issued it. */
  function seedChallenge(s: TestServer, attested: Attested) {
    const hash = createHash('sha256').update(attested.challenge).digest('hex');
    s.db.prepare('INSERT INTO attest_challenges (challenge_hash, expires_at) VALUES (?, ?)').run(hash, s.clock.now + 60_000);
  }

  const identityToken = 'identity-token-of-test-user-0001';
  const signIn = (s: TestServer, attestation?: Attested) =>
    json(`${s.url}/v1/auth/apple`, {
      method: 'POST',
      body: JSON.stringify({
        identityToken,
        ...(attestation
          ? { attestation: { keyId: attestation.keyId, attestationObject: attestation.attestationObject, challenge: attestation.challenge } }
          : {}),
      }),
    });

  const createConversation = (s: TestServer, token: string, assertionHeader?: string) =>
    json(`${s.url}/v1/assistant/conversations`, {
      method: 'POST', token, ...(assertionHeader ? { headers: { 'x-standard-assertion': assertionHeader } } : {}),
    });

  it('offers no challenge when off, and sessions stay unattested', async () => {
    const s = await start('off');
    expect((await json(`${s.url}/v1/auth/attest-challenge`, { method: 'POST' })).status).toBe(404);
    const login = await signIn(s, fixture.development);
    expect(login.status).toBe(200);
    expect(login.body.attested).toBe(false);
    expect((await createConversation(s, login.body.token)).status).toBe(201);
  });

  it('issues one-time challenges', async () => {
    const s = await start('optional');
    const res = await json(`${s.url}/v1/auth/attest-challenge`, { method: 'POST' });
    expect(res.status).toBe(200);
    expect(res.body.challenge).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(Date.parse(res.body.expiresAt)).toBeGreaterThan(s.clock.now);
  });

  it('binds an attested key to the session and requires increasing assertions', async () => {
    const s = await start('required');
    expect((await signIn(s)).body.error).toBe('attestation_required');
    // A challenge the server never issued is refused.
    expect((await signIn(s, fixture.development)).status).toBe(403);

    seedChallenge(s, fixture.development);
    const login = await signIn(s, fixture.development);
    expect(login.status).toBe(200);
    expect(login.body.attested).toBe(true);
    const token = login.body.token as string;

    // The challenge is spent.
    expect((await signIn(s, fixture.development)).status).toBe(403);

    expect((await createConversation(s, token)).body.error).toBe('assertion_invalid');
    const data = assertionClientData('POST', '/v1/assistant/conversations', undefined);
    const first = assertion(fixture.development, data, 1).toString('base64');
    expect((await createConversation(s, token, first)).status).toBe(201);
    // Replay of the same assertion, or one for another request, is refused.
    expect((await createConversation(s, token, first)).status).toBe(403);
    const other = assertion(fixture.development, assertionClientData('POST', '/v1/assistant/conversations/x/turns', undefined), 2);
    expect((await createConversation(s, token, other.toString('base64'))).status).toBe(403);
    expect((await createConversation(s, token, assertion(fixture.development, data, 3).toString('base64'))).status).toBe(201);

    // Turns are covered including their exact body.
    const conversation = await createConversation(s, token, assertion(fixture.development, data, 4).toString('base64'));
    const path = `/v1/assistant/conversations/${conversation.body.id}/turns`;
    const body = JSON.stringify({ kind: 'toolResults', results: [{ toolUseId: 'toolu_1', content: 'x' }] });
    const forOtherBody = assertion(fixture.development, assertionClientData('POST', path, Buffer.from(`${body} `)), 5);
    const turn = await json(`${s.url}${path}`, { method: 'POST', token, body, headers: { 'x-standard-assertion': forOtherBody.toString('base64') } });
    expect(turn.body.error).toBe('assertion_invalid');
    const matching = assertion(fixture.development, assertionClientData('POST', path, Buffer.from(body)), 6);
    const accepted = await json(`${s.url}${path}`, { method: 'POST', token, body, headers: { 'x-standard-assertion': matching.toString('base64') } });
    expect(accepted.body.error).not.toBe('assertion_invalid');

    // Reads are not gated; signing out removes the key.
    expect((await json(`${s.url}/v1/assistant/status`, { token })).status).toBe(200);
    expect((await json(`${s.url}/v1/auth/logout`, { method: 'POST', token })).status).toBe(204);
    expect(s.db.prepare('SELECT COUNT(*) AS n FROM attest_keys').get()).toEqual({ n: 0 });
  });

  it('accepts unattested sign-ins in optional mode and ignores invalid attestations', async () => {
    const s = await start('optional');
    const plain = await signIn(s);
    expect(plain.body.attested).toBe(false);
    expect((await createConversation(s, plain.body.token)).status).toBe(201);
    const invalid = await signIn(s, fixture.development); // challenge never issued
    expect(invalid.status).toBe(200);
    expect(invalid.body.attested).toBe(false);

    seedChallenge(s, fixture.production);
    const attested = await signIn(s, fixture.production);
    expect(attested.body.attested).toBe(true);
    // Once a session has a key, its requests must be asserted even in optional mode.
    expect((await createConversation(s, attested.body.token)).status).toBe(403);
  });

  it('deletes keys with the account', async () => {
    const s = await start('required');
    seedChallenge(s, fixture.development);
    const login = await signIn(s, fixture.development);
    expect((await json(`${s.url}/v1/account`, { method: 'DELETE', token: login.body.token })).status).toBe(204);
    expect(s.db.prepare('SELECT COUNT(*) AS n FROM attest_keys').get()).toEqual({ n: 0 });
  });
});
