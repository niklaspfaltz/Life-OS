import express, { type Request, type Response, type Router } from 'express';
import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StreamableHTTPServerTransport } from '@modelcontextprotocol/sdk/server/streamableHttp.js';
import { requireBearerAuth } from '@modelcontextprotocol/sdk/server/auth/middleware/bearerAuth.js';
import { getOAuthProtectedResourceMetadataUrl } from '@modelcontextprotocol/sdk/server/auth/router.js';
import type { OAuthTokenVerifier } from '@modelcontextprotocol/sdk/server/auth/provider.js';
import {
  CallToolRequestSchema, GetPromptRequestSchema, ListPromptsRequestSchema, ListToolsRequestSchema, type Tool,
} from '@modelcontextprotocol/sdk/types.js';
import type { Mirror } from '../bridge/mirror.js';
import { availableTools, type ToolCatalog } from '../lib/catalog.js';
import { RateLimiter } from '../lib/rateLimit.js';
import { scopesAllow } from '../lib/scopes.js';
import type { DB } from '../db.js';
import type { Store } from '../store.js';
import { executeExternalTool } from './executor.js';
import { getPrompt, promptsFor } from './prompts.js';

/**
 * Remote MCP server (Streamable HTTP, stateless). A fresh server instance per request lists
 * only the tools this connection may use right now: OAuth scopes ∩ in-app permissions. Its
 * prompts follow the same tools: a prompt is listed only when the connection has its tools.
 */

const INSTRUCTIONS = `Life OS is the user's personal life operating system (calendar, tasks, habits, journal, health, collections, notes, goals, focus, free time, mail).
- Data comes from what the Life OS app has synced; mention when something may be out of date.
- Write tools queue a change that the app applies on the user's device. Daily plans and Apple Calendar changes wait for the user's confirmation.
- Nothing can be deleted directly: request_deletion asks the user to approve the deletion inside Life OS.
- Mail: you see who wrote and the subject, never the text, and you cannot send. draft_email leaves a draft in Life OS that the user checks and sends.
- Free time: calendar entries and focus sessions count by themselves. Log with log_free_time only what the user told you they did with the rest of the day.
- Health data is recorded by Apple Health and is not medical advice. Collector prices are recorded purchase prices, not market values.
- Times are ISO 8601 with an offset; use the user's time zone reported by the tools.`;

export interface McpDeps {
  db: DB;
  store: Store;
  mirror: Mirror;
  catalog: ToolCatalog;
  verifier: OAuthTokenVerifier;
  resourceUrl: URL;
  version: string;
}

async function toolsFor(deps: McpDeps, userId: string, scopes: readonly string[]): Promise<Tool[]> {
  const permissions = await deps.store.getPermissions(userId);
  if (!permissions.externalAccessEnabled) return [];
  return availableTools(deps.catalog, permissions)
    .filter((tool) => (tool.module ? scopesAllow(scopes, tool.module, tool.access) : scopes.some((s) => s.endsWith(':write'))))
    .map((tool) => ({
      name: tool.name,
      description: tool.description,
      inputSchema: tool.inputSchema as Tool['inputSchema'],
      annotations: {
        readOnlyHint: tool.access === 'read',
        destructiveHint: false,
        idempotentHint: tool.access === 'read',
        openWorldHint: false,
      },
    }));
}

export function buildMcpServer(deps: McpDeps, userId: string, clientName: string, scopes: readonly string[]): Server {
  const server = new Server(
    { name: 'standard', title: 'Life OS', version: deps.version },
    { capabilities: { tools: {}, prompts: {} }, instructions: INSTRUCTIONS },
  );
  const toolNames = async () => new Set((await toolsFor(deps, userId, scopes)).map((tool) => tool.name));
  server.setRequestHandler(ListToolsRequestSchema, async () => ({ tools: await toolsFor(deps, userId, scopes) }));
  server.setRequestHandler(ListPromptsRequestSchema, async () => ({ prompts: promptsFor(await toolNames()) }));
  server.setRequestHandler(GetPromptRequestSchema, async (request) =>
    getPrompt(await toolNames(), request.params.name, request.params.arguments));
  server.setRequestHandler(CallToolRequestSchema, async (request) => {
    const outcome = await executeExternalTool(
      { userId, clientName, scopes, store: deps.store, mirror: deps.mirror, catalog: deps.catalog, now: new Date(deps.store.now()) },
      request.params.name,
      request.params.arguments ?? {},
    );
    return {
      content: [{ type: 'text', text: JSON.stringify(outcome.result, null, 2) }],
      structuredContent: outcome.result,
      isError: outcome.isError,
    };
  });
  return server;
}

export function mcpRouter(deps: McpDeps): Router {
  const router = express.Router();
  const limiter = new RateLimiter(deps.db, 'mcp', { capacity: 120, refillPerMinute: 120 }, deps.store.now);
  const auth = requireBearerAuth({
    verifier: deps.verifier,
    resourceMetadataUrl: getOAuthProtectedResourceMetadataUrl(deps.resourceUrl),
    expectedResource: deps.resourceUrl,
  });

  router.post('/', auth, express.json({ limit: '1mb' }), async (req: Request, res: Response) => {
    const info = req.auth!;
    const userId = String(info.extra?.userId ?? '');
    const clientName = String(info.extra?.clientName ?? 'Claude client');
    if (!(await limiter.take(userId))) {
      res.status(429).json({ jsonrpc: '2.0', error: { code: -32000, message: 'Too many requests' }, id: null });
      return;
    }
    const server = buildMcpServer(deps, userId, clientName, info.scopes);
    const transport = new StreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
    res.on('close', () => {
      void transport.close();
      void server.close();
    });
    try {
      await server.connect(transport);
      await transport.handleRequest(req, res, req.body);
    } catch (error) {
      console.error('MCP request failed', error);
      if (!res.headersSent) res.status(500).json({ jsonrpc: '2.0', error: { code: -32603, message: 'Internal server error' }, id: null });
    }
  });

  // Stateless server: no server-initiated streams or sessions.
  const notAllowed = (_req: Request, res: Response) => {
    res.status(405).set('Allow', 'POST').json({ jsonrpc: '2.0', error: { code: -32000, message: 'Method not allowed.' }, id: null });
  };
  router.get('/', auth, notAllowed);
  router.delete('/', auth, notAllowed);
  return router;
}
