import express, { type NextFunction, type Request, type Response, type Router } from 'express';
import { createRemoteJWKSet, jwtVerify } from 'jose';
import { z } from 'zod';
import { AppAttestError } from '../attest/appAttest.js';
import type { AppAttestService } from '../attest/service.js';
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
    /** App Attest key bound to the session at sign-in. */
    attestKeyId?: string | null;
    /** Exact request body, kept where an App Attest assertion covers it. */
    rawBody?: Buffer;
  }
}

export function requireDevice(store: Store) {
  return (req: Request, res: Response, next: NextFunction) => {
    const header = req.get('authorization') ?? '';
    const match = /^Bearer (.+)$/i.exec(header);
    const session = match ? store.session(match[1]!.trim()) : null;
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
  options: { apple?: AppleTokenVerifier; devAuth: boolean; attest: AppAttestService },
): Router {
  const router = express.Router();
  const limiter = new RateLimiter({ capacity: 10, refillPerMinute: 10 });
  const challengeLimiter = new RateLimiter({ capacity: 10, refillPerMinute: 10 });
  router.use(express.json({ limit: '32kb' }));

  // One-time challenge for App Attest; 404 tells the app the server does not use it.
  router.post('/attest-challenge', (req: Request, res: Response) => {
    if (options.attest.mode === 'off') return void res.status(404).json({ error: 'app_attest_off' });
    if (!challengeLimiter.take(req.ip ?? 'unknown')) return void res.status(429).json({ error: 'rate_limited' });
    const { challenge, expiresAt } = options.attest.issueChallenge();
    res.json({ challenge, expiresAt: new Date(expiresAt).toISOString() });
  });

  router.post('/apple', async (req: Request, res: Response) => {
    if (!limiter.take(req.ip ?? 'unknown')) return void res.status(429).json({ error: 'rate_limited' });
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
      userId = store.findOrCreateAppleUser(sub);
      try {
        attestKeyId = options.attest.registerKey(userId, body.data.attestation);
      } catch (error) {
        if (!(error instanceof AppAttestError)) throw error;
        console.warn(`App Attest rejected at sign-in: ${error.message}`);
      }
    }
    if (mode === 'required' && !attestKeyId) {
      return void res.status(403).json({
        error: 'attestation_required',
        message: 'This server only accepts the STANDARD app on a real iPhone. Update the app and try again.',
      });
    }
    userId ??= store.findOrCreateAppleUser(sub);
    const session = store.createSession(userId, attestKeyId);
    res.json({ token: session.token, userId, expiresAt: new Date(session.expiresAt).toISOString(), attested: attestKeyId !== null });
  });

  // Development and simulator use only; refused in production by configuration.
  router.post('/dev', (req: Request, res: Response) => {
    if (!options.devAuth) return void res.status(404).json({ error: 'not_found' });
    const body = z.object({ deviceId: z.string().min(8).max(100) }).safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_request' });
    const userId = store.findOrCreateDevUser(body.data.deviceId);
    const session = store.createSession(userId);
    res.json({ token: session.token, userId, expiresAt: new Date(session.expiresAt).toISOString(), attested: false });
  });

  router.post('/logout', (req: Request, res: Response) => {
    const match = /^Bearer (.+)$/i.exec(req.get('authorization') ?? '');
    if (match) {
      const keyId = store.deleteSession(match[1]!.trim());
      if (keyId) options.attest.removeKey(keyId);
    }
    res.status(204).end();
  });

  return router;
}
