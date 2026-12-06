import express, { type Request, type Response, type Router } from 'express';
import { parsePermissions } from '../lib/permissions.js';
import { RateLimiter } from '../lib/rateLimit.js';
import type { StandardOAuthProvider } from '../oauth/provider.js';
import type { PushNotifier } from '../push/notifier.js';
import type { Store } from '../store.js';
import type { Mirror } from './mirror.js';
import { bridgeAckSchema, bridgeUploadSchema, pushTokenSchema } from './types.js';

/**
 * Endpoints the STANDARD app uses to control external Claude access:
 * permissions, the authorised mirror, the command queue, pairing, connected clients and audit.
 * All routes require a device session (mounted behind `requireDevice`).
 */
export function bridgeRouter(store: Store, mirror: Mirror, oauth: StandardOAuthProvider, push: PushNotifier): Router {
  const router = express.Router();
  const limiter = new RateLimiter({ capacity: 60, refillPerMinute: 60 });
  router.use((req, res, next) => (limiter.take(req.userId!) ? next() : void res.status(429).json({ error: 'rate_limited' })));
  router.use(express.json({ limit: '8mb' }));

  router.get('/permissions', (req: Request, res: Response) => {
    res.json(store.getPermissions(req.userId!));
  });

  /** Replaces the user's Claude permissions. Shrinking access purges the mirror and queued writes immediately. */
  router.put('/permissions', (req: Request, res: Response) => {
    const permissions = parsePermissions(req.body);
    if (!permissions) return void res.status(400).json({ error: 'invalid_permissions' });
    const userId = req.userId!;
    store.setPermissions(userId, permissions);
    const purgedRecords = mirror.purgeUnauthorised(userId, permissions);
    const rejectedCommands = mirror.rejectUnauthorisedCommands(userId, permissions);
    store.audit({ userId, channel: 'system', clientName: 'STANDARD', toolName: 'permissions', outcome: 'updated' });
    res.json({ permissions, purgedRecords, rejectedCommands });
  });

  router.post('/mirror', (req: Request, res: Response) => {
    const upload = bridgeUploadSchema.safeParse(req.body);
    if (!upload.success) return void res.status(400).json({ error: 'invalid_upload', detail: upload.error.issues.slice(0, 5) });
    const userId = req.userId!;
    store.setTimeZone(userId, upload.data.timeZoneIdentifier);
    const result = mirror.applyUpload(userId, upload.data, store.getPermissions(userId));
    store.markMirrorSynced(userId);
    res.json(result);
  });

  router.delete('/mirror', (req: Request, res: Response) => {
    mirror.purgeAll(req.userId!);
    res.status(204).end();
  });

  router.get('/commands', (req: Request, res: Response) => {
    store.markCommandsPulled(req.userId!);
    res.json({ commands: mirror.openCommands(req.userId!) });
  });

  router.post('/commands/ack', (req: Request, res: Response) => {
    const body = bridgeAckSchema.safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_ack' });
    res.json({ updated: mirror.acknowledge(req.userId!, body.data.acks) });
  });

  router.get('/status', (req: Request, res: Response) => {
    const userId = req.userId!;
    res.json({
      ...store.syncStatus(userId),
      mirroredRecords: mirror.counts(userId),
      openCommands: mirror.openCommands(userId).length,
      connectedClients: oauth.listGrants(userId).length,
      pushEnabled: push.enabled,
      pushRegistered: push.hasToken(userId),
    });
  });

  /** The device that answers Claude requests registers its APNs token so it can be woken. */
  router.put('/push-token', (req: Request, res: Response) => {
    const body = pushTokenSchema.safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_push_token' });
    push.registerToken(req.userId!, body.data.token.toLowerCase(), body.data.environment);
    res.json({ pushEnabled: push.enabled });
  });

  router.delete('/push-token', (req: Request, res: Response) => {
    push.removeToken(req.userId!);
    res.status(204).end();
  });

  /** Short-lived single-use code the user types on the consent page to link an external client. */
  router.post('/pairing-code', (req: Request, res: Response) => {
    const { code, expiresAt } = store.createPairingCode(req.userId!);
    res.json({ code: `${code.slice(0, 4)}-${code.slice(4)}`, expiresAt: new Date(expiresAt).toISOString() });
  });

  router.get('/clients', (req: Request, res: Response) => {
    res.json({ clients: oauth.listGrants(req.userId!) });
  });

  router.delete('/clients/:grantId', (req: Request, res: Response) => {
    const revoked = oauth.revokeGrant(req.userId!, String(req.params.grantId));
    if (revoked) store.audit({ userId: req.userId!, channel: 'system', clientName: 'STANDARD', toolName: 'disconnect', outcome: 'revoked' });
    res.status(revoked ? 204 : 404).end();
  });

  router.get('/audit', (req: Request, res: Response) => {
    const limit = Math.min(Math.max(Number(req.query.limit) || 100, 1), 500);
    res.json({ entries: store.listAudit(req.userId!, limit), commands: mirror.recentCommands(req.userId!, 50) });
  });

  /** "Disconnect Claude": revokes every external client, purges the mirror and drops queued writes. */
  router.post('/disconnect', (req: Request, res: Response) => {
    const userId = req.userId!;
    const permissions = { ...store.getPermissions(userId), externalAccessEnabled: false };
    store.setPermissions(userId, permissions);
    const revokedClients = oauth.revokeAllGrants(userId);
    mirror.purgeAll(userId);
    const rejectedCommands = mirror.rejectUnauthorisedCommands(userId, permissions);
    store.audit({ userId, channel: 'system', clientName: 'STANDARD', toolName: 'disconnect_all', outcome: 'revoked' });
    res.json({ revokedClients, rejectedCommands });
  });

  return router;
}
