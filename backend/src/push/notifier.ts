import { connect } from 'node:http2';
import { SignJWT, importPKCS8, type CryptoKey, type KeyObject } from 'jose';
import type { DB } from '../db.js';
import type { Sealer } from '../lib/crypto.js';

/**
 * Wakes the device that answers Claude requests when an external client queued a command,
 * with a background push (no alert, no content: the app syncs and decides itself what to
 * show). Needs an APNs auth key; without one push is off and the app picks commands up the
 * next time it opens.
 */

export type PushEnvironment = 'development' | 'production';

export interface ApnsConfig {
  keyId: string;
  teamId: string;
  /** Contents of the .p8 file (PKCS#8 PEM). */
  privateKeyPem: string;
  /** The app's bundle identifier. */
  topic: string;
}

export interface PushRequest {
  origin: string;
  path: string;
  headers: Record<string, string>;
  body: string;
}

export interface PushResponse {
  status: number;
  reason?: string | undefined;
}

export interface PushTransport {
  send(request: PushRequest): Promise<PushResponse>;
}

export type PushOutcome = 'sent' | 'disabled' | 'no_token' | 'token_removed' | 'failed';

const HOSTS: Record<PushEnvironment, string> = {
  development: 'https://api.sandbox.push.apple.com',
  production: 'https://api.push.apple.com',
};

/** Apple accepts a provider token for up to an hour and asks not to renew it more often than every 20 minutes. */
const TOKEN_LIFETIME_MS = 40 * 60 * 1000;

export class PushNotifier {
  private providerToken: { value: string; issuedAt: number } | null = null;
  private signingKey: Promise<CryptoKey | KeyObject> | null = null;
  private readonly timers = new Map<string, NodeJS.Timeout>();

  constructor(
    private readonly db: DB,
    private readonly sealer: Sealer,
    private readonly config: ApnsConfig | null,
    private readonly transport: PushTransport = http2Transport(),
    private readonly now: () => number = Date.now,
    private readonly debounceMs = 2000,
  ) {}

  get enabled(): boolean {
    return this.config !== null;
  }

  async registerToken(userId: string, token: string, environment: PushEnvironment): Promise<void> {
    await this.db.run(
      `INSERT INTO push_tokens (user_id, token_sealed, environment, updated_at) VALUES (?, ?, ?, ?)
       ON CONFLICT (user_id) DO UPDATE SET token_sealed = excluded.token_sealed, environment = excluded.environment, updated_at = excluded.updated_at`,
      [userId, this.sealer.seal(token, this.aad(userId)), environment, this.now()],
    );
  }

  async removeToken(userId: string): Promise<void> {
    await this.db.run('DELETE FROM push_tokens WHERE user_id = ?', [userId]);
  }

  async hasToken(userId: string): Promise<boolean> {
    return (await this.db.one('SELECT 1 AS present FROM push_tokens WHERE user_id = ?', [userId])) !== undefined;
  }

  /** A command was queued: push once after a short pause, so a burst of tool calls wakes the device once. */
  commandsQueued(userId: string): void {
    if (!this.enabled || this.timers.has(userId)) return;
    const timer = setTimeout(() => {
      this.timers.delete(userId);
      this.flush(userId).catch((error) => console.error('push failed', error));
    }, this.debounceMs);
    timer.unref();
    this.timers.set(userId, timer);
  }

  /** Sends the background push now. */
  async flush(userId: string): Promise<PushOutcome> {
    const pending = this.timers.get(userId);
    if (pending) {
      clearTimeout(pending);
      this.timers.delete(userId);
    }
    if (!this.config) return 'disabled';
    const row = await this.db.one<{ token_sealed: string; environment: PushEnvironment }>(
      'SELECT token_sealed, environment FROM push_tokens WHERE user_id = ?',
      [userId],
    );
    if (!row) return 'no_token';
    const deviceToken = this.sealer.open(row.token_sealed, this.aad(userId));
    let response: PushResponse;
    try {
      response = await this.transport.send({
        origin: HOSTS[row.environment],
        path: `/3/device/${deviceToken}`,
        headers: {
          authorization: `bearer ${await this.bearer()}`,
          'apns-topic': this.config.topic,
          'apns-push-type': 'background',
          // Background pushes must use priority 5.
          'apns-priority': '5',
          'apns-expiration': String(Math.floor(this.now() / 1000) + 3600),
          'apns-collapse-id': 'standard-commands',
          'content-type': 'application/json',
        },
        body: JSON.stringify({ aps: { 'content-available': 1 }, standard: 'commands' }),
      });
    } catch (error) {
      console.error('APNs request failed', error);
      return 'failed';
    }
    if (response.status === 200) return 'sent';
    // The device token is no longer valid (app removed, or token for the other environment).
    if (response.status === 410 || (response.status === 400 && (response.reason === 'BadDeviceToken' || response.reason === 'DeviceTokenNotForTopic'))) {
      await this.removeToken(userId);
      return 'token_removed';
    }
    if (response.status === 403 && (response.reason === 'ExpiredProviderToken' || response.reason === 'InvalidProviderToken')) {
      this.providerToken = null;
    }
    console.error(`APNs refused the push: ${response.status} ${response.reason ?? ''}`);
    return 'failed';
  }

  private aad(userId: string): string {
    return `push:${userId}`;
  }

  /** ES256 provider token, reused for 40 minutes. */
  private async bearer(): Promise<string> {
    const config = this.config!;
    const now = this.now();
    if (this.providerToken && now - this.providerToken.issuedAt < TOKEN_LIFETIME_MS) return this.providerToken.value;
    this.signingKey ??= importPKCS8(config.privateKeyPem, 'ES256');
    const value = await new SignJWT({})
      .setProtectedHeader({ alg: 'ES256', kid: config.keyId })
      .setIssuer(config.teamId)
      .setIssuedAt(Math.floor(now / 1000))
      .sign(await this.signingKey);
    this.providerToken = { value, issuedAt: now };
    return value;
  }
}

/** One HTTP/2 connection per push: pushes are rare (one per burst of Claude commands). */
export function http2Transport(timeoutMs = 10_000): PushTransport {
  return {
    send: (request) =>
      new Promise<PushResponse>((resolve, reject) => {
        const session = connect(request.origin);
        session.on('error', reject);
        session.setTimeout(timeoutMs, () => {
          session.destroy();
          reject(new Error('APNs request timed out'));
        });
        const stream = session.request({ ':method': 'POST', ':path': request.path, ...request.headers });
        let status = 0;
        let data = '';
        stream.setEncoding('utf8');
        stream.on('response', (headers) => {
          status = Number(headers[':status'] ?? 0);
        });
        stream.on('data', (chunk: string) => {
          data += chunk;
        });
        stream.on('end', () => {
          session.close();
          let reason: string | undefined;
          try {
            reason = data ? (JSON.parse(data) as { reason?: string }).reason : undefined;
          } catch {
            reason = undefined;
          }
          resolve({ status, reason });
        });
        stream.on('error', (error) => {
          session.destroy();
          reject(error);
        });
        stream.end(request.body);
      }),
  };
}

/** Accepts the .p8 contents with real newlines, escaped "\n", or base64 of the whole file. */
export function normalisePrivateKey(value: string): string {
  const trimmed = value.trim();
  if (trimmed.includes('BEGIN PRIVATE KEY')) return trimmed.replace(/\\n/g, '\n').trim();
  const decoded = Buffer.from(trimmed, 'base64').toString('utf8');
  if (decoded.includes('BEGIN PRIVATE KEY')) return decoded.trim();
  throw new Error('APNS_PRIVATE_KEY must be the contents of the .p8 key file.');
}

