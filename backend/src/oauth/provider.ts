import { randomUUID } from 'node:crypto';
import type { Response } from 'express';
import type { OAuthRegisteredClientsStore } from '@modelcontextprotocol/sdk/server/auth/clients.js';
import {
  InvalidClientMetadataError, InvalidGrantError, InvalidScopeError, InvalidTargetError, InvalidTokenError,
} from '@modelcontextprotocol/sdk/server/auth/errors.js';
import type { AuthorizationParams, OAuthServerProvider } from '@modelcontextprotocol/sdk/server/auth/provider.js';
import type { AuthInfo } from '@modelcontextprotocol/sdk/server/auth/types.js';
import type {
  OAuthClientInformationFull, OAuthTokenRevocationRequest, OAuthTokens,
} from '@modelcontextprotocol/sdk/shared/auth.js';
import type { DB, Queryable } from '../db.js';
import { hashToken, randomToken, type Sealer } from '../lib/crypto.js';
import { normalizeScopes, SUPPORTED_SCOPES } from '../lib/scopes.js';

/**
 * OAuth 2.1 authorization server for external Claude clients (claude.ai, Claude Desktop).
 * Dynamic client registration, PKCE S256 (verified by the SDK's token handler), RFC 8707
 * resource binding, short-lived access tokens, rotating refresh tokens with reuse detection.
 * The user approves a client on the consent page in Life OS or with a single-use pairing code.
 */

export const ACCESS_TOKEN_TTL_S = 3600;
export const REFRESH_TOKEN_TTL_S = 30 * 24 * 3600;
export const AUTH_CODE_TTL_MS = 5 * 60 * 1000;
export const PENDING_TTL_MS = 10 * 60 * 1000;
export const MAX_CONSENT_ATTEMPTS = 5;

export interface PendingAuthorization {
  id: string;
  clientId: string;
  clientName: string;
  redirectUri: string;
  state?: string;
  scopes: string[];
  codeChallenge: string;
  failedAttempts: number;
  expiresAt: number;
  /** Independent of the browser secret. Older pending requests only support pairing. */
  appId: string | null;
  answer: { userId: string; scopes: string[] } | null;
}

/** Outcome of redeeming a code or refresh token: new tokens, or a replay of a spent one. */
type Redemption = { kind: 'issued'; tokens: OAuthTokens } | { kind: 'spent'; grantId: string };

export interface GrantSummary {
  id: string;
  clientId: string;
  clientName: string;
  scopes: string[];
  createdAt: string;
  lastUsedAt: string | null;
}

function sameResource(a: URL, b: URL): boolean {
  const strip = (u: URL) => { const c = new URL(u); c.hash = ''; return c.href.replace(/\/$/, ''); };
  return strip(a) === strip(b);
}

/** OAuth 2.1: redirect URIs must be https, or http on a loopback host for native apps. */
export function isAllowedRedirectUri(uri: string): boolean {
  let url: URL;
  try { url = new URL(uri); } catch { return false; }
  if (url.hash) return false;
  if (url.protocol === 'https:') return true;
  return url.protocol === 'http:' && ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
}

class ClientsStore implements OAuthRegisteredClientsStore {
  constructor(private readonly db: DB, private readonly sealer: Sealer, private readonly now: () => number) {}

  async getClient(clientId: string): Promise<OAuthClientInformationFull | undefined> {
    const row = await this.db.one<{ info_json: string }>('SELECT info_json FROM oauth_clients WHERE client_id = ?', [clientId]);
    return row ? this.sealer.openJSON<OAuthClientInformationFull>(row.info_json, `client:${clientId}`) : undefined;
  }

