import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import {
  AI_MODULES, isAIModule, levelAllows, levelFor,
  type AIAccess, type AIModule, type ClaudePermissions,
} from './permissions.js';

/**
 * The shared tool catalog (`shared/tool-catalog.json`). The same file is bundled into the
 * iOS app (StandardCore) so the device-side authorizer and the MCP server agree on tool names, schemas and the module each tool belongs to.
 */

export type JSONSchema = Record<string, unknown>;

export interface ToolDefinition {
  name: string;
  /** `null` only for `request_deletion`, whose module follows from `entityType`. */
  module: AIModule | null;
  access: AIAccess;
  description: string;
  inputSchema: JSONSchema;
}

export interface ToolCatalog {
  version: number;
  modules: AIModule[];
  entityModules: Record<string, AIModule>;
  tools: ToolDefinition[];
}

/** `npm run build` copies the catalog next to the compiled code (dist/tool-catalog.json) for deployments without the repository. */
const BUNDLED_CATALOG_PATH = fileURLToPath(new URL('../tool-catalog.json', import.meta.url));
export const DEFAULT_CATALOG_PATH = existsSync(BUNDLED_CATALOG_PATH)
  ? BUNDLED_CATALOG_PATH
  : fileURLToPath(new URL('../../../shared/tool-catalog.json', import.meta.url));

export function loadCatalog(path: string = DEFAULT_CATALOG_PATH): ToolCatalog {
  return parseCatalog(JSON.parse(readFileSync(path, 'utf8')));
}

export function parseCatalog(raw: unknown): ToolCatalog {
  const value = raw as Partial<ToolCatalog>;
  if (!value || !Array.isArray(value.tools) || !Array.isArray(value.modules) || typeof value.entityModules !== 'object') {
    throw new Error('Invalid tool catalog');
  }
  for (const module of value.modules) {
    if (!isAIModule(module)) throw new Error(`Unknown module in catalog: ${String(module)}`);
  }
  const names = new Set<string>();
  for (const tool of value.tools) {
    if (names.has(tool.name)) throw new Error(`Duplicate tool ${tool.name}`);
    names.add(tool.name);
    if (tool.module !== null && !isAIModule(tool.module)) throw new Error(`Tool ${tool.name} has unknown module`);
    if (tool.module === null && tool.access !== 'delete') throw new Error(`Tool ${tool.name} needs a module`);
  }
  return value as ToolCatalog;
}

export function toolNamed(catalog: ToolCatalog, name: string): ToolDefinition | undefined {
  return catalog.tools.find((t) => t.name === name);
}

/** The module a call touches. Deletion requests resolve it from `entityType`. */
export function moduleFor(catalog: ToolCatalog, tool: ToolDefinition, args: Record<string, unknown>): AIModule | null {
  if (tool.module) return tool.module;
  const entityType = args.entityType;
  if (typeof entityType !== 'string') return null;
  const module = catalog.entityModules[entityType];
  return module && isAIModule(module) ? module : null;
}

/** Tools Claude may be offered under the given permissions (same rule as StandardCore). */
export function availableTools(catalog: ToolCatalog, permissions: ClaudePermissions): ToolDefinition[] {
  return catalog.tools.filter((tool) => {
    if (tool.module) return levelAllows(levelFor(permissions, tool.module), tool.access);
    return AI_MODULES.some((m) => levelAllows(levelFor(permissions, m), 'delete'));
  });
}
