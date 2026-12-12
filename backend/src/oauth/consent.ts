import express, { type Request, type Response, type Router } from 'express';
import { InvalidGrantError } from '@modelcontextprotocol/sdk/server/auth/errors.js';
import { MODULE_TITLES, isSensitive, type AIModule } from '../lib/permissions.js';
import { describeScope, normalizeScopes, type Scope } from '../lib/scopes.js';
import { RateLimiter } from '../lib/rateLimit.js';
import type { DB } from '../db.js';
import type { Store } from '../store.js';
import { MAX_CONSENT_ATTEMPTS, type PendingAuthorization, type StandardOAuthProvider } from './provider.js';

/**
 * Consent page for connecting an external Claude client. The user proves they own the
 * STANDARD account with a pairing code from Settings → Claude → Connect Claude, and chooses
 * which modules the client may read or change.
 */

const escape = (value: string) =>
  value.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

const STYLE = `
  :root { color-scheme: light dark; --bg:#FAF8F4; --card:#FFFFFF; --text:#1F1E1C; --muted:#8A8680; --line:#E3DDD2; --accent:#A88B57; --danger:#A24A3F; }
  @media (prefers-color-scheme: dark) { :root { --bg:#121211; --card:#242320; --text:#F2EFE9; --muted:#8F8A83; --line:#2E2C29; --accent:#C9AE7C; --danger:#CC7468; } }
  * { box-sizing: border-box; }
  body { margin:0; background:var(--bg); color:var(--text); font: 16px/1.45 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif; }
  main { max-width: 520px; margin: 0 auto; padding: 40px 20px 60px; }
  .brand { letter-spacing: .28em; font-weight: 600; font-size: 13px; color: var(--accent); }
  h1 { font-size: 26px; font-weight: 600; margin: 10px 0 6px; }
  p { color: var(--muted); margin: 0 0 16px; }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: 18px; padding: 18px; margin: 18px 0; }
  label.code { display:block; font-weight:600; margin-bottom:8px; }
  input[type=text] { width:100%; font: 600 22px/1 ui-monospace, "SF Mono", Menlo, monospace; letter-spacing:.2em; text-transform:uppercase;
    padding:14px; border-radius:12px; border:1px solid var(--line); background:var(--bg); color:var(--text); }
  table { width:100%; border-collapse:collapse; }
  th { text-align:left; font-size:13px; color:var(--muted); font-weight:500; padding:6px 0; }
  td { padding:9px 0; border-top:1px solid var(--line); }
  td.c, th.c { text-align:center; width:76px; }
  .sens { font-size:12px; color:var(--accent); margin-left:6px; }
  .error { color: var(--danger); font-weight:500; }
  .actions { display:flex; gap:12px; margin-top:22px; }
  button { flex:1; font: 600 16px/1 inherit; padding:15px; border-radius:14px; border:1px solid var(--line); cursor:pointer; }
  button.primary { background: var(--text); color: var(--bg); border-color: var(--text); }
  button.secondary { background: transparent; color: var(--text); }
  small { color: var(--muted); display:block; margin-top: 14px; }
`;

