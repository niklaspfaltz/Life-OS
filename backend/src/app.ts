import express, { type Express, type NextFunction, type Request, type Response } from 'express';
import { mcpAuthRouter } from '@modelcontextprotocol/sdk/server/auth/router.js';
import { assistantRouter } from './assistant/routes.js';
import { AssistantService, type AssistantModel } from './assistant/service.js';
import { requireAssertion } from './attest/guard.js';
import { AppAttestService, type AppAttestConfig } from './attest/service.js';
import { deviceAuthRouter, requireDevice, type AppleTokenVerifier } from './auth/device.js';
import { Mirror } from './bridge/mirror.js';
import { bridgeRouter } from './bridge/routes.js';
import type { Config } from './config.js';
import type { DB } from './db.js';
import type { ToolCatalog } from './lib/catalog.js';
import { Sealer } from './lib/crypto.js';
import { SUPPORTED_SCOPES } from './lib/scopes.js';
import { mcpRouter } from './mcp/server.js';
import { consentRouter } from './oauth/consent.js';
import { StandardOAuthProvider } from './oauth/provider.js';
import { PushNotifier, type ApnsConfig, type PushTransport } from './push/notifier.js';
import { Store } from './store.js';

export const VERSION = '0.1.0';

export interface AppDeps {
  config: Pick<Config, 'publicBaseUrl' | 'mcpUrl' | 'devAuth' | 'TRUST_PROXY' | 'DATA_ENCRYPTION_KEY' | 'ANTHROPIC_MODEL' | 'ASSISTANT_EFFORT' | 'ASSISTANT_MAX_TOKENS'>;
  db: DB;
  catalog: ToolCatalog;
  apple?: AppleTokenVerifier;
  model: AssistantModel | null;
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
  assistant: AssistantService;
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
  const assistant = new AssistantService(deps.db, sealer, store, deps.catalog, deps.model, {
    model: deps.config.ANTHROPIC_MODEL, effort: deps.config.ASSISTANT_EFFORT, maxTokens: deps.config.ASSISTANT_MAX_TOKENS,
  }, now);

  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', deps.config.TRUST_PROXY);
  const hsts = deps.config.publicBaseUrl.protocol === 'https:';
  app.use((_req, res, next) => {
    res.set({ 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer' });
    if (hsts) res.set('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
    next();
  });

  app.get('/health', (_req, res) => void res.json({ ok: true, version: VERSION }));

  // OAuth 2.1 authorization server + protected resource metadata for the MCP endpoint.
  app.use(
    mcpAuthRouter({
      provider: oauth,
      issuerUrl: deps.config.publicBaseUrl,
      resourceServerUrl: deps.config.mcpUrl,
      scopesSupported: SUPPORTED_SCOPES,
      resourceName: 'STANDARD',
      clientRegistrationOptions: { clientSecretExpirySeconds: 0 },
    }),
  );
  app.use('/oauth/consent', consentRouter(oauth, store));
  app.use('/mcp', mcpRouter({ store, mirror, catalog: deps.catalog, verifier: oauth, resourceUrl: deps.config.mcpUrl, version: VERSION }));

  // STANDARD app APIs.
  app.use('/v1/auth', deviceAuthRouter(store, { ...(deps.apple ? { apple: deps.apple } : {}), devAuth: deps.config.devAuth, attest }));
  const device = requireDevice(store);
  app.use('/v1/bridge', device, bridgeRouter(store, mirror, oauth, push));
  app.use('/v1/assistant', device, assistantRouter(assistant, requireAssertion(attest)));
  app.delete('/v1/account', device, (req, res) => {
    oauth.revokeAllGrants(req.userId!);
    store.deleteUser(req.userId!);
    res.status(204).end();
  });

  app.use((_req, res) => void res.status(404).json({ error: 'not_found' }));
  // eslint-disable-next-line @typescript-eslint/no-unused-vars
  app.use((error: unknown, _req: Request, res: Response, _next: NextFunction) => {
    const status = typeof (error as { status?: unknown }).status === 'number' ? (error as { status: number }).status : 500;
    if (status >= 500) console.error(error);
    if (!res.headersSent) res.status(status).json({ error: status >= 500 ? 'internal_error' : 'bad_request' });
  });

  return { app, store, mirror, oauth, assistant, push, attest };
}
