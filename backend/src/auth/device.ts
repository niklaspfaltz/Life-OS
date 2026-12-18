import express, { type NextFunction, type Request, type Response, type Router } from 'express';
import { createRemoteJWKSet, jwtVerify } from 'jose';
import { z } from 'zod';
import { AppAttestError } from '../attest/appAttest.js';
import type { AppAttestService } from '../attest/service.js';
import { RateLimiter } from '../lib/rateLimit.js';
import type { DB } from '../db.js';
import type { Store } from '../store.js';

/**
 * Authentication of the STANDARD app itself. Two ways in, each ending in an opaque device
 * session token that is stored only as a hash (the app keeps it in the Keychain):
 * - Sign in with Apple: the server verifies the identity token against Apple's keys.
 * - Personal server (owner sign-in): the first device claims the server and receives an
 *   account key; that key signs the owner in again on any device.
 */

export type AppleTokenVerifier = (identityToken: string) => Promise<{ sub: string }>;

export function appleVerifier(bundleId: string): AppleTokenVerifier {
  const jwks = createRemoteJWKSet(new URL('https://appleid.apple.com/auth/keys'));
  return async (identityToken) => {
    const { payload } = await jwtVerify(identityToken, jwks, { issuer: 'https://appleid.apple.com', audience: bundleId });
    if (typeof payload.sub !== 'string' || payload.sub.length === 0) throw new Error('Token has no subject');
    return { sub: payload.sub };
  };
}

declare module 'express-serve-static-core' {
  interface Request {
    userId?: string;
    /** App Attest key bound to the session at sign-in. */
    attestKeyId?: string | null;
  }
}

export function requireDevice(store: Store) {
  return async (req: Request, res: Response, next: NextFunction) => {
    const header = req.get('authorization') ?? '';
    const match = /^Bearer (.+)$/i.exec(header);
    const session = match ? await store.session(match[1]!.trim()) : null;
    if (!session) {
      res.status(401).set('WWW-Authenticate', 'Bearer').json({ error: 'unauthorized' });
      return;
    }
    req.userId = session.userId;
    req.attestKeyId = session.attestKeyId;
    next();
  };
}

const attestationSchema = z.object({
  keyId: z.string().regex(/^[A-Za-z0-9+/]{43}=$/, 'base64 of 32 bytes'),
  attestationObject: z.string().min(100).max(20_000).regex(/^[A-Za-z0-9+/]+={0,2}$/),
  challenge: z.string().regex(/^[A-Za-z0-9_-]{43}$/, 'base64url of 32 bytes'),
});