  async registerClient(
    client: Omit<OAuthClientInformationFull, 'client_id' | 'client_id_issued_at'> & Partial<OAuthClientInformationFull>,
  ): Promise<OAuthClientInformationFull> {
    if (!client.redirect_uris?.length || !client.redirect_uris.every((u) => isAllowedRedirectUri(String(u)))) {
      throw new InvalidClientMetadataError('redirect_uris must use https (or http on localhost).');
    }
    const info = {
      ...client,
      client_id: client.client_id ?? randomUUID(),
      client_id_issued_at: client.client_id_issued_at ?? Math.floor(this.now() / 1000),
      client_name: (client.client_name ?? 'Claude client').slice(0, 100),
    } as OAuthClientInformationFull;
    await this.db.run('INSERT INTO oauth_clients (client_id, info_json, created_at) VALUES (?, ?, ?)', [
      info.client_id, this.sealer.sealJSON(info, `client:${info.client_id}`), this.now(),
    ]);
    return info;
  }
}

export class StandardOAuthProvider implements OAuthServerProvider {
  readonly clientsStore: ClientsStore;

  constructor(
    private readonly db: DB,
    sealer: Sealer,
    private readonly resource: URL,
    private readonly consentPath: string,
    private readonly now: () => number = Date.now,
  ) {
    this.clientsStore = new ClientsStore(db, sealer, now);
  }

  // MARK: Authorization (redirects to the consent page)

  async authorize(client: OAuthClientInformationFull, params: AuthorizationParams, res: Response): Promise<void> {
    const errorRedirect = (error: string, description: string) => {
      const url = new URL(params.redirectUri);
      url.searchParams.set('error', error);
      url.searchParams.set('error_description', description);
      if (params.state) url.searchParams.set('state', params.state);
      res.redirect(302, url.href);
    };
    if (params.resource && !sameResource(params.resource, this.resource)) {
      errorRedirect('invalid_target', 'This server only issues tokens for its MCP endpoint.');
      return;
    }
    const requested = params.scopes?.length ? normalizeScopes(params.scopes) : SUPPORTED_SCOPES;
    if (params.scopes?.length && requested.length === 0) {
      errorRedirect('invalid_scope', 'None of the requested scopes is supported.');
      return;
    }
    const id = randomToken(24);
    const pending = {
      clientName: client.client_name ?? 'Claude client',
      redirectUri: params.redirectUri,
      state: params.state,
      scopes: requested,
      codeChallenge: params.codeChallenge,
    };
    await this.db.run('INSERT INTO oauth_pending (id, client_id, params_json, created_at, expires_at, app_id) VALUES (?, ?, ?, ?, ?, ?)', [
      id, client.client_id, JSON.stringify(pending), this.now(), this.now() + PENDING_TTL_MS, randomToken(24),
    ]);
    res.redirect(302, `${this.consentPath}?request=${encodeURIComponent(id)}`);
  }

  async getPending(id: string, by: 'id' | 'app_id' = 'id'): Promise<PendingAuthorization | null> {
    const row = await this.db.one<{
      id: string; client_id: string; params_json: string; expires_at: number; failed_attempts: number;
      app_id: string | null; answered_by: string | null; answer_scopes: string | null;
    }>(
      `SELECT id, client_id, params_json, expires_at, failed_attempts, app_id, answered_by, answer_scopes
       FROM oauth_pending WHERE ${by} = ?`,
      [id],
    );
    if (!row || row.expires_at <= this.now() || row.failed_attempts >= MAX_CONSENT_ATTEMPTS) return null;
    if (by === 'app_id' && row.answered_by) return null;
    return {
      ...JSON.parse(row.params_json), id: row.id, clientId: row.client_id, failedAttempts: row.failed_attempts,
      appId: row.app_id, expiresAt: row.expires_at,
      answer: row.answered_by ? { userId: row.answered_by, scopes: row.answer_scopes?.split(' ').filter(Boolean) ?? [] } : null,
    };
  }

  /** Only the waiting browser can convert a device decision into a redirect. No code is stored here. */
  async answerInApp(appId: string, userId: string, scopes: string[]): Promise<boolean> {
    const count = await this.db.run(
      `UPDATE oauth_pending SET answered_by = ?, answer_scopes = ?
       WHERE app_id = ? AND answered_by IS NULL AND expires_at > ? AND failed_attempts < ?`,
      [userId, scopes.join(' '), appId, this.now(), MAX_CONSENT_ATTEMPTS],
    );
    return count === 1;
  }

