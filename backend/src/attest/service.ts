import { createHash, randomBytes, X509Certificate } from 'node:crypto';
import type { DB } from '../db.js';
import { AppAttestError, verifyAssertion, verifyAttestation } from './appAttest.js';

/**
 * App Attest for the STANDARD app (optional, see backend/README.md).
 *
 * - Sign-in: the app attests a fresh device key over a one-time server challenge; the server
 *   verifies it against Apple's root and binds the key to the new session.
 * - Assistant requests (the ones that spend Anthropic credits) from an attested session carry
 *   an assertion over the request; its counter must increase, so a captured request cannot be
 *   replayed.
 * - Mode "required" refuses sign-ins without a valid attestation and assistant requests from
 *   sessions without a key. Simulators cannot attest, so development servers use "optional".
 */

export type AppAttestMode = 'off' | 'optional' | 'required';

export interface AppAttestConfig {
  mode: Exclude<AppAttestMode, 'off'>;
  /** `<Team ID>.<bundle identifier>` */
  appId: string;
  allowDevelopment: boolean;
  rootPem: string;
}

export interface AttestationBody {
  keyId: string;
  /** base64 */
  attestationObject: string;
  /** base64url, as issued by `issueChallenge` */
  challenge: string;
}

const CHALLENGE_TTL_MS = 5 * 60 * 1000;

const hash = (value: string) => createHash('sha256').update(value).digest('hex');

export class AppAttestService {
  private readonly root: X509Certificate | null;

  constructor(
    private readonly db: DB,
    private readonly config: AppAttestConfig | null,
    private readonly now: () => number = Date.now,
  ) {
    this.root = config ? new X509Certificate(config.rootPem) : null;
  }

  get mode(): AppAttestMode {
    return this.config?.mode ?? 'off';
  }

  issueChallenge(): { challenge: string; expiresAt: number } {
    const now = this.now();
    this.db.prepare('DELETE FROM attest_challenges WHERE expires_at <= ?').run(now);
    const challenge = randomBytes(32).toString('base64url');
    const expiresAt = now + CHALLENGE_TTL_MS;
    this.db.prepare('INSERT INTO attest_challenges (challenge_hash, expires_at) VALUES (?, ?)').run(hash(challenge), expiresAt);
    return { challenge, expiresAt };
  }

  /** Verifies the attestation and stores the key for `userId`. Each challenge works once. */
  registerKey(userId: string, body: AttestationBody): string {
    if (!this.config || !this.root) throw new AppAttestError('App Attest is off');
    const consumed = this.db
      .prepare('DELETE FROM attest_challenges WHERE challenge_hash = ? AND expires_at > ?')
      .run(hash(body.challenge), this.now());
    if (Number(consumed.changes) !== 1) throw new AppAttestError('Unknown or expired challenge');
    const key = verifyAttestation(
      {
        attestationObject: Buffer.from(body.attestationObject, 'base64'),
        challenge: Buffer.from(body.challenge, 'base64url'),
        keyId: body.keyId,
      },
      { appId: this.config.appId, allowDevelopment: this.config.allowDevelopment, root: this.root, now: this.now() },
    );
    const keyId = Buffer.from(body.keyId, 'base64').toString('base64');
    const existing = this.db.prepare('SELECT user_id FROM attest_keys WHERE key_id = ?').get(keyId) as { user_id: string } | undefined;
    if (existing) throw new AppAttestError('This key is already registered');
    this.db
      .prepare('INSERT INTO attest_keys (key_id, user_id, public_key, counter, environment, created_at) VALUES (?, ?, ?, 0, ?, ?)')
      .run(keyId, userId, key.publicKeyPem, key.environment, this.now());
    return keyId;
  }

  /** Checks an assertion over `clientData` and advances the key's counter. */
  checkAssertion(userId: string, keyId: string, assertion: string, clientData: Buffer): void {
    if (!this.config) throw new AppAttestError('App Attest is off');
    const row = this.db.prepare('SELECT user_id, public_key, counter FROM attest_keys WHERE key_id = ?').get(keyId) as
      | { user_id: string; public_key: string; counter: number }
      | undefined;
    if (!row || row.user_id !== userId) throw new AppAttestError('Unknown key');
    const counter = verifyAssertion({
      assertion: Buffer.from(assertion, 'base64'),
      clientData,
      publicKeyPem: row.public_key,
      appId: this.config.appId,
      previousCounter: row.counter,
    });
    // Compare-and-set: of two requests racing with the same counter, only one wins.
    const updated = this.db
      .prepare('UPDATE attest_keys SET counter = ?, last_used_at = ? WHERE key_id = ? AND counter < ?')
      .run(counter, this.now(), keyId, counter);
    if (Number(updated.changes) !== 1) throw new AppAttestError('Assertion counter did not increase');
  }

  removeKey(keyId: string): void {
    this.db.prepare('DELETE FROM attest_keys WHERE key_id = ?').run(keyId);
  }
}
