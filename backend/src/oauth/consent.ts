import { createHash } from 'node:crypto';
import qrcode from 'qrcode-generator';
import { requestDetails } from './connect.js';
import express, { type Request, type Response, type Router } from 'express';
import { InvalidGrantError } from '@modelcontextprotocol/sdk/server/auth/errors.js';
import { isSensitive } from '../lib/permissions.js';
import { describeScope, normalizeScopes, type Scope } from '../lib/scopes.js';
import { RateLimiter } from '../lib/rateLimit.js';
import type { DB } from '../db.js';
import type { Store } from '../store.js';
import { MAX_CONSENT_ATTEMPTS, type PendingAuthorization, type StandardOAuthProvider } from './provider.js';

// The browser keeps its own request secret. Only an independent app ID goes in the QR code.
const POLL = `
const form = document.getElementById('finish');
async function check() {
  if (!document.hidden) {
    try {
      const result = await fetch('/oauth/consent/check', {
        method: 'POST', body: new URLSearchParams(new FormData(form)), cache: 'no-store'
      });
      if (result.status === 410 || (result.ok && (await result.json()).ready)) {
        form.submit();
        return;
      }
    } catch { /* Offline: try again while the page is open. */ }
  }
  setTimeout(check, 3000);
}
check();`;
const scriptHash = createHash('sha256').update(POLL).digest('base64');

const escape = (value: string) =>
  value.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

const STYLE = `
  :root { color-scheme: light dark; --bg:#FAF8F4; --card:#FFFFFF; --text:#1F1E1C; --muted:#645F58; --line:#E3DDD2; --accent:#785825; --danger:#A24A3F; }
  @media (prefers-color-scheme: dark) { :root { --bg:#121211; --card:#242320; --text:#F2EFE9; --muted:#C3BBB1; --line:#49453F; --accent:#C9AE7C; --danger:#EC958E; } }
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
  button { flex:1; font:inherit; font-weight:600; padding:15px; border-radius:14px; border:1px solid var(--line); cursor:pointer; }
  button.primary { background: var(--text); color: var(--bg); border-color: var(--text); }
  button.secondary { background: transparent; color: var(--text); }
  .connect { text-align:center; }
  .connect svg { display:block; width:196px; max-width:100%; height:auto; margin:16px auto; }
  .open { display:block; background:var(--text); color:var(--bg); border-radius:14px; text-decoration:none; font-weight:600; padding:14px; }
  .connect button { width:100%; }
  summary { font-weight:600; cursor:pointer; padding:12px 0; }
  h1, strong { overflow-wrap:anywhere; }
  small { color: var(--muted); display:block; margin-top: 14px; }
`;

function page(title: string, body: string): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escape(title)} · Life OS</title><style>${STYLE}</style></head><body><main><div class="brand">Life OS</div>${body}</main></body></html>`;
}

function send(res: Response, status: number, html: string): void {
  res
    .status(status)
    .set({
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
      'Content-Security-Policy': `default-src 'none'; connect-src 'self'; script-src 'sha256-${scriptHash}'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'`,
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'no-referrer',
    })
    .send(html);
}

/** The page at the server's own address. Whoever opens it sees what the address is for and the
 * address Claude connects with, instead of an error. */
export function sendServerInfo(res: Response, mcpUrl: URL): void {
  send(res, 200, page('Server', `<h1>Life OS server</h1>
<p>This address is for the Life OS app on your iPhone. There is nothing to do on this page.</p>
<div class="card"><strong>Connect Claude</strong>
<p>In Claude, open Settings → Connectors → Add custom connector and paste this address:</p>
<p><strong>${escape(mcpUrl.href)}</strong></p>
<small>Set up the app first: in Life OS, open Settings → Claude → Claude apps.</small></div>`));
}

function scopeTable(pending: PendingAuthorization, checked: Set<string>): string {
  const rows = requestDetails(pending).modules.map(offered => {
    const { module, title, sensitive } = offered;
    const box = (kind: 'read' | 'write', available: boolean) =>
      available
        ? `<input type="checkbox" name="scope" value="${module}:${kind}" aria-label="${kind} ${title}"${checked.has(`${module}:${kind}`) ? ' checked' : ''}>`
        : '—';
    return `<tr><td>${title}${sensitive ? '<span class="sens">sensitive</span>' : ''}</td>
      <td class="c">${box('read', offered.read)}</td><td class="c">${box('write', offered.write)}</td></tr>`;
  });
  return `<table><thead><tr><th>Module</th><th class="c">Read</th><th class="c">Change</th></tr></thead><tbody>${rows.join('')}</tbody></table>`;
}

