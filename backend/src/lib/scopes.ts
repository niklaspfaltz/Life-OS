import { AI_MODULES, isAIModule, type AIAccess, type AIModule } from './permissions.js';

/**
 * OAuth scopes for external Claude clients: `<module>:read` and `<module>:write`.
 * A write scope implies read. Deletion requests need the write scope of the item's module.
 * The effective rights of an MCP call are always scopes ∩ current in-app permissions.
 */

export type Scope = `${AIModule}:${'read' | 'write'}`;

export const SUPPORTED_SCOPES: Scope[] = AI_MODULES.flatMap((m) => [`${m}:read`, `${m}:write`] as Scope[]);

export function isScope(value: string): value is Scope {
  return (SUPPORTED_SCOPES as string[]).includes(value);
}

/** Drops unknown scopes and duplicates, keeping the supported order. */
export function normalizeScopes(scopes: Iterable<string>): Scope[] {
  const set = new Set(scopes);
  return SUPPORTED_SCOPES.filter((s) => set.has(s));
}

export function scopesAllow(scopes: readonly string[], module: AIModule, access: AIAccess): boolean {
  if (scopes.includes(`${module}:write`)) return true;
  return access === 'read' && scopes.includes(`${module}:read`);
}

export function describeScope(scope: Scope): { module: AIModule; write: boolean } {
  const [module, kind] = scope.split(':');
  if (!module || !isAIModule(module)) throw new Error(`Invalid scope ${scope}`);
  return { module, write: kind === 'write' };
}