  /** Stop a stale pairing form from racing a device answer. Either path consumes the request once. */
  private async consume(db: Queryable, pending: PendingAuthorization): Promise<void> {
    const count = await db.run(
      `DELETE FROM oauth_pending WHERE id = ? AND expires_at > ? AND failed_attempts < ?
       AND answered_by IS NOT DISTINCT FROM ?`,
      [pending.id, this.now(), MAX_CONSENT_ATTEMPTS, pending.answer?.userId ?? null],
    );
    if (count !== 1) throw new InvalidGrantError('This request expired or was already answered.');
  }

  async recordFailedAttempt(id: string): Promise<number> {
    const row = await this.db.one<{ failed_attempts: number }>(
      'UPDATE oauth_pending SET failed_attempts = failed_attempts + 1 WHERE id = ? AND answered_by IS NULL RETURNING failed_attempts',
      [id],
    );
    return row?.failed_attempts ?? MAX_CONSENT_ATTEMPTS;
  }

  /** Denial: forget the request and return the redirect carrying `access_denied`. */
  async deny(pending: PendingAuthorization): Promise<string> {
    await this.consume(this.db, pending);
    const url = new URL(pending.redirectUri);
    url.searchParams.set('error', 'access_denied');
    url.searchParams.set('error_description', 'The user declined the connection.');
    if (pending.state) url.searchParams.set('state', pending.state);
    return url.href;
  }

  /** Approval: creates the grant and an authorization code; returns the client redirect. */
  async approve(pending: PendingAuthorization, userId: string, grantedScopes: string[]): Promise<string> {
    const scopes = normalizeScopes(grantedScopes).filter((s) => pending.scopes.includes(s));
    if (scopes.length === 0) throw new InvalidScopeError('Select at least one permission.');
    const code = randomToken();
    await this.db.transaction(async (tx) => {
      // The pending request is used once, even if the form is sent twice at the same time.
      await this.consume(tx, pending);
      const grantId = randomUUID();
      await tx.run('INSERT INTO oauth_grants (id, user_id, client_id, client_name, scopes, created_at) VALUES (?, ?, ?, ?, ?, ?)', [
        grantId, userId, pending.clientId, pending.clientName, scopes.join(' '), this.now(),
      ]);
      await tx.run(
        'INSERT INTO oauth_codes (code_hash, grant_id, client_id, code_challenge, redirect_uri, scopes, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        [hashToken(code), grantId, pending.clientId, pending.codeChallenge, pending.redirectUri, scopes.join(' '), this.now() + AUTH_CODE_TTL_MS],
      );
    });
    const url = new URL(pending.redirectUri);
    url.searchParams.set('code', code);
    if (pending.state) url.searchParams.set('state', pending.state);
    return url.href;
  }

  // MARK: Token endpoint

  async challengeForAuthorizationCode(client: OAuthClientInformationFull, authorizationCode: string): Promise<string> {
    const row = await this.codeRow(this.db, authorizationCode);
    if (!row || row.client_id !== client.client_id) throw new InvalidGrantError('Invalid authorization code');
    return row.code_challenge;
  }

  async exchangeAuthorizationCode(
    client: OAuthClientInformationFull, authorizationCode: string, _codeVerifier?: string, redirectUri?: string, resource?: URL,
  ): Promise<OAuthTokens> {
    // The code row stays locked until the tokens are issued, so a code is redeemed once even
    // when two requests race; the loser sees it used and ends the connection's tokens.
    const outcome = await this.db.transaction(async (tx): Promise<Redemption> => {
      const row = await this.codeRow(tx, authorizationCode, true);
      if (!row || row.client_id !== client.client_id) throw new InvalidGrantError('Invalid authorization code');
      if (row.used_at !== null) return { kind: 'spent', grantId: row.grant_id };
      if (row.expires_at <= this.now()) throw new InvalidGrantError('Authorization code expired');
      if (redirectUri !== undefined && redirectUri !== row.redirect_uri) throw new InvalidGrantError('redirect_uri does not match');
      if (resource && !sameResource(resource, this.resource)) throw new InvalidTargetError('Unknown resource');
      if (!(await this.grantActive(tx, row.grant_id))) throw new InvalidGrantError('The connection was revoked');
      await tx.run('UPDATE oauth_codes SET used_at = ? WHERE code_hash = ?', [this.now(), hashToken(authorizationCode)]);
      return { kind: 'issued', tokens: await this.issueTokens(tx, row.grant_id, client.client_id, row.scopes.split(' ')) };
    });
    if (outcome.kind === 'spent') {
      // Replay of a code: revoke everything issued from it (RFC 6749 §4.1.2).
      await this.revokeGrantTokens(outcome.grantId);
      throw new InvalidGrantError('Authorization code was already used');
    }
    return outcome.tokens;
  }

