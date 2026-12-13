import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StreamableHTTPClientTransport } from '@modelcontextprotocol/sdk/client/streamableHttp.js';
import type { MirrorRecord } from '../src/bridge/mirror.js';
import { defaultPermissions } from '../src/lib/permissions.js';
import { checkDraftEmail, draftEmail, isSendableAddress, parseRecipient, replySubject } from '../src/mcp/mail.js';
import { connectClient, devLogin, json, permissions, setPermissions, startServer, type TestServer } from './helpers.js';

// These cases mirror ClaudeMailTests.swift: the device checks every draft again.

const message = (fn: () => unknown) => {
  try {
    fn();
    return null;
  } catch (error) {
    return (error as Error).message;
  }
};

const NOW = new Date('2026-06-10T12:00:00Z');
const MAILBOX_A = 'A0000000-0000-0000-0000-00000000000A';
const MAILBOX_B = 'B0000000-0000-0000-0000-00000000000B';
const record = (kind: MirrorRecord['kind'], id: string, payload: Record<string, unknown>): MirrorRecord =>
  ({ module: 'mail', kind, id, updatedAt: '2026-06-09T20:00:00Z', payload } as MirrorRecord);
const RECORDS = [
  record('mail_mailbox', MAILBOX_A, { address: 'me@gmx.de', isDefault: false }),
  record('mail_mailbox', MAILBOX_B, { address: 'Me@Gmail.com', name: 'Private', isDefault: true }),
  record('mail_waiting', `${MAILBOX_A}-7`, {
    from: { name: 'Anna Example', email: 'anna@example.org' }, subject: 'Lunch on Friday?', receivedAt: '2026-06-09T08:00:00+02:00',
    mailbox: 'me@gmx.de', unread: true, direct: true,
  }),
  record('mail_waiting', `${MAILBOX_B}-3`, {
    from: { email: 'office@example.com' }, replyAddress: { name: 'Front desk', email: 'desk@example.com' }, subject: 'AW: Invoice',
    receivedAt: '2026-06-09T09:30:00+02:00', mailbox: 'Me@Gmail.com', unread: false, direct: false,
  }),
];

