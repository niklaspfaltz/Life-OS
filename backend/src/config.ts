import { z } from 'zod';
import { X509Certificate } from 'node:crypto';
import { APPLE_APP_ATTESTATION_ROOT_CA } from './attest/appleRoot.js';
import type { AppAttestConfig } from './attest/service.js';
import { normalisePrivateKey, type ApnsConfig } from './push/notifier.js';

/** All configuration comes from environment variables. See `.env.example`. */

const base64Key = z
  .string()
  .refine((v) => Buffer.from(v, 'base64').length === 32, 'must be 32 random bytes, base64-encoded (openssl rand -base64 32)');

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(8787),
  /**
   * Public origin of this server, e.g. https://api.example.com (used for OAuth issuer and MCP
   * resource). On Vercel it defaults to the project's production domain.
   */
  PUBLIC_BASE_URL: z.url().optional(),
  /** Postgres server, e.g. Neon's pooled connection string. Without it the server uses DATABASE_PATH. */
  DATABASE_URL: z.string().regex(/^postgres(ql)?:\/\//, 'must be a postgres:// URL').optional(),
  /** Directory of the embedded Postgres database (PGlite) when DATABASE_URL is not set. */
  DATABASE_PATH: z.string().min(1).default('./data/pglite'),
  /** Encrypts mirrored records, queued commands and push tokens at rest (AES-256-GCM). */
  DATA_ENCRYPTION_KEY: base64Key,
  /** Audience of Sign in with Apple identity tokens (the app's bundle identifier). */
  APPLE_BUNDLE_ID: z.string().min(1).optional(),
  /**
   * Personal server: the first device claims it and signs in with an account key, no Apple
   * account needed. Defaults to on when APPLE_BUNDLE_ID is not set.
   */
  OWNER_SIGN_IN: z.enum(['0', '1']).optional(),
  /**
   * Shared server: anyone with the app can create an account here, each with its own account
   * key. Needs owner sign-in, because accounts sign in again with that key.
   */
  OPEN_SIGN_UP: z.enum(['0', '1']).default('0'),
  /** Shared server: how many accounts may be created per day, for the whole server. */
  SIGN_UP_DAILY_LIMIT: z.coerce.number().int().min(1).max(100_000).default(50),
  /** Development only: allows POST /v1/auth/dev without Apple. Refused when NODE_ENV=production. */
  DEV_AUTH: z.enum(['0', '1']).default('0'),
  /** Number of reverse proxies in front of the server (Express "trust proxy"); 1 on Vercel. */
  TRUST_PROXY: z.coerce.number().int().min(0).optional(),
  /** Secret of the scheduled housekeeping call (GET /internal/prune); Vercel Cron sends it. */
  CRON_SECRET: z.string().min(16).optional(),
  /** Set by Vercel. */
  VERCEL: z.string().optional(),
  VERCEL_PROJECT_PRODUCTION_URL: z.string().min(1).optional(),
  TOOL_CATALOG_PATH: z.string().min(1).optional(),
  /** APNs auth key (Apple Developer → Keys, with Apple Push Notifications service). All three or none. */
  APNS_KEY_ID: z.string().min(1).optional(),
  APNS_TEAM_ID: z.string().min(1).optional(),
  /** Contents of the .p8 file: PEM (newlines may be written as \n) or base64 of the file. */
  APNS_PRIVATE_KEY: z.string().min(1).optional(),
  /** Push topic; defaults to APPLE_BUNDLE_ID. */
  APNS_TOPIC: z.string().min(1).optional(),
  /** Apple Developer Team ID (App Attest app identity); defaults to APNS_TEAM_ID. */
  APPLE_TEAM_ID: z.string().regex(/^[A-Z0-9]{10}$/, 'must be the 10-character Team ID').optional(),
  /** App Attest: off, optional (verify when the app sends it) or required. */
  APP_ATTEST: z.enum(['off', 'optional', 'required']).default('off'),
  /** Accept attestations from development-signed builds (Xcode installs). */
  APP_ATTEST_ALLOW_DEVELOPMENT: z.enum(['0', '1']).default('0'),
  /** PEM override of Apple's App Attestation root CA; the bundled one is used otherwise. */
  APP_ATTEST_ROOT_CA: z.string().min(1).optional(),
});

