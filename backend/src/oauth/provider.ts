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
import { transaction, type DB } from '../db.js';
import { hashToken, randomToken, type Sealer } from '../lib/crypto.js';
import { normalizeScopes, SUPPORTED_SCOPES } from '../lib/scopes.js';

/**
 * OAuth 2.1 authorization server for external Claude clients (claude.ai, Claude Desktop).
 * Dynamic client registration, PKCE S256 (verified by the SDK's token handler), RFC 8707
 * resource binding, short-lived access tokens, rotating refresh tokens with reuse detection.
 * The user approves a client on the consent page with a pairing code from the STANDARD app.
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
}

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

  getClient(clientId: string): OAuthClientInformationFull | undefined {
    const row = this.db.prepare('SELECT info_json FROM oauth_clients WHERE client_id = ?').get(clientId) as { info_json: string } | undefined;
    return row ? this.sealer.openJSON<OAuthClientInformationFull>(row.info_json, `client:${clientId}`) : undefined;
  }

  registerClient(client: Omit<OAuthClientInformationFull, 'client_id' | 'client_id_issued_at'> & Partial<OAuthClientInformationFull>): OAuthClientInformationFull {
    if (!client.redirect_uris?.length || !client.redirect_uris.every((u) => isAllowedRedirectUri(String(u)))) {
      throw new InvalidClientMetadataError('redirect_uris must use https (or http on localhost).');
    }
    const info = {
      ...client,
      client_id: client.client_id ?? randomUUID(),
      client_id_issued_at: client.client_id_issued_at ?? Math.floor(this.now() / 1000),
      client_name: (client.client_name ?? 'Claude client').slice(0, 100),
    } as OAuthClientInformationFull;
    this.db
      .prepare('INSERT INTO oauth_clients (client_id, info_json, created_at) VALUES (?, ?, ?)')
      .run(info.client_id, this.sealer.sealJSON(info, `client:${info.client_id}`), this.now());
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
    this.db
      .prepare('INSERT INTO oauth_pending (id, client_id, params_json, created_at, expires_at) VALUES (?, ?, ?, ?, ?)')
      .run(id, client.client_id, JSON.stringify(pending), this.now(), this.now() + PENDING_TTL_MS);
    res.redirect(302, `${this.consentPath}?request=${encodeURIComponent(id)}`);
  }

  getPending(id: string): PendingAuthorization | null {
    const row = this.db
      .prepare('SELECT client_id, params_json, expires_at, failed_attempts FROM oauth_pending WHERE id = ?')
      .get(id) as { client_id: string; params_json: string; expires_at: number; failed_attempts: number } | undefined;
    if (!row || row.expires_at <= this.now() || row.failed_attempts >= MAX_CONSENT_ATTEMPTS) return null;
    const params = JSON.parse(row.params_json) as Omit<PendingAuthorization, 'id' | 'clientId' | 'failedAttempts'>;
    return { id, clientId: row.client_id, failedAttempts: row.failed_attempts, ...params };
  }

  recordFailedAttempt(id: string): number {
    this.db.prepare('UPDATE oauth_pending SET failed_attempts = failed_attempts + 1 WHERE id = ?').run(id);
    const row = this.db.prepare('SELECT failed_attempts FROM oauth_pending WHERE id = ?').get(id) as { failed_attempts: number } | undefined;
    return row?.failed_attempts ?? MAX_CONSENT_ATTEMPTS;
  }

  /** Denial: forget the request and return the redirect carrying `access_denied`. */
  deny(pending: PendingAuthorization): string {
    this.db.prepare('DELETE FROM oauth_pending WHERE id = ?').run(pending.id);
    const url = new URL(pending.redirectUri);
    url.searchParams.set('error', 'access_denied');
    url.searchParams.set('error_description', 'The user declined the connection.');
    if (pending.state) url.searchParams.set('state', pending.state);
    return url.href;
  }

  /** Approval: creates the grant and an authorization code; returns the client redirect. */
  approve(pending: PendingAuthorization, userId: string, grantedScopes: string[]): string {
    const scopes = normalizeScopes(grantedScopes).filter((s) => pending.scopes.includes(s));
    if (scopes.length === 0) throw new InvalidScopeError('Select at least one permission.');
    const code = randomToken();
    transaction(this.db, () => {
      this.db.prepare('DELETE FROM oauth_pending WHERE id = ?').run(pending.id);
      const grantId = randomUUID();
      this.db
        .prepare('INSERT INTO oauth_grants (id, user_id, client_id, client_name, scopes, created_at) VALUES (?, ?, ?, ?, ?, ?)')
        .run(grantId, userId, pending.clientId, pending.clientName, scopes.join(' '), this.now());
      this.db
        .prepare(
          'INSERT INTO oauth_codes (code_hash, grant_id, client_id, code_challenge, redirect_uri, scopes, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
        )
        .run(hashToken(code), grantId, pending.clientId, pending.codeChallenge, pending.redirectUri, scopes.join(' '), this.now() + AUTH_CODE_TTL_MS);
    });
    const url = new URL(pending.redirectUri);
    url.searchParams.set('code', code);
    if (pending.state) url.searchParams.set('state', pending.state);
    return url.href;
  }

  // MARK: Token endpoint

  async challengeForAuthorizationCode(client: OAuthClientInformationFull, authorizationCode: string): Promise<string> {
    const row = this.codeRow(authorizationCode);
    if (!row || row.client_id !== client.client_id) throw new InvalidGrantError('Invalid authorization code');
    return row.code_challenge;
  }

  async exchangeAuthorizationCode(
    client: OAuthClientInformationFull, authorizationCode: string, _codeVerifier?: string, redirectUri?: string, resource?: URL,
  ): Promise<OAuthTokens> {
    const row = this.codeRow(authorizationCode);
    if (!row || row.client_id !== client.client_id) throw new InvalidGrantError('Invalid authorization code');
    if (row.used_at !== null) {
      // Replay of a code: revoke everything issued from it (RFC 6749 §4.1.2).
      this.revokeGrantTokens(row.grant_id);
      throw new InvalidGrantError('Authorization code was already used');
    }
    if (row.expires_at <= this.now()) throw new InvalidGrantError('Authorization code expired');
    if (redirectUri !== undefined && redirectUri !== row.redirect_uri) throw new InvalidGrantError('redirect_uri does not match');
    if (resource && !sameResource(resource, this.resource)) throw new InvalidTargetError('Unknown resource');
    if (!this.grantActive(row.grant_id)) throw new InvalidGrantError('The connection was revoked');
    this.db.prepare('UPDATE oauth_codes SET used_at = ? WHERE code_hash = ?').run(this.now(), hashToken(authorizationCode));
    return this.issueTokens(row.grant_id, client.client_id, row.scopes.split(' '));
  }

  async exchangeRefreshToken(client: OAuthClientInformationFull, refreshToken: string, scopes?: string[], resource?: URL): Promise<OAuthTokens> {
    const row = this.tokenRow(refreshToken);
    if (!row || row.kind !== 'refresh' || row.client_id !== client.client_id) throw new InvalidGrantError('Invalid refresh token');
    if (row.revoked_at !== null) {
      // A rotated refresh token was presented again: assume theft and end the connection's tokens.
      this.revokeGrantTokens(row.grant_id);
      throw new InvalidGrantError('Refresh token was already used');
    }
    if (row.expires_at <= this.now()) throw new InvalidGrantError('Refresh token expired');
    if (resource && !sameResource(resource, this.resource)) throw new InvalidTargetError('Unknown resource');
    if (!this.grantActive(row.grant_id)) throw new InvalidGrantError('The connection was revoked');
    const granted = row.scopes.split(' ');
    const requested = scopes?.length ? scopes : granted;
    if (!requested.every((s) => granted.includes(s))) throw new InvalidScopeError('Requested scope exceeds the granted scope');
    this.db.prepare('UPDATE oauth_tokens SET revoked_at = ? WHERE token_hash = ?').run(this.now(), hashToken(refreshToken));
    return this.issueTokens(row.grant_id, client.client_id, requested);
  }

  async verifyAccessToken(token: string): Promise<AuthInfo> {
    const row = this.tokenRow(token);
    if (!row || row.kind !== 'access' || row.revoked_at !== null || row.expires_at <= this.now()) {
      throw new InvalidTokenError('Invalid or expired access token');
    }
    const grant = this.db
      .prepare('SELECT user_id, client_name, revoked_at FROM oauth_grants WHERE id = ?')
      .get(row.grant_id) as { user_id: string; client_name: string; revoked_at: number | null } | undefined;
    if (!grant || grant.revoked_at !== null) throw new InvalidTokenError('The connection was revoked');
    this.db.prepare('UPDATE oauth_grants SET last_used_at = ? WHERE id = ?').run(this.now(), row.grant_id);
    return {
      token,
      clientId: row.client_id,
      scopes: row.scopes.split(' ').filter(Boolean),
      expiresAt: Math.floor(row.expires_at / 1000),
      resource: this.resource,
      extra: { userId: grant.user_id, clientName: grant.client_name, grantId: row.grant_id },
    };
  }

  async revokeToken(client: OAuthClientInformationFull, request: OAuthTokenRevocationRequest): Promise<void> {
    const row = this.tokenRow(request.token);
    if (!row || row.client_id !== client.client_id) return;
    if (row.kind === 'refresh') this.revokeGrantTokens(row.grant_id);
    else this.db.prepare('UPDATE oauth_tokens SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL').run(this.now(), hashToken(request.token));
  }

  // MARK: Connected clients (shown and revocable in the app)

  listGrants(userId: string): GrantSummary[] {
    const rows = this.db
      .prepare('SELECT id, client_id, client_name, scopes, created_at, last_used_at FROM oauth_grants WHERE user_id = ? AND revoked_at IS NULL ORDER BY created_at DESC')
      .all(userId) as Array<{ id: string; client_id: string; client_name: string; scopes: string; created_at: number; last_used_at: number | null }>;
    return rows.map((r) => ({
      id: r.id, clientId: r.client_id, clientName: r.client_name, scopes: r.scopes.split(' '),
      createdAt: new Date(r.created_at).toISOString(), lastUsedAt: r.last_used_at ? new Date(r.last_used_at).toISOString() : null,
    }));
  }

  revokeGrant(userId: string, grantId: string): boolean {
    const result = this.db
      .prepare('UPDATE oauth_grants SET revoked_at = ? WHERE id = ? AND user_id = ? AND revoked_at IS NULL')
      .run(this.now(), grantId, userId);
    this.revokeGrantTokens(grantId);
    return result.changes === 1;
  }

  revokeAllGrants(userId: string): number {
    const grants = this.db.prepare('SELECT id FROM oauth_grants WHERE user_id = ? AND revoked_at IS NULL').all(userId) as Array<{ id: string }>;
    for (const g of grants) this.revokeGrant(userId, g.id);
    return grants.length;
  }

  // MARK: Helpers

  private issueTokens(grantId: string, clientId: string, scopes: string[]): OAuthTokens {
    const access = randomToken(), refresh = randomToken();
    const now = this.now();
    const insert = this.db.prepare(
      'INSERT INTO oauth_tokens (token_hash, grant_id, kind, client_id, scopes, expires_at) VALUES (?, ?, ?, ?, ?, ?)',
    );
    insert.run(hashToken(access), grantId, 'access', clientId, scopes.join(' '), now + ACCESS_TOKEN_TTL_S * 1000);
    insert.run(hashToken(refresh), grantId, 'refresh', clientId, scopes.join(' '), now + REFRESH_TOKEN_TTL_S * 1000);
    return { access_token: access, token_type: 'Bearer', expires_in: ACCESS_TOKEN_TTL_S, refresh_token: refresh, scope: scopes.join(' ') };
  }

  private revokeGrantTokens(grantId: string): void {
    this.db.prepare('UPDATE oauth_tokens SET revoked_at = ? WHERE grant_id = ? AND revoked_at IS NULL').run(this.now(), grantId);
  }

  private grantActive(grantId: string): boolean {
    const row = this.db.prepare('SELECT revoked_at FROM oauth_grants WHERE id = ?').get(grantId) as { revoked_at: number | null } | undefined;
    return !!row && row.revoked_at === null;
  }

  private codeRow(code: string) {
    return this.db.prepare('SELECT * FROM oauth_codes WHERE code_hash = ?').get(hashToken(code)) as
      | { grant_id: string; client_id: string; code_challenge: string; redirect_uri: string; scopes: string; expires_at: number; used_at: number | null }
      | undefined;
  }

  private tokenRow(token: string) {
    return this.db.prepare('SELECT * FROM oauth_tokens WHERE token_hash = ?').get(hashToken(token)) as
      | { grant_id: string; kind: 'access' | 'refresh'; client_id: string; scopes: string; expires_at: number; revoked_at: number | null }
      | undefined;
  }
}
