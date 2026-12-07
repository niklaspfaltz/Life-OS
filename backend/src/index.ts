import { createApp } from './app.js';
import { appleVerifier } from './auth/device.js';
import { loadConfig } from './config.js';
import { openDatabase } from './db.js';
import { loadCatalog } from './lib/catalog.js';

const config = loadConfig();
const db = openDatabase(config.DATABASE_PATH);
const catalog = config.TOOL_CATALOG_PATH ? loadCatalog(config.TOOL_CATALOG_PATH) : loadCatalog();

const { app, store } = createApp({
  config,
  db,
  catalog,
  ...(config.APPLE_BUNDLE_ID ? { apple: appleVerifier(config.APPLE_BUNDLE_ID) } : {}),
  apns: config.apns,
  appAttest: config.appAttest,
});

const housekeeping = setInterval(() => store.prune(), 60 * 60 * 1000);
housekeeping.unref();

const server = app.listen(config.PORT, () => {
  console.log(`STANDARD backend listening on :${config.PORT} (${config.publicBaseUrl.origin})`);
  if (!config.apns) console.warn('APNs is not configured: Claude requests reach the app when it next opens.');
  if (!config.appAttest) console.warn('APP_ATTEST is off: any client with a valid Apple sign-in can open a session.');
  else console.log(`App Attest: ${config.appAttest.mode} for ${config.appAttest.appId}`);
  if (config.devAuth) console.warn('DEV_AUTH is enabled: development sign-in is available. Never enable this in production.');
});

function shutdown() {
  server.close(() => {
    db.close();
    process.exit(0);
  });
}
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