describe('mail rules', () => {
  it('reads addresses the way the app does', () => {
    expect(parseRecipient('anna@example.org')).toEqual({ email: 'anna@example.org' });
    expect(parseRecipient('  Anna Example <anna@example.org> ')).toEqual({ name: 'Anna Example', email: 'anna@example.org' });
    expect(parseRecipient('"Example, Anna" <anna@example.org>')).toEqual({ name: 'Example, Anna', email: 'anna@example.org' });
    expect(parseRecipient('"Say \\"hi\\"" <a@b.co>')).toEqual({ name: 'Say "hi"', email: 'a@b.co' });
    expect(parseRecipient('<anna@example.org>')).toEqual({ email: 'anna@example.org' });
    for (const wrong of ['anna', 'anna@', '@x.org', 'a@b', 'a@.b.c', 'a@b.c.', 'a b@c.de', 'jörg@example.org', 'a@b@c.de',
      'Anna anna@example.org', 'Anna\n<anna@x.org>x', 'An<na <a@b.co>', 'Line\u0007 <a@b.co>']) {
      expect(parseRecipient(wrong), wrong).toBeNull();
    }
    expect(isSendableAddress('first.last+tag@sub.example.org')).toBe(true);
    expect(isSendableAddress('a,b@c.de')).toBe(false);
  });

  it('writes reply subjects like the app', () => {
    expect(replySubject('Lunch on Friday?')).toBe('Re: Lunch on Friday?');
    expect(replySubject('  Re: Lunch ')).toBe('Re: Lunch');
    expect(replySubject('AW: Rechnung')).toBe('AW: Rechnung');
    expect(replySubject('(No subject)')).toBe('Re:');
    expect(replySubject('')).toBe('Re:');
  });

  it('checks the shape of a draft', () => {
    expect(message(() => checkDraftEmail({ to: ['anna@example.org'], subject: 'Hi', body: 'Hello' }))).toBeNull();
    expect(message(() => checkDraftEmail({ replyTo: 'x', body: 'Hello' }))).toBeNull();
    expect(message(() => checkDraftEmail({ subject: 'Hi', body: 'Hello' }))).toBe('to is required unless replyTo is set.');
    expect(message(() => checkDraftEmail({ to: ['anna@example.org'], body: 'Hello' }))).toBe('subject is required unless replyTo is set.');
    expect(message(() => checkDraftEmail({ to: ['anna@example.org'], subject: 'Hi', body: '  \n ' }))).toBe('body is required.');
    expect(message(() => checkDraftEmail({ to: ['anna@example.org', 'nope'], subject: 'Hi', body: 'x' })))
      .toBe('to[1] is not an email address Life OS can send to.');
    expect(message(() => checkDraftEmail({ to: ['anna@example.org'], subject: 'Hi\r\nBcc: x@y.z', body: 'x' }))).toBe('subject must be one line.');
  });

  it('answers waiting mail from the mailbox it came to', () => {
    const draft = draftEmail({ replyTo: `${MAILBOX_A}-7`, body: 'Friday works.', note: ' Short and friendly. ' }, RECORDS, NOW);
    expect(draft).toEqual({
      mailbox: 'me@gmx.de', to: [{ name: 'Anna Example', email: 'anna@example.org' }], cc: [], subject: 'Re: Lunch on Friday?',
      body: 'Friday works.', replyTo: `${MAILBOX_A}-7`, note: 'Short and friendly.',
      createdAt: NOW.toISOString(), updatedAt: NOW.toISOString(),
    });
    // Reply-To wins over the sender; a stacked prefix is kept as it is; Cc never repeats To.
    const second = draftEmail({ replyTo: `${MAILBOX_B}-3`, body: 'Paid.', cc: ['desk@example.com', 'Boss <boss@example.com>'] }, RECORDS, NOW);
    expect(second).toMatchObject({
      mailbox: 'Me@Gmail.com', to: [{ name: 'Front desk', email: 'desk@example.com' }], cc: [{ name: 'Boss', email: 'boss@example.com' }],
      subject: 'AW: Invoice',
    });
  });

  it('sends new mail from the default mailbox or the one named', () => {
    expect(draftEmail({ to: ['anna@example.org'], subject: 'Hi', body: 'x' }, RECORDS, NOW).mailbox).toBe('Me@Gmail.com');
    expect(draftEmail({ to: ['anna@example.org'], subject: 'Hi', body: 'x', from: 'ME@gmx.de' }, RECORDS, NOW).mailbox).toBe('me@gmx.de');
    expect(message(() => draftEmail({ to: ['anna@example.org'], subject: 'Hi', body: 'x', from: 'other@example.org' }, RECORDS, NOW)))
      .toBe('No mailbox with the address other@example.org is shared. Use one get_waiting_mail lists.');
    expect(message(() => draftEmail({ replyTo: 'gone-1', body: 'x' }, RECORDS, NOW)))
      .toBe('No mail with id gone-1 waits for a reply. Use an id get_waiting_mail lists.');
    expect(message(() => draftEmail({ to: ['anna@example.org'], subject: 'Hi', body: 'x' }, [], NOW))).toContain('has not shared a mailbox');
  });

  it('is off until the user allows it', () => {
    expect(defaultPermissions().modules.mail).toBe('off');
  });
});

async function mcpClient(server: TestServer, accessToken: string): Promise<Client> {
  const client = new Client({ name: 'standard-test', version: '1.0.0' });
  await client.connect(new StreamableHTTPClientTransport(new URL(`${server.url}/mcp`), {
    requestInit: { headers: { Authorization: `Bearer ${accessToken}` } },
  }));
  return client;
}

const parse = (result: Awaited<ReturnType<Client['callTool']>>) =>
  JSON.parse((result.content as Array<{ type: string; text: string }>)[0]!.text);

