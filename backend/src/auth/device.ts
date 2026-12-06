import express, { type NextFunction, type Request, type Response, type Router } from 'express';
import { createRemoteJWKSet, jwtVerify } from 'jose';
import { z } from 'zod';
import { RateLimiter } from '../lib/rateLimit.js';
import type { Store } from '../store.js';

/**
 * Authentication of the STANDARD app itself. The app signs in with Apple; the server verifies
 * the identity token against Apple's keys and issues an opaque device session token that is
 * stored only as a hash. The app keeps it in the Keychain.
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
  }
}

export function requireDevice(store: Store) {
  return (req: Request, res: Response, next: NextFunction) => {
    const header = req.get('authorization') ?? '';
    const match = /^Bearer (.+)$/i.exec(header);
    const userId = match ? store.sessionUser(match[1]!.trim()) : null;
    if (!userId) {
      res.status(401).set('WWW-Authenticate', 'Bearer').json({ error: 'unauthorized' });
      return;
    }
    req.userId = userId;
    next();
  };
}

export function deviceAuthRouter(store: Store, options: { apple?: AppleTokenVerifier; devAuth: boolean }): Router {
  const router = express.Router();
  const limiter = new RateLimiter({ capacity: 10, refillPerMinute: 10 });
  router.use(express.json({ limit: '32kb' }));

  router.post('/apple', async (req: Request, res: Response) => {
    if (!limiter.take(req.ip ?? 'unknown')) return void res.status(429).json({ error: 'rate_limited' });
    if (!options.apple) return void res.status(503).json({ error: 'apple_sign_in_not_configured' });
    const body = z.object({ identityToken: z.string().min(20).max(8000) }).safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_request' });
    try {
      const { sub } = await options.apple(body.data.identityToken);
      const userId = store.findOrCreateAppleUser(sub);
      const session = store.createSession(userId);
      res.json({ token: session.token, userId, expiresAt: new Date(session.expiresAt).toISOString() });
    } catch {
      res.status(401).json({ error: 'invalid_identity_token' });
    }
  });

  // Development and simulator use only; refused in production by configuration.
  router.post('/dev', (req: Request, res: Response) => {
    if (!options.devAuth) return void res.status(404).json({ error: 'not_found' });
    const body = z.object({ deviceId: z.string().min(8).max(100) }).safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_request' });
    const userId = store.findOrCreateDevUser(body.data.deviceId);
    const session = store.createSession(userId);
    res.json({ token: session.token, userId, expiresAt: new Date(session.expiresAt).toISOString() });
  });

  router.post('/logout', (req: Request, res: Response) => {
    const match = /^Bearer (.+)$/i.exec(req.get('authorization') ?? '');
    if (match) store.deleteSession(match[1]!.trim());
    res.status(204).end();
  });

  return router;
}
