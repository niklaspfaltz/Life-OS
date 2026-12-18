import { createHash, randomBytes, X509Certificate } from 'node:crypto';
import type { DB } from '../db.js';
import { AppAttestError, verifyAttestation } from './appAttest.js';

/**
 * App Attest for the STANDARD app (optional, see backend/README.md).
 *
 * - Sign-in: the app attests a fresh device key over a one-time server challenge; the server
 *   verifies it against Apple's root and binds the key to the new session.
 * - Mode "required" refuses sign-ins without a valid attestation, so only the genuine app can
 *   open a session. Simulators cannot attest, so development servers use "optional".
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

  async issueChallenge(): Promise<{ challenge: string; expiresAt: number }> {
    const now = this.now();
    await this.db.run('DELETE FROM attest_challenges WHERE expires_at <= ?', [now]);
    const challenge = randomBytes(32).toString('base64url');
    const expiresAt = now + CHALLENGE_TTL_MS;
    await this.db.run('INSERT INTO attest_challenges (challenge_hash, expires_at) VALUES (?, ?)', [hash(challenge), expiresAt]);
    return { challenge, expiresAt };
  }

  /** Verifies the attestation and stores the key for `userId`. Each challenge works once. */
  async registerKey(userId: string, body: AttestationBody): Promise<string> {
    if (!this.config || !this.root) throw new AppAttestError('App Attest is off');
    const consumed = await this.db.run('DELETE FROM attest_challenges WHERE challenge_hash = ? AND expires_at > ?', [hash(body.challenge), this.now()]);
    if (consumed !== 1) throw new AppAttestError('Unknown or expired challenge');
    const key = verifyAttestation(
      {
        attestationObject: Buffer.from(body.attestationObject, 'base64'),
        challenge: Buffer.from(body.challenge, 'base64url'),
        keyId: body.keyId,
      },
      { appId: this.config.appId, allowDevelopment: this.config.allowDevelopment, root: this.root, now: this.now() },
    );
    const keyId = Buffer.from(body.keyId, 'base64').toString('base64');
    const inserted = await this.db.run(
      'INSERT INTO attest_keys (key_id, user_id, public_key, counter, environment, created_at) VALUES (?, ?, ?, 0, ?, ?) ON CONFLICT (key_id) DO NOTHING',
      [keyId, userId, key.publicKeyPem, key.environment, this.now()],
    );
    if (inserted !== 1) throw new AppAttestError('This key is already registered');
    return keyId;
  }

  async removeKey(keyId: string): Promise<void> {
    await this.db.run('DELETE FROM attest_keys WHERE key_id = ?', [keyId]);
  }
}