  async exchangeRefreshToken(client: OAuthClientInformationFull, refreshToken: string, scopes?: string[], resource?: URL): Promise<OAuthTokens> {
    const outcome = await this.db.transaction(async (tx): Promise<Redemption> => {
      const row = await this.tokenRow(tx, refreshToken, true);
      if (!row || row.kind !== 'refresh' || row.client_id !== client.client_id) throw new InvalidGrantError('Invalid refresh token');
      if (row.revoked_at !== null) return { kind: 'spent', grantId: row.grant_id };
      if (row.expires_at <= this.now()) throw new InvalidGrantError('Refresh token expired');
      if (resource && !sameResource(resource, this.resource)) throw new InvalidTargetError('Unknown resource');
      if (!(await this.grantActive(tx, row.grant_id))) throw new InvalidGrantError('The connection was revoked');
      const granted = row.scopes.split(' ');
      const requested = scopes?.length ? scopes : granted;
      if (!requested.every((s) => granted.includes(s))) throw new InvalidScopeError('Requested scope exceeds the granted scope');
      await tx.run('UPDATE oauth_tokens SET revoked_at = ? WHERE token_hash = ?', [this.now(), hashToken(refreshToken)]);
      return { kind: 'issued', tokens: await this.issueTokens(tx, row.grant_id, client.client_id, requested) };
    });
    if (outcome.kind === 'spent') {
      // A rotated refresh token was presented again: assume theft and end the connection's tokens.
      await this.revokeGrantTokens(outcome.grantId);
      throw new InvalidGrantError('Refresh token was already used');
    }
    return outcome.tokens;
  }

  async verifyAccessToken(token: string): Promise<AuthInfo> {
    const now = this.now();
    const row = await this.db.one<{
      kind: string; client_id: string; scopes: string; expires_at: number; revoked_at: number | null; grant_id: string;
      user_id: string; client_name: string; grant_revoked_at: number | null; last_used_at: number | null;
    }>(
      `SELECT t.kind, t.client_id, t.scopes, t.expires_at, t.revoked_at, t.grant_id,
              g.user_id, g.client_name, g.revoked_at AS grant_revoked_at, g.last_used_at
       FROM oauth_tokens t JOIN oauth_grants g ON g.id = t.grant_id WHERE t.token_hash = ?`,
      [hashToken(token)],
    );
    if (!row || row.kind !== 'access' || row.revoked_at !== null || row.expires_at <= now) {
      throw new InvalidTokenError('Invalid or expired access token');
    }
    if (row.grant_revoked_at !== null) throw new InvalidTokenError('The connection was revoked');
    // Recorded at most once a minute.
    if (row.last_used_at === null || row.last_used_at < now - 60_000) {
      await this.db.run('UPDATE oauth_grants SET last_used_at = ? WHERE id = ?', [now, row.grant_id]);
    }
    return {
      token,
      clientId: row.client_id,
      scopes: row.scopes.split(' ').filter(Boolean),
      expiresAt: Math.floor(row.expires_at / 1000),
      resource: this.resource,
      extra: { userId: row.user_id, clientName: row.client_name, grantId: row.grant_id },
    };
  }

