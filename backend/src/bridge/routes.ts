import express, { type Request, type Response, type Router } from 'express';
import { parsePermissions } from '../lib/permissions.js';
import { RateLimiter } from '../lib/rateLimit.js';
import { connectRouter } from '../oauth/connect.js';
import type { StandardOAuthProvider } from '../oauth/provider.js';
import type { PushNotifier } from '../push/notifier.js';
import type { DB } from '../db.js';
import type { Store } from '../store.js';
import type { Mirror } from './mirror.js';
import { bridgeAckSchema, bridgeUploadSchema, pushTokenSchema } from './types.js';

/**
 * Endpoints the STANDARD app uses to control external Claude access:
 * permissions, the authorised mirror, the command queue, pairing, connected clients and audit.
 * All routes require a device session (mounted behind `requireDevice`).
 */
export function bridgeRouter(store: Store, db: DB, mirror: Mirror, oauth: StandardOAuthProvider, push: PushNotifier): Router {
  const router = express.Router();
  const limiter = new RateLimiter(db, 'bridge', { capacity: 60, refillPerMinute: 60 }, store.now);
  router.use(async (req, res, next) => ((await limiter.take(req.userId!)) ? next() : void res.status(429).json({ error: 'rate_limited' })));
  router.use(express.json({ limit: '8mb' }));

  router.use('/connect-requests', connectRouter(oauth, store));

  router.get('/permissions', async (req: Request, res: Response) => {
    res.json(await store.getPermissions(req.userId!));
  });

  /** Replaces the user's Claude permissions. Shrinking access purges the mirror and queued writes immediately. */
  router.put('/permissions', async (req: Request, res: Response) => {
    const permissions = parsePermissions(req.body);
    if (!permissions) return void res.status(400).json({ error: 'invalid_permissions' });
    const userId = req.userId!;
    await store.setPermissions(userId, permissions);
    const purgedRecords = await mirror.purgeUnauthorised(userId, permissions);
    const rejectedCommands = await mirror.rejectUnauthorisedCommands(userId, permissions);
    await store.audit({ userId, channel: 'system', clientName: 'Life OS', toolName: 'permissions', outcome: 'updated' });
    res.json({ permissions, purgedRecords, rejectedCommands });
  });

  router.post('/mirror', async (req: Request, res: Response) => {
    const upload = bridgeUploadSchema.safeParse(req.body);
    if (!upload.success) return void res.status(400).json({ error: 'invalid_upload', detail: upload.error.issues.slice(0, 5) });
    const userId = req.userId!;
    await store.setTimeZone(userId, upload.data.timeZoneIdentifier);
    const result = await mirror.applyUpload(userId, upload.data, await store.getPermissions(userId));
    await store.markMirrorSynced(userId);
    res.json(result);
  });

  router.delete('/mirror', async (req: Request, res: Response) => {
    await mirror.purgeAll(req.userId!);
    res.status(204).end();
  });

  router.get('/commands', async (req: Request, res: Response) => {
    await store.markCommandsPulled(req.userId!);
    res.json({ commands: await mirror.openCommands(req.userId!) });
  });

  router.post('/commands/ack', async (req: Request, res: Response) => {
    const body = bridgeAckSchema.safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_ack' });
    res.json({ updated: await mirror.acknowledge(req.userId!, body.data.acks) });
  });

  router.get('/status', async (req: Request, res: Response) => {
    const userId = req.userId!;
    const [sync, mirroredRecords, openCommands, clients, pushRegistered] = await Promise.all([
      store.syncStatus(userId), mirror.counts(userId), mirror.openCommandCount(userId), oauth.listGrants(userId), push.hasToken(userId),
    ]);
    res.json({ ...sync, mirroredRecords, openCommands, connectedClients: clients.length, pushEnabled: push.enabled, pushRegistered });
  });

  /** The device that answers Claude requests registers its APNs token so it can be woken. */
  router.put('/push-token', async (req: Request, res: Response) => {
    const body = pushTokenSchema.safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_push_token' });
    await push.registerToken(req.userId!, body.data.token.toLowerCase(), body.data.environment);
    res.json({ pushEnabled: push.enabled });
  });

  router.delete('/push-token', async (req: Request, res: Response) => {
    await push.removeToken(req.userId!);
    res.status(204).end();
  });

  /** Short-lived single-use code the user types on the consent page to link an external client. */
  router.post('/pairing-code', async (req: Request, res: Response) => {
    const { code, expiresAt } = await store.createPairingCode(req.userId!);
    res.json({ code: `${code.slice(0, 4)}-${code.slice(4)}`, expiresAt: new Date(expiresAt).toISOString() });
  });

  router.get('/clients', async (req: Request, res: Response) => {
    res.json({ clients: await oauth.listGrants(req.userId!) });
  });

  router.delete('/clients/:grantId', async (req: Request, res: Response) => {
    const revoked = await oauth.revokeGrant(req.userId!, String(req.params.grantId));
    if (revoked) await store.audit({ userId: req.userId!, channel: 'system', clientName: 'Life OS', toolName: 'disconnect', outcome: 'revoked' });
    res.status(revoked ? 204 : 404).end();
  });

  router.get('/audit', async (req: Request, res: Response) => {
    const limit = Math.min(Math.max(Number(req.query.limit) || 100, 1), 500);
    const [entries, commands] = await Promise.all([store.listAudit(req.userId!, limit), mirror.recentCommands(req.userId!, 50)]);
    res.json({ entries, commands });
  });

  /** "Disconnect Claude": revokes every external client, purges the mirror and drops queued writes. */
  router.post('/disconnect', async (req: Request, res: Response) => {
    const userId = req.userId!;
    const permissions = { ...(await store.getPermissions(userId)), externalAccessEnabled: false };
    await store.setPermissions(userId, permissions);
    const revokedClients = await oauth.revokeAllGrants(userId);
    await mirror.purgeAll(userId);
    const rejectedCommands = await mirror.rejectUnauthorisedCommands(userId, permissions);
    await store.audit({ userId, channel: 'system', clientName: 'Life OS', toolName: 'disconnect_all', outcome: 'revoked' });
    res.json({ revokedClients, rejectedCommands });
  });

  return router;
}
