import express, { type Request, type Response, type Router } from 'express';
import type { RequestHandler } from 'express';
import { z } from 'zod';
import { RateLimiter } from '../lib/rateLimit.js';
import { isValidTimeZone, parseDateTime } from '../lib/time.js';
import { AssistantError, type AssistantService } from './service.js';

const turnSchema = z.discriminatedUnion('kind', [
  z.object({
    kind: z.literal('user'),
    text: z.string().trim().min(1).max(8000),
    context: z.object({
      now: z.string().refine((v) => parseDateTime(v) !== null, 'must be ISO 8601 with offset'),
      timeZone: z.string().refine(isValidTimeZone, 'unknown time zone'),
      locale: z.string().max(35).optional(),
    }),
  }),
  z.object({
    kind: z.literal('toolResults'),
    results: z
      .array(z.object({ toolUseId: z.string().min(1).max(200), content: z.string().max(200_000), isError: z.boolean().optional() }))
      .min(1)
      .max(32),
  }),
]);

/** `verified`: App Attest assertion check for the requests that spend credits. */
export function assistantRouter(service: AssistantService, verified: RequestHandler = (_req, _res, next) => next()): Router {
  const router = express.Router();
  const limiter = new RateLimiter({ capacity: 30, refillPerMinute: 20 });
  router.use(express.json({ limit: '2mb', verify: (req, _res, buf) => void ((req as Request).rawBody = Buffer.from(buf)) }));

  const handle = (res: Response, error: unknown) => {
    if (error instanceof AssistantError) return void res.status(error.status).json({ error: error.code, message: error.message });
    throw error;
  };

  router.get('/status', (_req: Request, res: Response) => {
    res.json({ available: service.available });
  });

  router.post('/conversations', verified, (req: Request, res: Response) => {
    if (!service.available) return void res.status(503).json({ error: 'assistant_unavailable' });
    res.status(201).json(service.createConversation(req.userId!));
  });

  router.delete('/conversations/:id', (req: Request, res: Response) => {
    res.status(service.deleteConversation(req.userId!, String(req.params.id)) ? 204 : 404).end();
  });

  router.post('/conversations/:id/turns', verified, async (req: Request, res: Response) => {
    if (!limiter.take(req.userId!)) return void res.status(429).json({ error: 'rate_limited' });
    const body = turnSchema.safeParse(req.body);
    if (!body.success) return void res.status(400).json({ error: 'invalid_turn', detail: body.error.issues.slice(0, 5) });
    try {
      res.json(await service.turn(req.userId!, String(req.params.id), body.data));
    } catch (error) {
      handle(res, error);
    }
  });

  return router;
}