export type Config = Omit<z.infer<typeof schema>, 'TRUST_PROXY'> & {
  TRUST_PROXY: number;
  publicBaseUrl: URL;
  mcpUrl: URL;
  devAuth: boolean;
  ownerSignIn: boolean;
  openSignUp: boolean;
  apns: ApnsConfig | null;
  appAttest: AppAttestConfig | null;
};

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  // An empty value (`APPLE_BUNDLE_ID=` in a copied .env.example) counts as not set.
  const parsed = schema.safeParse(Object.fromEntries(Object.entries(env).filter(([, value]) => value !== '')));
  if (!parsed.success) {
    const issues = parsed.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('\n  ');
    throw new Error(`Invalid configuration:\n  ${issues}`);
  }
  const config = parsed.data;
  const base = config.PUBLIC_BASE_URL ?? (config.VERCEL_PROJECT_PRODUCTION_URL ? `https://${config.VERCEL_PROJECT_PRODUCTION_URL}` : undefined);
  if (!base) throw new Error('Invalid configuration:\n  PUBLIC_BASE_URL: required (the public origin of this server)');
  const publicBaseUrl = new URL(base);
  const ownerSignIn = config.OWNER_SIGN_IN ? config.OWNER_SIGN_IN === '1' : !config.APPLE_BUNDLE_ID;
  if (config.NODE_ENV === 'production') {
    if (config.DEV_AUTH === '1') throw new Error('DEV_AUTH must not be enabled in production.');
    if (publicBaseUrl.protocol !== 'https:') throw new Error('PUBLIC_BASE_URL must use https in production.');
    if (!config.APPLE_BUNDLE_ID && !ownerSignIn) throw new Error('Turn on a way to sign in: APPLE_BUNDLE_ID (Sign in with Apple) or OWNER_SIGN_IN=1.');
  }
  // Owner sign-in has no attestation step, so it cannot keep a "required" promise.
  if (ownerSignIn && config.APP_ATTEST === 'required') throw new Error('APP_ATTEST=required cannot be combined with OWNER_SIGN_IN.');
  const openSignUp = config.OPEN_SIGN_UP === '1';
  if (openSignUp && !ownerSignIn) throw new Error('OPEN_SIGN_UP=1 needs owner sign-in (OWNER_SIGN_IN=1): accounts sign in again with their account key.');
  return {
    ...config,
    TRUST_PROXY: config.TRUST_PROXY ?? (config.VERCEL ? 1 : 0),
    publicBaseUrl,
    mcpUrl: new URL('/mcp', publicBaseUrl),
    devAuth: config.DEV_AUTH === '1',
    ownerSignIn,
    openSignUp,
    apns: apnsConfig(config),
    appAttest: appAttestConfig(config),
  };
}

function appAttestConfig(config: z.infer<typeof schema>): AppAttestConfig | null {
  if (config.APP_ATTEST === 'off') return null;
  const teamId = config.APPLE_TEAM_ID ?? config.APNS_TEAM_ID;
  if (!teamId || !config.APPLE_BUNDLE_ID) throw new Error('APP_ATTEST needs APPLE_TEAM_ID (or APNS_TEAM_ID) and APPLE_BUNDLE_ID.');
  let rootPem = APPLE_APP_ATTESTATION_ROOT_CA;
  if (config.APP_ATTEST_ROOT_CA) {
    // PEM (newlines may be written as \n) or base64 of the PEM file.
    const raw = config.APP_ATTEST_ROOT_CA.replace(/\\n/g, '\n').trim();
    rootPem = raw.startsWith('-----BEGIN') ? raw : Buffer.from(raw, 'base64').toString('utf8').trim();
    try {
      if (!new X509Certificate(rootPem).ca) throw new Error('not a CA certificate');
    } catch (error) {
      throw new Error(`APP_ATTEST_ROOT_CA is not a usable certificate: ${(error as Error).message}`);
    }
  }
  return {
    mode: config.APP_ATTEST,
    appId: `${teamId}.${config.APPLE_BUNDLE_ID}`,
    allowDevelopment: config.APP_ATTEST_ALLOW_DEVELOPMENT === '1',
    rootPem,
  };
}

function apnsConfig(config: z.infer<typeof schema>): ApnsConfig | null {
  const parts = [config.APNS_KEY_ID, config.APNS_TEAM_ID, config.APNS_PRIVATE_KEY];
  if (parts.every((part) => part === undefined)) return null;
  if (parts.some((part) => part === undefined)) throw new Error('Set APNS_KEY_ID, APNS_TEAM_ID and APNS_PRIVATE_KEY together, or none of them.');
  const topic = config.APNS_TOPIC ?? config.APPLE_BUNDLE_ID;
  if (!topic) throw new Error('Push needs APNS_TOPIC or APPLE_BUNDLE_ID (the app bundle identifier).');
  return { keyId: config.APNS_KEY_ID!, teamId: config.APNS_TEAM_ID!, privateKeyPem: normalisePrivateKey(config.APNS_PRIVATE_KEY!), topic };
}