function appCard(pending: PendingAuthorization): string {
  if (!pending.appId) return '';
  const link = `standard://claude/connect?request=${encodeURIComponent(pending.appId)}`;
  const qr = qrcode(0, 'M');
  qr.addData(link);
  qr.make();
  return `<div class="card connect">
    ${pending.answer ? '<p>Life OS received your decision.</p>' : `
      <a class="open" href="${escape(link)}">Allow in Life OS</a>
      ${qr.createSvgTag({ scalable: true })}
      <p>On another device? Scan with your iPhone camera. Review permissions in Life OS, then return here.</p>
      <p>Only approve a connection you started. Never share this QR code.</p>`}
    <form method="post" id="finish">
      <input type="hidden" name="request" value="${escape(pending.id)}">
      <input type="hidden" name="action" value="finish">
      <button class="secondary" type="submit">Continue after answering</button>
    </form>
    <script>${POLL}</script>
  </div>`;
}

function consentHTML(pending: PendingAuthorization, checked: Set<string>, error?: string): string {
  const { returnHost, isClaude } = requestDetails(pending);
  const header = `<h1>Connect <bdi>${escape(pending.clientName)}</bdi></h1>
    <p>Returns to <strong dir="ltr">${escape(returnHost)}</strong>. Check the address before you allow access.</p>
    ${isClaude ? '' : '<p class="error">This address is outside claude.ai and claude.com.</p>'}
    ${appCard(pending)}`;
  if (pending.answer) return page('Connect Claude', header);
  return page('Connect Claude', `${header}
    <details${error || !pending.appId ? ' open' : ''}><summary>Use a pairing code instead</summary>
    <form method="post" action="">
      <input type="hidden" name="request" value="${escape(pending.id)}">
      <div class="card">
        <label class="code" for="code">Pairing code</label>
        <input id="code" type="text" name="pairing_code" inputmode="text" autocomplete="one-time-code" maxlength="12" required
          placeholder="XXXX-XXXX">
        <small>Open Life OS → Settings → Claude → Claude apps to get a code. It is valid for 10 minutes.</small>
        ${error ? `<p class="error" role="alert">${escape(error)}</p>` : ''}
      </div>
      <div class="card">${scopeTable(pending, checked)}
        <small>Claude can never delete anything directly: deletions wait for your approval in the app.
        Access is also limited by the permissions in Life OS → Settings → Claude, and you can disconnect at any time.</small>
      </div>
      <div class="actions">
        <button class="secondary" type="submit" name="action" value="deny" formnovalidate>Deny</button>
        <button class="primary" type="submit" name="action" value="approve">Allow</button>
      </div>
    </form></details>`);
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

  router.use(express.urlencoded({ extended: false, limit: '16kb' }));
  router.post('/check', async (req, res) => {
    const pending = await provider.getPending(String(req.body?.request ?? ''));
    res.set('Cache-Control', 'no-store').status(pending ? 200 : 410).json({ ready: !!pending?.answer });
  });

  router.post('/', async (req: Request, res: Response) => {
    const body = (req.body ?? {}) as Record<string, string | string[] | undefined>;
    const pending = await provider.getPending(String(body.request ?? ''));
    if (!pending) return expired(res);
    const finish = async (userId: string | null, scopes: string[]) => {
      try {
        if (!userId || !scopes.length) return res.redirect(302, await provider.deny(pending));
        const redirect = await provider.approve(pending, userId, scopes);
        await store.audit({ userId, channel: 'system', clientName: pending.clientName, toolName: 'connect', outcome: 'approved', detail: scopes.join(' ') });
        return res.redirect(302, redirect);
      } catch (error) {
        if (error instanceof InvalidGrantError) return expired(res);
        throw error;
      }
    };
    if (body.action === 'finish') {
      if (!pending.answer) return send(res, 200, consentHTML(pending, new Set()));
      return finish(pending.answer.userId, pending.answer.scopes);
    }
    if (pending.answer) return expired(res);
    if (body.action === 'deny') return finish(null, []);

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
    return finish(userId, selected);
  });

  return router;
}
