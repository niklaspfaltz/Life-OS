import type { IncomingMessage, ServerResponse } from 'node:http';
import { attachDatabasePool } from '@vercel/functions/db-connections';
import type { Express } from 'express';
import { createApp } from './app.js';
import { appleVerifier } from './auth/device.js';
import { loadConfig } from './config.js';
import { openDatabase } from './db.js';
import { loadCatalog } from './lib/catalog.js';

/**
 * Vercel function entry (see api/index.js and vercel.json). An instance builds the app and its
 * database pool on its first request and reuses them while it lives. Everything that must
 * outlive an instance is in Postgres: sessions, OAuth state, the mirror, the command queue and
 * rate limits. Housekeeping runs from Vercel Cron (GET /internal/prune).
 */

let starting: Promise<Express> | null = null;

async function start(): Promise<Express> {
  const config = loadConfig();
  if (!config.DATABASE_URL) throw new Error('DATABASE_URL is required on Vercel (the file system does not persist).');
  // Idle connections are closed before Vercel suspends the instance.
  const db = await openDatabase({ url: config.DATABASE_URL, onPool: attachDatabasePool });
  const catalog = config.TOOL_CATALOG_PATH ? loadCatalog(config.TOOL_CATALOG_PATH) : loadCatalog();
  return createApp({
    config,
    db,
    catalog,
    ...(config.APPLE_BUNDLE_ID ? { apple: appleVerifier(config.APPLE_BUNDLE_ID) } : {}),
    apns: config.apns,
    appAttest: config.appAttest,
  }).app;
}

export default async function handler(req: IncomingMessage, res: ServerResponse): Promise<void> {
  starting ??= start().catch((error: unknown) => {
    starting = null;
    throw error;
  });
  let app: Express;
  try {
    app = await starting;
  } catch (error) {
    console.error('STANDARD backend could not start', error);
    res.statusCode = 503;
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify({ error: 'unavailable' }));
    return;
  }
  app(req as Parameters<Express>[0], res as Parameters<Express>[1]);
}