export function deviceAuthRouter(
  store: Store,
  db: DB,
  options: {
    apple?: AppleTokenVerifier;
    devAuth: boolean;
    ownerSignIn: boolean;
    /** Shared server: anyone can create an account (`POST /sign-up`), up to `signUpDailyLimit` a day. */
    openSignUp?: boolean;
    signUpDailyLimit?: number;
    attest: AppAttestService;
  },
): Router {
  const router = express.Router();
  const limiter = new RateLimiter(db, 'sign-in', { capacity: 10, refillPerMinute: 10 }, store.now);
  const openSignUp = options.ownerSignIn && options.openSignUp === true;
  // New accounts: three an hour from one address, and a daily budget for the whole server.
  const signUpLimiter = new RateLimiter(db, 'sign-up', { capacity: 3, refillPerMinute: 3 / 60 }, store.now);
  const dailyLimit = options.signUpDailyLimit ?? 50;
  const serverSignUps = new RateLimiter(db, 'sign-up-server', { capacity: dailyLimit, refillPerMinute: dailyLimit / 1440 }, store.now);
  const challengeLimiter = new RateLimiter(db, 'attest-challenge', { capacity: 10, refillPerMinute: 10 }, store.now);
  router.use(express.json({ limit: '32kb' }));
  const limited = async (req: Request, res: Response) => {
    if (await limiter.take(req.ip ?? 'unknown')) return false;
    res.status(429).json({ error: 'rate_limited' });
    return true;
  };
  const sessionBody = (session: { token: string; expiresAt: number }, userId: string, attested: boolean) => ({
    token: session.token, userId, expiresAt: new Date(session.expiresAt).toISOString(), attested,
  });

  /** How this server lets the app sign in. */
  router.get('/options', async (_req: Request, res: Response) => {
    res.set('Cache-Control', 'no-store').json({
      apple: Boolean(options.apple),
      owner: options.ownerSignIn ? { claimed: await store.ownerClaimed(), open: openSignUp } : null,
      dev: options.devAuth,
      appAttest: options.attest.mode,
    });
  });

  /** Personal server: the first device to call this becomes its owner and receives the account key. */
  router.post('/claim', async (req: Request, res: Response) => {
    if (!options.ownerSignIn) return void res.status(404).json({ error: 'owner_sign_in_off' });
    if (await limited(req, res)) return;
    const claim = await store.claimServer();
    if (!claim) {
      return void res.status(409).json({
        error: 'already_claimed',
        message: 'This server already has an owner. Sign in with your account key.',
      });
    }
    const session = await store.createSession(claim.userId);
    await store.audit({ userId: claim.userId, channel: 'system', clientName: 'Life OS', toolName: 'claim_server', outcome: 'claimed' });
    res.status(201).json({ ...sessionBody(session, claim.userId, false), accountKey: claim.accountKey });
  });

  /** Shared server: creates an account for this device and returns its account key, once. */
  router.post('/sign-up', async (req: Request, res: Response) => {
    if (!openSignUp) return void res.status(404).json({ error: 'sign_up_off' });
    if (!(await signUpLimiter.take(req.ip ?? 'unknown'))) return void res.status(429).json({ error: 'rate_limited' });
    if (!(await serverSignUps.take('all'))) {
      return void res.status(429).json({ error: 'server_full', message: 'This server takes no new accounts today. Try again tomorrow.' });
    }
    const account = await store.createAccount();
    const session = await store.createSession(account.userId);
    await store.audit({ userId: account.userId, channel: 'system', clientName: 'Life OS', toolName: 'sign_up', outcome: 'created' });
    res.status(201).set('Cache-Control', 'no-store').json({ ...sessionBody(session, account.userId, false), accountKey: account.accountKey });
  });

  /** Personal server: the owner signs in on another device, or again after signing out. */
  router.post('/account-key', async (req: Request, res: Response) => {
    if (!options.ownerSignIn) return void res.status(404).json({ error: 'owner_sign_in_off' });
    if (await limited(req, res)) return;
    const body = z.object({ accountKey: z.string().min(20).max(64) }).safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_request' });
    const userId = await store.accountForKey(body.data.accountKey);
    if (!userId) return void res.status(401).json({ error: 'invalid_account_key', message: 'That account key is not valid for this server.' });
    const session = await store.createSession(userId);
    res.json(sessionBody(session, userId, false));
  });

  // One-time challenge for App Attest; 404 tells the app the server does not use it.
  router.post('/attest-challenge', async (req: Request, res: Response) => {
    if (options.attest.mode === 'off') return void res.status(404).json({ error: 'app_attest_off' });
    if (!(await challengeLimiter.take(req.ip ?? 'unknown'))) return void res.status(429).json({ error: 'rate_limited' });
    const { challenge, expiresAt } = await options.attest.issueChallenge();
    res.json({ challenge, expiresAt: new Date(expiresAt).toISOString() });
  });

  router.post('/apple', async (req: Request, res: Response) => {
    if (await limited(req, res)) return;
    if (!options.apple) return void res.status(503).json({ error: 'apple_sign_in_not_configured' });
    const body = z
      .object({ identityToken: z.string().min(20).max(8000), attestation: attestationSchema.optional() })
      .safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_request' });
    let sub: string;
    try {
      ({ sub } = await options.apple(body.data.identityToken));
    } catch {
      return void res.status(401).json({ error: 'invalid_identity_token' });
    }
    const mode = options.attest.mode;
    let attestKeyId: string | null = null;
    let userId: string | null = null;
    if (mode !== 'off' && body.data.attestation) {
      userId = await store.findOrCreateAppleUser(sub);
      try {
        attestKeyId = await options.attest.registerKey(userId, body.data.attestation);
      } catch (error) {
        if (!(error instanceof AppAttestError)) throw error;
        console.warn(`App Attest rejected at sign-in: ${error.message}`);
      }
    }
    if (mode === 'required' && !attestKeyId) {
      return void res.status(403).json({
        error: 'attestation_required',
        message: 'This server only accepts the Life OS app on a real iPhone. Update the app and try again.',
      });
    }
    userId ??= await store.findOrCreateAppleUser(sub);
    const session = await store.createSession(userId, attestKeyId);
    res.json(sessionBody(session, userId, attestKeyId !== null));
  });

  // Development and simulator use only; refused in production by configuration.
  router.post('/dev', async (req: Request, res: Response) => {
    if (!options.devAuth) return void res.status(404).json({ error: 'not_found' });
    const body = z.object({ deviceId: z.string().min(8).max(100) }).safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_request' });
    const userId = await store.findOrCreateDevUser(body.data.deviceId);
    const session = await store.createSession(userId);
    res.json(sessionBody(session, userId, false));
  });

  router.post('/logout', async (req: Request, res: Response) => {
    const match = /^Bearer (.+)$/i.exec(req.get('authorization') ?? '');
    if (match) {
      const keyId = await store.deleteSession(match[1]!.trim());
      if (keyId) await options.attest.removeKey(keyId);
    }
    res.status(204).end();
  });

  return router;
}
