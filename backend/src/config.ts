import { z } from 'zod';
import { normalisePrivateKey, type ApnsConfig } from './push/notifier.js';

/** All configuration comes from environment variables. See `.env.example`. */

const base64Key = z
  .string()
  .refine((v) => Buffer.from(v, 'base64').length === 32, 'must be 32 random bytes, base64-encoded (openssl rand -base64 32)');

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(8787),
  /** Public origin of this server, e.g. https://api.example.com (used for OAuth issuer and MCP resource). */
  PUBLIC_BASE_URL: z.url(),
  DATABASE_PATH: z.string().min(1).default('./data/standard.sqlite'),
  /** Encrypts mirrored records, queued commands and conversations at rest (AES-256-GCM). */
  DATA_ENCRYPTION_KEY: base64Key,
  /** Optional: without it the in-app assistant endpoints answer 503. */
  ANTHROPIC_API_KEY: z.string().min(1).optional(),
  ANTHROPIC_MODEL: z.string().min(1).default('claude-opus-5-5'),
  ASSISTANT_EFFORT: z.enum(['low', 'medium', 'high', 'xhigh', 'max']).default('medium'),
  ASSISTANT_MAX_TOKENS: z.coerce.number().int().min(1024).max(64000).default(16000),
  /** Audience of Sign in with Apple identity tokens (the app's bundle identifier). */
  APPLE_BUNDLE_ID: z.string().min(1).optional(),
  /** Development only: allows POST /v1/auth/dev without Apple. Refused when NODE_ENV=production. */
  DEV_AUTH: z.enum(['0', '1']).default('0'),
  /** Number of reverse proxies in front of the server (Express "trust proxy"). */
  TRUST_PROXY: z.coerce.number().int().min(0).default(0),
  TOOL_CATALOG_PATH: z.string().min(1).optional(),
  /** APNs auth key (Apple Developer → Keys, with Apple Push Notifications service). All three or none. */
  APNS_KEY_ID: z.string().min(1).optional(),
  APNS_TEAM_ID: z.string().min(1).optional(),
  /** Contents of the .p8 file: PEM (newlines may be written as \n) or base64 of the file. */
  APNS_PRIVATE_KEY: z.string().min(1).optional(),
  /** Push topic; defaults to APPLE_BUNDLE_ID. */
  APNS_TOPIC: z.string().min(1).optional(),
});

export type Config = z.infer<typeof schema> & { publicBaseUrl: URL; mcpUrl: URL; devAuth: boolean; apns: ApnsConfig | null };

export function loadConfig(env: NodeJS.ProcessEnv = process.env): Config {
  const parsed = schema.safeParse(env);
  if (!parsed.success) {
    const issues = parsed.error.issues.map((i) => `${i.path.join('.')}: ${i.message}`).join('\n  ');
    throw new Error(`Invalid configuration:\n  ${issues}`);
  }
  const config = parsed.data;
  const publicBaseUrl = new URL(config.PUBLIC_BASE_URL);
  if (config.NODE_ENV === 'production') {
    if (config.DEV_AUTH === '1') throw new Error('DEV_AUTH must not be enabled in production.');
    if (publicBaseUrl.protocol !== 'https:') throw new Error('PUBLIC_BASE_URL must use https in production.');
    if (!config.APPLE_BUNDLE_ID) throw new Error('APPLE_BUNDLE_ID is required in production.');
  }
  return {
    ...config,
    publicBaseUrl,
    mcpUrl: new URL('/mcp', publicBaseUrl),
    devAuth: config.DEV_AUTH === '1',
    apns: apnsConfig(config),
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
