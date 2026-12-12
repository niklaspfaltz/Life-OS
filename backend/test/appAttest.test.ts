import { createHash, createPrivateKey, createPublicKey, X509Certificate } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { afterEach, describe, expect, it } from 'vitest';
import { AppAttestError, verifyAttestation } from '../src/attest/appAttest.js';
import { APPLE_APP_ATTESTATION_ROOT_CA, APPLE_APP_ATTESTATION_ROOT_SHA256 } from '../src/attest/appleRoot.js';
import { CborError, decodeCbor, encodeCbor } from '../src/attest/cbor.js';
import { appAttestNonce, certificateExtension, encodeOid } from '../src/attest/der.js';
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

  async function start(mode: AppAttestConfig['mode'] | 'off') {
    server = await startServer({
      apple: async (token) => ({ sub: `apple-${token.slice(0, 20)}` }),
      appAttest: mode === 'off' ? null : { mode, appId: fixture.appId, allowDevelopment: true, rootPem: fixture.rootPem },
    });
    return server;
  }

  /** The fixture was attested over a fixed challenge; register it as if the server had issued it. */
  async function seedChallenge(s: TestServer, attested: Attested) {
    const hash = createHash('sha256').update(attested.challenge).digest('hex');
    await s.db.run('INSERT INTO attest_challenges (challenge_hash, expires_at) VALUES (?, ?)', [hash, s.clock.now + 60_000]);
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

  it('offers no challenge when off, and sessions stay unattested', async () => {
    const s = await start('off');
    expect((await json(`${s.url}/v1/auth/attest-challenge`, { method: 'POST' })).status).toBe(404);
    const login = await signIn(s, fixture.development);
    expect(login.status).toBe(200);
    expect(login.body.attested).toBe(false);
  });

  it('issues one-time challenges', async () => {
    const s = await start('optional');
    const res = await json(`${s.url}/v1/auth/attest-challenge`, { method: 'POST' });
    expect(res.status).toBe(200);
    expect(res.body.challenge).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(Date.parse(res.body.expiresAt)).toBeGreaterThan(s.clock.now);
  });

  it('binds an attested key to the session and removes it on sign-out', async () => {
    const s = await start('required');
    expect((await signIn(s)).body.error).toBe('attestation_required');
    // A challenge the server never issued is refused.
    expect((await signIn(s, fixture.development)).status).toBe(403);

    await seedChallenge(s, fixture.development);
    const login = await signIn(s, fixture.development);
    expect(login.status).toBe(200);
    expect(login.body.attested).toBe(true);
    const token = login.body.token as string;
    expect((await s.store.session(token))?.attestKeyId).toBe(fixture.development.keyId);

    // The challenge is spent.
    expect((await signIn(s, fixture.development)).status).toBe(403);

    expect((await json(`${s.url}/v1/bridge/permissions`, { token })).status).toBe(200);
    expect((await json(`${s.url}/v1/auth/logout`, { method: 'POST', token })).status).toBe(204);
    expect(await s.db.one('SELECT COUNT(*) AS n FROM attest_keys')).toEqual({ n: 0 });
  });

  it('accepts unattested sign-ins in optional mode and ignores invalid attestations', async () => {
    const s = await start('optional');
    const plain = await signIn(s);
    expect(plain.body.attested).toBe(false);
    const invalid = await signIn(s, fixture.development); // challenge never issued
    expect(invalid.status).toBe(200);
    expect(invalid.body.attested).toBe(false);

    await seedChallenge(s, fixture.production);
    const attested = await signIn(s, fixture.production);
    expect(attested.body.attested).toBe(true);
  });

  it('deletes keys with the account', async () => {
    const s = await start('required');
    await seedChallenge(s, fixture.development);
    const login = await signIn(s, fixture.development);
    expect((await json(`${s.url}/v1/account`, { method: 'DELETE', token: login.body.token })).status).toBe(204);
    expect(await s.db.one('SELECT COUNT(*) AS n FROM attest_keys')).toEqual({ n: 0 });
  });
});
