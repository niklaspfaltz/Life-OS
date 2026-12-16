import { Router } from 'express';
import { isSensitive, levelAllows, levelFor, MODULE_TITLES, type AIModule } from '../lib/permissions.js';
import { describeScope, normalizeScopes } from '../lib/scopes.js';
import type { Store } from '../store.js';
import type { PendingAuthorization, StandardOAuthProvider } from './provider.js';

export function requestDetails(pending: PendingAuthorization) {
  const url = new URL(pending.redirectUri);
  const modules = new Map<AIModule, { module: AIModule; title: string; sensitive: boolean; read: boolean; write: boolean }>();
  for (const scope of normalizeScopes(pending.scopes)) {
    const { module, write } = describeScope(scope);
    const entry = modules.get(module) ?? {
      module, title: MODULE_TITLES[module], sensitive: isSensitive(module), read: false, write: false,
    };
    if (write) entry.write = true;
    else entry.read = true;
    modules.set(module, entry);
  }
  return {
    id: pending.appId, clientName: pending.clientName, returnHost: url.host,
    isClaude: url.protocol === 'https:' && !url.username && !url.password && ['claude.ai', 'claude.com'].includes(url.host),
    expiresAt: new Date(pending.expiresAt).toISOString(), modules: [...modules.values()],
  };
}

/** Mounted behind the bridge's device authentication and rate limit. Never expose the browser ID. */
export function connectRouter(provider: StandardOAuthProvider, store: Store): Router {
  const router = Router();
  router.use((_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });
  router.get('/:id', async (req, res) => {
    const pending = await provider.getPending(req.params.id, 'app_id');
    if (!pending) return void res.status(404).json({ error: 'request_expired' });
    res.json(requestDetails(pending));
  });
  router.post('/:id', async (req, res) => {
    const pending = await provider.getPending(req.params.id, 'app_id');
    if (!pending) return void res.status(404).json({ error: 'request_expired' });
    const { allow, scopes } = req.body ?? {};
    if (typeof allow !== 'boolean' || !Array.isArray(scopes) || (!allow && scopes.length)) {
      return void res.status(400).json({ error: 'invalid_answer' });
    }
    const selected = normalizeScopes(scopes);
    if (allow) {
      if (!selected.length || selected.length !== scopes.length || selected.some(s => !pending.scopes.includes(s))) {
        return void res.status(400).json({ error: 'invalid_scope' });
      }
      const permissions = await store.getPermissions(req.userId!);
      if (!permissions.externalAccessEnabled || selected.some(scope => {
        const { module, write } = describeScope(scope);
        return !levelAllows(levelFor(permissions, module), write ? 'update' : 'read');
      })) return void res.status(403).json({ error: 'permission_denied', message: 'Check your Claude permissions in Life OS and try again.' });
    }
    if (!await provider.answerInApp(req.params.id, req.userId!, selected)) {
      return void res.status(404).json({ error: 'request_expired' });
    }
    res.status(204).end();
  });
  return router;
}