describe('mail over MCP', () => {
  let server: TestServer;
  let device: string;

  beforeEach(async () => {
    server = await startServer();
    device = await devLogin(server);
  });
  afterEach(async () => server.close());

  it('reads waiting mail and queues drafts that reads show at once', async () => {
    const p = permissions();
    await setPermissions(server, device, { ...p, modules: { ...p.modules, mail: 'readWrite' } });
    const { tokens } = await connectClient(server, device, ['mail:write']);
    const client = await mcpClient(server, tokens.access_token);

    const missing = await client.callTool({ name: 'get_waiting_mail', arguments: {} });
    expect(missing.isError).toBe(true);
    expect(parse(missing).error).toContain('has not shared a mailbox');

    const upload = await json(`${server.url}/v1/bridge/mirror`, {
      method: 'POST', token: device,
      body: JSON.stringify({
        timeZoneIdentifier: 'Europe/Berlin', replaceModules: ['mail'],
        upserts: RECORDS.map((r) => ({ module: r.module, kind: r.kind, id: r.id, updatedAt: r.updatedAt, payload: r.payload })),
      }),
    });
    expect(upload.body.rejected).toEqual([]);

    const waiting = parse(await client.callTool({ name: 'get_waiting_mail', arguments: { limit: 1 } }));
    expect(waiting.total).toBe(2);
    expect(waiting.mailboxes.map((m: { address: string }) => m.address)).toEqual(['Me@Gmail.com', 'me@gmx.de']);
    expect(waiting.messages.map((m: { id: string }) => m.id)).toEqual([`${MAILBOX_B}-3`]);
    expect(waiting.drafts).toEqual([]);

    const refused = await client.callTool({ name: 'draft_email', arguments: { to: ['nope'], subject: 'Hi', body: 'x' } });
    expect(refused.isError).toBe(true);

    const queued = parse(await client.callTool({ name: 'draft_email', arguments: { replyTo: `${MAILBOX_A}-7`, body: 'Friday works.' } }));
    expect(queued.status).toBe('queued');
    expect(queued.id).toMatch(/^[0-9A-F-]{36}$/);
    const after = parse(await client.callTool({ name: 'get_waiting_mail', arguments: {} }));
    expect(after.drafts).toHaveLength(1);
    expect(after.drafts[0]).toMatchObject({ id: queued.id, replyTo: `${MAILBOX_A}-7`, subject: 'Re: Lunch on Friday?', mailbox: 'me@gmx.de' });
    expect(after.messages.find((m: { id: string }) => m.id === `${MAILBOX_A}-7`).draftId).toBe(queued.id);

    const queue = await json(`${server.url}/v1/bridge/commands`, { token: device });
    expect(queue.body.commands.map((c: { toolName: string; status: string; module: string; assignedEntityID: string }) =>
      [c.toolName, c.status, c.module, c.assignedEntityID])).toEqual([['draft_email', 'pending', 'mail', queued.id]]);
    await client.close();
  });

  it('is unavailable while Mail is off', async () => {
    await setPermissions(server, device, permissions());
    const { tokens } = await connectClient(server, device, ['mail:write']);
    const client = await mcpClient(server, tokens.access_token);
    const refused = await client.callTool({ name: 'get_waiting_mail', arguments: {} });
    expect(refused.isError).toBe(true);
    expect(parse(refused).error).toBe('Claude has no access to Mail.');
    await client.close();
  });

  it('needs the mail scope', async () => {
    const p = permissions();
    await setPermissions(server, device, { ...p, modules: { ...p.modules, mail: 'readWrite' } });
    const { tokens } = await connectClient(server, device, ['tasks:write']);
    const client = await mcpClient(server, tokens.access_token);
    const names = (await client.listTools()).tools.map((t) => t.name);
    expect(names).not.toContain('get_waiting_mail');
    expect(names).not.toContain('draft_email');
    await client.close();
  });
});