  async revokeToken(client: OAuthClientInformationFull, request: OAuthTokenRevocationRequest): Promise<void> {
    const row = await this.tokenRow(this.db, request.token);
    if (!row || row.client_id !== client.client_id) return;
    if (row.kind === 'refresh') await this.revokeGrantTokens(row.grant_id);
    else await this.db.run('UPDATE oauth_tokens SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL', [this.now(), hashToken(request.token)]);
  }

  // MARK: Connected clients (shown and revocable in the app)

  async listGrants(userId: string): Promise<GrantSummary[]> {
    const rows = await this.db.all<{ id: string; client_id: string; client_name: string; scopes: string; created_at: number; last_used_at: number | null }>(
      'SELECT id, client_id, client_name, scopes, created_at, last_used_at FROM oauth_grants WHERE user_id = ? AND revoked_at IS NULL ORDER BY created_at DESC',
      [userId],
    );
    return rows.map((r) => ({
      id: r.id, clientId: r.client_id, clientName: r.client_name, scopes: r.scopes.split(' '),
      createdAt: new Date(r.created_at).toISOString(), lastUsedAt: r.last_used_at ? new Date(r.last_used_at).toISOString() : null,
    }));
  }

  async revokeGrant(userId: string, grantId: string): Promise<boolean> {
    const changed = await this.db.run('UPDATE oauth_grants SET revoked_at = ? WHERE id = ? AND user_id = ? AND revoked_at IS NULL', [
      this.now(), grantId, userId,
    ]);
    if (changed === 1) await this.revokeGrantTokens(grantId);
    return changed === 1;
  }

  async revokeAllGrants(userId: string): Promise<number> {
    await this.db.run('DELETE FROM oauth_pending WHERE answered_by = ?', [userId]);
    const grants = await this.db.all<{ id: string }>('SELECT id FROM oauth_grants WHERE user_id = ? AND revoked_at IS NULL', [userId]);
    for (const g of grants) await this.revokeGrant(userId, g.id);
    return grants.length;
  }

  // MARK: Helpers

  private async issueTokens(db: Queryable, grantId: string, clientId: string, scopes: string[]): Promise<OAuthTokens> {
    const access = randomToken(), refresh = randomToken();
    const now = this.now();
    await db.run(
      'INSERT INTO oauth_tokens (token_hash, grant_id, kind, client_id, scopes, expires_at) VALUES (?, ?, ?, ?, ?, ?), (?, ?, ?, ?, ?, ?)',
      [
        hashToken(access), grantId, 'access', clientId, scopes.join(' '), now + ACCESS_TOKEN_TTL_S * 1000,
        hashToken(refresh), grantId, 'refresh', clientId, scopes.join(' '), now + REFRESH_TOKEN_TTL_S * 1000,
      ],
    );
    return { access_token: access, token_type: 'Bearer', expires_in: ACCESS_TOKEN_TTL_S, refresh_token: refresh, scope: scopes.join(' ') };
  }

  private async revokeGrantTokens(grantId: string): Promise<void> {
    await this.db.run('UPDATE oauth_tokens SET revoked_at = ? WHERE grant_id = ? AND revoked_at IS NULL', [this.now(), grantId]);
  }

  private async grantActive(db: Queryable, grantId: string): Promise<boolean> {
    const row = await db.one<{ revoked_at: number | null }>('SELECT revoked_at FROM oauth_grants WHERE id = ?', [grantId]);
    return !!row && row.revoked_at === null;
  }

  private codeRow(db: Queryable, code: string, lock = false) {
    return db.one<{ grant_id: string; client_id: string; code_challenge: string; redirect_uri: string; scopes: string; expires_at: number; used_at: number | null }>(
      `SELECT * FROM oauth_codes WHERE code_hash = ?${lock ? ' FOR UPDATE' : ''}`,
      [hashToken(code)],
    );
  }

  private tokenRow(db: Queryable, token: string, lock = false) {
    return db.one<{ grant_id: string; kind: 'access' | 'refresh'; client_id: string; scopes: string; expires_at: number; revoked_at: number | null }>(
      `SELECT * FROM oauth_tokens WHERE token_hash = ?${lock ? ' FOR UPDATE' : ''}`,
      [hashToken(token)],
    );
  }
}
