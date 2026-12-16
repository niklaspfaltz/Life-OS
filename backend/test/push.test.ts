import { generateKeyPairSync } from 'node:crypto';
import { createServer as createHttp2Server } from 'node:http2';
import type { AddressInfo } from 'node:net';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { decodeProtectedHeader, importSPKI, jwtVerify } from 'jose';
import { loadConfig } from '../src/config.js';
import { http2Transport, normalisePrivateKey, type ApnsConfig, type PushRequest, type PushResponse } from '../src/push/notifier.js';
import { TEST_KEY, devLogin, json, startServer, type TestServer } from './helpers.js';

const DEVICE_TOKEN = 'ab'.repeat(32);
const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const PRIVATE_PEM = privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
const PUBLIC_PEM = publicKey.export({ type: 'spki', format: 'pem' }).toString();
const APNS: ApnsConfig = { keyId: 'KEY1234567', teamId: 'TEAM123456', privateKeyPem: PRIVATE_PEM, topic: 'com.example.standard' };

class FakeTransport {
  requests: PushRequest[] = [];
  responses: PushResponse[] = [];
  async send(request: PushRequest): Promise<PushResponse> {
    this.requests.push(request);
    return this.responses.shift() ?? { status: 200 };
  }
}

const enqueue = (server: TestServer, userId: string) =>
  server.mirror.enqueue(userId, {
    toolName: 'create_task', module: 'tasks', access: 'create', arguments: { title: 'x' }, assignedEntityID: null,
    targetKind: 'task', clientName: 'Claude', status: 'pending',
  });

describe('push for Claude requests', () => {
  let server: TestServer;
  afterEach(async () => server?.close());

  it('stores the device token per user and reports push status', async () => {
    server = await startServer();
    const token = await devLogin(server);
    expect((await json(`${server.url}/v1/bridge/push-token`, { method: 'PUT', token, body: JSON.stringify({ token: 'xyz', environment: 'production' }) })).status).toBe(400);
    expect((await json(`${server.url}/v1/bridge/push-token`, { method: 'PUT', body: JSON.stringify({ token: DEVICE_TOKEN, environment: 'production' }) })).status).toBe(401);
    const put = await json(`${server.url}/v1/bridge/push-token`, { method: 'PUT', token, body: JSON.stringify({ token: DEVICE_TOKEN, environment: 'development' }) });
    expect(put.status).toBe(200);
    expect(put.body).toEqual({ pushEnabled: false });
    const status = await json(`${server.url}/v1/bridge/status`, { token });
    expect(status.body).toMatchObject({ pushEnabled: false, pushRegistered: true });
    // The token is sealed at rest.
    const stored = (await server.store.db.one<{ token_sealed: string }>('SELECT token_sealed FROM push_tokens'))!;
    expect(stored.token_sealed).not.toContain(DEVICE_TOKEN);
    const other = await devLogin(server, 'device-0000002');
    expect((await json(`${server.url}/v1/bridge/status`, { token: other })).body.pushRegistered).toBe(false);
    expect((await json(`${server.url}/v1/bridge/push-token`, { method: 'DELETE', token })).status).toBe(204);
    expect((await json(`${server.url}/v1/bridge/status`, { token })).body.pushRegistered).toBe(false);
  });

  it('sends one background push per burst of commands, signed with the APNs key', async () => {
    const transport = new FakeTransport();
    server = await startServer({ apns: APNS, pushTransport: transport, pushDebounceMs: 20 });
    const token = await devLogin(server);
    await json(`${server.url}/v1/bridge/push-token`, { method: 'PUT', token, body: JSON.stringify({ token: DEVICE_TOKEN, environment: 'development' }) });
    const userId = (await server.store.sessionUser(token))!;
    // Control only the debounce window. Signing and database I/O can take longer on busy runners.
    const flush = vi.spyOn(server.push, 'flush');
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout'] });
    try {
      await Promise.all([enqueue(server, userId), enqueue(server, userId), enqueue(server, userId)]);
      expect(flush).not.toHaveBeenCalled();
      vi.advanceTimersByTime(20);
      expect(flush).toHaveBeenCalledTimes(1);
    } finally {
      vi.useRealTimers();
    }
    await expect(flush.mock.results[0]!.value).resolves.toBe('sent');
    expect(transport.requests).toHaveLength(1);
    const request = transport.requests[0]!;
    expect(request.origin).toBe('https://api.sandbox.push.apple.com');
    expect(request.path).toBe(`/3/device/${DEVICE_TOKEN}`);
    expect(request.headers).toMatchObject({ 'apns-push-type': 'background', 'apns-priority': '5', 'apns-topic': APNS.topic });
    expect(JSON.parse(request.body)).toEqual({ aps: { 'content-available': 1 }, standard: 'commands' });
    const jwt = request.headers.authorization!.replace(/^bearer /, '');
    expect(decodeProtectedHeader(jwt)).toMatchObject({ alg: 'ES256', kid: APNS.keyId });
    const verified = await jwtVerify(jwt, await importSPKI(PUBLIC_PEM, 'ES256'), { issuer: APNS.teamId, currentDate: new Date(server.clock.now) });
    expect(verified.payload.iat).toBe(Math.floor(server.clock.now / 1000));
  });

  it('reuses the provider token for 40 minutes and drops device tokens APNs rejects', async () => {
    const transport = new FakeTransport();
    server = await startServer({ apns: APNS, pushTransport: transport });
    const token = await devLogin(server);
    await json(`${server.url}/v1/bridge/push-token`, { method: 'PUT', token, body: JSON.stringify({ token: DEVICE_TOKEN, environment: 'production' }) });
    const userId = (await server.store.sessionUser(token))!;
    expect(await server.push.flush(userId)).toBe('sent');
    expect(await server.push.flush(userId)).toBe('sent');
    expect(transport.requests[0]!.origin).toBe('https://api.push.apple.com');
    expect(transport.requests[1]!.headers.authorization).toBe(transport.requests[0]!.headers.authorization);
    server.clock.now += 41 * 60 * 1000;
    transport.responses.push({ status: 410, reason: 'Unregistered' });
    expect(await server.push.flush(userId)).toBe('token_removed');
    expect(transport.requests[2]!.headers.authorization).not.toBe(transport.requests[0]!.headers.authorization);
    expect(await server.push.hasToken(userId)).toBe(false);
    expect(await server.push.flush(userId)).toBe('no_token');
  });

  it('does nothing without APNs configuration', async () => {
    const transport = new FakeTransport();
    server = await startServer({ pushTransport: transport, pushDebounceMs: 5 });
    const token = await devLogin(server);
    await json(`${server.url}/v1/bridge/push-token`, { method: 'PUT', token, body: JSON.stringify({ token: DEVICE_TOKEN, environment: 'production' }) });
    const userId = (await server.store.sessionUser(token))!;
    await enqueue(server, userId);
    await new Promise((resolve) => setTimeout(resolve, 30));
    expect(await server.push.flush(userId)).toBe('disabled');
    expect(transport.requests).toHaveLength(0);
  });

  it('removes the token with the account', async () => {
    server = await startServer();
    const token = await devLogin(server);
    await json(`${server.url}/v1/bridge/push-token`, { method: 'PUT', token, body: JSON.stringify({ token: DEVICE_TOKEN, environment: 'production' }) });
    expect((await json(`${server.url}/v1/account`, { method: 'DELETE', token })).status).toBe(204);
    expect(await server.store.db.one('SELECT COUNT(*) AS n FROM push_tokens')).toEqual({ n: 0 });
  });
});

