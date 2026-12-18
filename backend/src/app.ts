import express, { type Express, type NextFunction, type Request, type Response } from 'express';
import { mcpAuthRouter } from '@modelcontextprotocol/sdk/server/auth/router.js';
import { AppAttestService, type AppAttestConfig } from './attest/service.js';
import { deviceAuthRouter, requireDevice, type AppleTokenVerifier } from './auth/device.js';
import { Mirror } from './bridge/mirror.js';
import { bridgeRouter } from './bridge/routes.js';
import type { Config } from './config.js';
import type { DB } from './db.js';
import type { ToolCatalog } from './lib/catalog.js';
import { Sealer, safeEqual } from './lib/crypto.js';
import { SUPPORTED_SCOPES } from './lib/scopes.js';
import { mcpRouter } from './mcp/server.js';
import { consentRouter, sendServerInfo } from './oauth/consent.js';
import { StandardOAuthProvider } from './oauth/provider.js';
import { PushNotifier, type ApnsConfig, type PushTransport } from './push/notifier.js';
import { Store } from './store.js';

export const VERSION = '0.1.0';

export interface AppDeps {
  config: Pick<Config, 'publicBaseUrl' | 'mcpUrl' | 'devAuth' | 'ownerSignIn' | 'TRUST_PROXY' | 'DATA_ENCRYPTION_KEY'> & {
    /** Bearer secret of the scheduled housekeeping call (Vercel Cron); absent turns the route off. */
    CRON_SECRET?: string | undefined;
    /** Shared server: anyone with the app can create an account. */
    openSignUp?: boolean;
    SIGN_UP_DAILY_LIMIT?: number;
  };
  db: DB;
  catalog: ToolCatalog;
  apple?: AppleTokenVerifier;
  /** APNs settings; null or absent turns push off. */
  apns?: ApnsConfig | null;
  pushTransport?: PushTransport;
  pushDebounceMs?: number;
  /** App Attest settings; null or absent turns it off. */
  appAttest?: AppAttestConfig | null;
  now?: () => number;
}

export interface AppContext {
  app: Express;
  store: Store;
  mirror: Mirror;
  oauth: StandardOAuthProvider;
  push: PushNotifier;
  attest: AppAttestService;
}

export function createApp(deps: AppDeps): AppContext {
  const now = deps.now ?? Date.now;
  const sealer = new Sealer(deps.config.DATA_ENCRYPTION_KEY);
  const store = new Store(deps.db, now);
  const mirror = new Mirror(deps.db, sealer, now);
  const push = new PushNotifier(deps.db, sealer, deps.apns ?? null, deps.pushTransport, now, deps.pushDebounceMs);
  mirror.onEnqueue = (userId) => push.commandsQueued(userId);
  const attest = new AppAttestService(deps.db, deps.appAttest ?? null, now);
  const oauth = new StandardOAuthProvider(deps.db, sealer, deps.config.mcpUrl, '/oauth/consent', now);

  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', deps.config.TRUST_PROXY);
  const hsts = deps.config.publicBaseUrl.protocol === 'https:';
  app.use((_req, res, next) => {
    res.set({ 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer' });
    if (hsts) res.set('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
    next();
  });

  app.get('/health', async (_req, res) => {
    try {
      await deps.db.one('SELECT 1 AS ok');
      res.set('Cache-Control', 'no-store').json({ ok: true, version: VERSION, database: deps.db.kind });
    } catch (error) {
      console.error('Health check: database unavailable', error);
      res.status(503).json({ ok: false, version: VERSION, database: 'unavailable' });
    }
  });

  // Someone who opens the server's address in a browser learns what it is for.
  app.get('/', (_req, res) => sendServerInfo(res, deps.config.mcpUrl));

  // OAuth 2.1 authorization server + protected resource metadata for the MCP endpoint.
  app.use(
    mcpAuthRouter({
      provider: oauth,
      issuerUrl: deps.config.publicBaseUrl,
      resourceServerUrl: deps.config.mcpUrl,
      scopesSupported: SUPPORTED_SCOPES,
      resourceName: 'Life OS',
      clientRegistrationOptions: { clientSecretExpirySeconds: 0 },
    }),
  );
  app.use('/oauth/consent', consentRouter(oauth, store, deps.db));
  app.use('/mcp', mcpRouter({ db: deps.db, store, mirror, catalog: deps.catalog, verifier: oauth, resourceUrl: deps.config.mcpUrl, version: VERSION }));

  // STANDARD app APIs.
  app.use(
    '/v1/auth',
    deviceAuthRouter(store, deps.db, {
      ...(deps.apple ? { apple: deps.apple } : {}), devAuth: deps.config.devAuth, ownerSignIn: deps.config.ownerSignIn,
      openSignUp: deps.config.openSignUp === true, signUpDailyLimit: deps.config.SIGN_UP_DAILY_LIMIT ?? 50, attest,
    }),
  );
  const device = requireDevice(store);
  app.use('/v1/bridge', device, bridgeRouter(store, deps.db, mirror, oauth, push));
  app.delete('/v1/account', device, async (req, res) => {
    await oauth.revokeAllGrants(req.userId!);
    await store.deleteUser(req.userId!);
    res.status(204).end();
  });
  /** Replaces the account key of an account that has one (the old key stops working). */
  app.post('/v1/account/key', device, async (req, res) => {
    const accountKey = await store.renewAccountKey(req.userId!);
    if (!accountKey) return void res.status(404).json({ error: 'not_owner' });
    await store.audit({ userId: req.userId!, channel: 'system', clientName: 'Life OS', toolName: 'account_key', outcome: 'renewed' });
    res.set('Cache-Control', 'no-store').json({ accountKey });
  });

  // Daily housekeeping, called by the platform scheduler (Vercel Cron sends the secret as a bearer token).
  const cronSecret = deps.config.CRON_SECRET;
  app.get('/internal/prune', async (req, res) => {
    const match = /^Bearer (.+)$/.exec(req.get('authorization') ?? '');
    if (!cronSecret || !match || !safeEqual(match[1]!, cronSecret)) return void res.status(404).json({ error: 'not_found' });
    await store.prune();
    res.json({ ok: true });
  });

  app.use((_req, res) => void res.status(404).json({ error: 'not_found' }));
  // eslint-disable-next-line @typescript-eslint/no-unused-vars
  app.use((error: unknown, _req: Request, res: Response, _next: NextFunction) => {
    const status = typeof (error as { status?: unknown }).status === 'number' ? (error as { status: number }).status : 500;
    if (status >= 500) console.error(error);
    if (!res.headersSent) res.status(status).json({ error: status >= 500 ? 'internal_error' : 'bad_request' });
  });

  return { app, store, mirror, oauth, push, attest };
}
