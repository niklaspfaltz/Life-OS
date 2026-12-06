import type { NextFunction, Request, Response } from 'express';
import { AppAttestError } from './appAttest.js';
import type { AppAttestService } from './service.js';

export const ASSERTION_HEADER = 'x-standard-assertion';

/**
 * The bytes an assertion covers: method, path and exact body. The app builds the same string
 * from its request (`BackendClient`), so a captured assertion cannot authorise another request.
 */
export function assertionClientData(method: string, path: string, body: Buffer | undefined): Buffer {
  return Buffer.concat([Buffer.from(`${method.toUpperCase()} ${path}\n`, 'utf8'), body ?? Buffer.alloc(0)]);
}

/**
 * Guards requests that spend credits. Needs `req.rawBody` (set by the router's JSON parser).
 * Sessions without a key pass in "optional" mode; in "required" mode they are refused.
 */
export function requireAssertion(attest: AppAttestService) {
  return (req: Request, res: Response, next: NextFunction) => {
    if (attest.mode === 'off') return next();
    const keyId = req.attestKeyId;
    if (!keyId) {
      if (attest.mode === 'optional') return next();
      return void res.status(403).json({
        error: 'attestation_required',
        message: 'Sign out of Claude in Settings and sign in again to verify this app.',
      });
    }
    const assertion = req.get(ASSERTION_HEADER);
    if (!assertion || !/^[A-Za-z0-9+/]+={0,2}$/.test(assertion) || assertion.length > 4000) {
      return void res.status(403).json({ error: 'assertion_invalid', message: 'This request was not verified by the app.' });
    }
    try {
      attest.checkAssertion(req.userId!, keyId, assertion, assertionClientData(req.method, req.originalUrl, req.rawBody));
      next();
    } catch (error) {
      if (!(error instanceof AppAttestError)) throw error;
      res.status(403).json({ error: 'assertion_invalid', message: 'This request was not verified by the app.' });
    }
  };
}