describe('APNs configuration', () => {
  const base = { PUBLIC_BASE_URL: 'http://localhost:8787', DATA_ENCRYPTION_KEY: TEST_KEY };

  it('is off unless all key settings are present', () => {
    expect(loadConfig(base).apns).toBeNull();
    expect(() => loadConfig({ ...base, APNS_KEY_ID: 'K' })).toThrow(/together/);
    expect(() => loadConfig({ ...base, APNS_KEY_ID: 'K', APNS_TEAM_ID: 'T', APNS_PRIVATE_KEY: PRIVATE_PEM })).toThrow(/APNS_TOPIC or APPLE_BUNDLE_ID/);
    const config = loadConfig({ ...base, APNS_KEY_ID: 'K', APNS_TEAM_ID: 'T', APNS_PRIVATE_KEY: PRIVATE_PEM, APPLE_BUNDLE_ID: 'com.example.standard' });
    expect(config.apns).toMatchObject({ keyId: 'K', teamId: 'T', topic: 'com.example.standard' });
  });

  it('accepts the key file with escaped newlines or base64-encoded', () => {
    expect(normalisePrivateKey(PRIVATE_PEM.replace(/\n/g, '\\n'))).toBe(PRIVATE_PEM.trim());
    expect(normalisePrivateKey(Buffer.from(PRIVATE_PEM).toString('base64'))).toBe(PRIVATE_PEM.trim());
    expect(() => normalisePrivateKey('not a key')).toThrow(/p8/);
  });
});

describe('HTTP/2 transport', () => {
  it('posts the request and reads the status and APNs reason', async () => {
    const received: Array<{ headers: Record<string, unknown>; body: string }> = [];
    const h2 = createHttp2Server();
    h2.on('stream', (stream, headers) => {
      let body = '';
      stream.setEncoding('utf8');
      stream.on('data', (chunk: string) => { body += chunk; });
      stream.on('end', () => {
        received.push({ headers: { ...headers }, body });
        stream.respond({ ':status': 400, 'content-type': 'application/json' });
        stream.end(JSON.stringify({ reason: 'BadDeviceToken' }));
      });
    });
    await new Promise<void>((resolve) => h2.listen(0, '127.0.0.1', resolve));
    try {
      const origin = `http://127.0.0.1:${(h2.address() as AddressInfo).port}`;
      const response = await http2Transport().send({
        origin, path: `/3/device/${DEVICE_TOKEN}`, headers: { 'apns-push-type': 'background', authorization: 'bearer x' }, body: '{"aps":{}}',
      });
      expect(response).toEqual({ status: 400, reason: 'BadDeviceToken' });
      expect(received[0]!.headers).toMatchObject({ ':method': 'POST', ':path': `/3/device/${DEVICE_TOKEN}`, 'apns-push-type': 'background' });
      expect(received[0]!.body).toBe('{"aps":{}}');
    } finally {
      await new Promise<void>((resolve) => h2.close(() => resolve()));
    }
  });
});