function page(title: string, body: string): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escape(title)} · STANDARD</title><style>${STYLE}</style></head><body><main><div class="brand">STANDARD</div>${body}</main></body></html>`;
}

function send(res: Response, status: number, html: string): void {
  res
    .status(status)
    .set({
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
      'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'no-referrer',
    })
    .send(html);
}

function scopeTable(pending: PendingAuthorization, checked: Set<string>): string {
  const modules = new Map<AIModule, { read: boolean; write: boolean }>();
  for (const scope of pending.scopes as Scope[]) {
    const { module, write } = describeScope(scope);
    const entry = modules.get(module) ?? { read: false, write: false };
    if (write) entry.write = true; else entry.read = true;
    modules.set(module, entry);
  }
  const rows = [...modules.entries()].map(([module, offered]) => {
    const box = (kind: 'read' | 'write', available: boolean) =>
      available
        ? `<input type="checkbox" name="scope" value="${module}:${kind}" aria-label="${kind} ${MODULE_TITLES[module]}"${checked.has(`${module}:${kind}`) ? ' checked' : ''}>`
        : '—';
    return `<tr><td>${MODULE_TITLES[module]}${isSensitive(module) ? '<span class="sens">sensitive</span>' : ''}</td>
      <td class="c">${box('read', offered.read)}</td><td class="c">${box('write', offered.write)}</td></tr>`;
  });
  return `<table><thead><tr><th>Module</th><th class="c">Read</th><th class="c">Change</th></tr></thead><tbody>${rows.join('')}</tbody></table>`;
}

function consentHTML(pending: PendingAuthorization, checked: Set<string>, error?: string): string {
  let host = pending.redirectUri;
  try { host = new URL(pending.redirectUri).host; } catch { /* keep raw */ }
  return page('Connect Claude', `
    <h1>Connect ${escape(pending.clientName)}</h1>
    <p>${escape(pending.clientName)} (returns to <strong>${escape(host)}</strong>) wants to access your STANDARD data.</p>
    <form method="post" action="">
      <input type="hidden" name="request" value="${escape(pending.id)}">
      <div class="card">
        <label class="code" for="code">Pairing code</label>
        <input id="code" type="text" name="pairing_code" inputmode="text" autocomplete="one-time-code" maxlength="12" required
          placeholder="XXXX-XXXX" autofocus>
        <small>Open STANDARD → Settings → Claude → Connect Claude to get a code. It is valid for 10 minutes.</small>
        ${error ? `<p class="error" role="alert">${escape(error)}</p>` : ''}
      </div>
      <div class="card">${scopeTable(pending, checked)}
        <small>Claude can never delete anything directly: deletions wait for your approval in the app.
        Access is also limited by the permissions in STANDARD → Settings → Claude, and you can disconnect at any time.</small>
      </div>
      <div class="actions">
        <button class="secondary" type="submit" name="action" value="deny" formnovalidate>Deny</button>
        <button class="primary" type="submit" name="action" value="approve">Allow</button>
      </div>
    </form>`);
}

export function consentRouter(provider: StandardOAuthProvider, store: Store, db: DB): Router {
  const router = express.Router();
  const limiter = new RateLimiter(db, 'consent', { capacity: 20, refillPerMinute: 10 }, store.now);

  const expired = (res: Response) =>
    send(res, 400, page('Request expired', '<h1>This request has expired</h1><p>Start connecting again from Claude.</p>'));

  router.get('/', async (req: Request, res: Response) => {
    const pending = await provider.getPending(String(req.query.request ?? ''));
    if (!pending) return expired(res);
    const defaults = new Set(pending.scopes.filter((s) => !isSensitive(describeScope(s as Scope).module)));
    send(res, 200, consentHTML(pending, defaults));
  });

  router.post('/', express.urlencoded({ extended: false, limit: '16kb' }), async (req: Request, res: Response) => {
    const body = req.body as Record<string, string | string[] | undefined>;
    const pending = await provider.getPending(String(body.request ?? ''));
    if (!pending) return expired(res);
    if (body.action === 'deny') return res.redirect(302, await provider.deny(pending));

    const selected = normalizeScopes(([] as string[]).concat(body.scope ?? [])).filter((s) => pending.scopes.includes(s));
    if (selected.length === 0) {
      return send(res, 400, consentHTML(pending, new Set(), 'Select at least one permission.'));
    }
    if (!(await limiter.take(req.ip ?? 'unknown'))) {
      return send(res, 429, consentHTML(pending, new Set(selected), 'Too many attempts. Wait a minute and try again.'));
    }
    const userId = await store.consumePairingCode(String(body.pairing_code ?? ''));
    if (!userId) {
      const attempts = await provider.recordFailedAttempt(pending.id);
      if (attempts >= MAX_CONSENT_ATTEMPTS) return expired(res);
      return send(res, 400, consentHTML(pending, new Set(selected), 'That code is not valid or has expired.'));
    }
    let redirect: string;
    try {
      redirect = await provider.approve(pending, userId, selected);
    } catch (error) {
      if (error instanceof InvalidGrantError) return expired(res);
      throw error;
    }
    await store.audit({ userId, channel: 'system', clientName: pending.clientName, toolName: 'connect', outcome: 'approved', detail: selected.join(' ') });
    return res.redirect(302, redirect);
  });

  return router;
}
