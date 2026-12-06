/**
 * Claude permission model. Mirrors `ClaudePermissions` in StandardCore
 * (ios/Packages/StandardCore/Sources/StandardCore/AI/ClaudePermissions.swift).
 * The JSON shape is identical so the app can upload its settings verbatim.
 */

export const AI_MODULES = [
  'calendar', 'tasks', 'habits', 'health', 'journal', 'collector',
  'knowledge', 'goals', 'planner', 'focus', 'insights',
] as const;
export type AIModule = (typeof AI_MODULES)[number];

export const AI_ACCESS = ['read', 'create', 'update', 'delete'] as const;
export type AIAccess = (typeof AI_ACCESS)[number];

export const ACCESS_LEVELS = ['off', 'readOnly', 'readWrite'] as const;
export type ModuleAccessLevel = (typeof ACCESS_LEVELS)[number];

export const MODULE_TITLES: Record<AIModule, string> = {
  calendar: 'Calendar', tasks: 'Tasks', habits: 'Habits', health: 'Health', journal: 'Journal',
  collector: 'Collector', knowledge: 'Knowledge', goals: 'Goals', planner: 'Planner',
  focus: 'Focus', insights: 'Insights',
};

export interface ClaudePermissions {
  modules: Record<AIModule, ModuleAccessLevel>;
  /** Extra, explicit consent required before any health data is shared with Claude. */
  healthDataAuthorized: boolean;
  /** External Claude clients (MCP) may connect. */
  externalAccessEnabled: boolean;
  /** In-app: apply create/update tool calls without a confirmation step. */
  autoApplyInAppChanges: boolean;
}

export function isAIModule(value: unknown): value is AIModule {
  return typeof value === 'string' && (AI_MODULES as readonly string[]).includes(value);
}

export function isSensitive(module: AIModule): boolean {
  return module === 'health' || module === 'journal';
}

/** Everything off. Used before the app has uploaded its settings and after "Disconnect Claude". */
export function noPermissions(): ClaudePermissions {
  const modules = Object.fromEntries(AI_MODULES.map((m) => [m, 'off'])) as Record<AIModule, ModuleAccessLevel>;
  return { modules, healthDataAuthorized: false, externalAccessEnabled: false, autoApplyInAppChanges: false };
}

/** The specification's default: read/write for every module except journal and health. */
export function defaultPermissions(): ClaudePermissions {
  const modules = Object.fromEntries(
    AI_MODULES.map((m) => [m, isSensitive(m) ? 'off' : 'readWrite']),
  ) as Record<AIModule, ModuleAccessLevel>;
  return { modules, healthDataAuthorized: false, externalAccessEnabled: false, autoApplyInAppChanges: false };
}

/**
 * Parses permissions uploaded by the app. Fails closed: unknown or missing modules are `off`,
 * missing flags are `false`. Returns `null` when the value is not an object at all.
 */
export function parsePermissions(value: unknown): ClaudePermissions | null {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return null;
  const raw = value as Record<string, unknown>;
  const rawModules = (typeof raw.modules === 'object' && raw.modules !== null ? raw.modules : {}) as Record<string, unknown>;
  const result = noPermissions();
  for (const module of AI_MODULES) {
    const level = rawModules[module];
    if (typeof level === 'string' && (ACCESS_LEVELS as readonly string[]).includes(level)) {
      result.modules[module] = level as ModuleAccessLevel;
    }
  }
  result.healthDataAuthorized = raw.healthDataAuthorized === true;
  result.externalAccessEnabled = raw.externalAccessEnabled === true;
  result.autoApplyInAppChanges = raw.autoApplyInAppChanges === true;
  return result;
}

export function levelFor(permissions: ClaudePermissions, module: AIModule): ModuleAccessLevel {
  const level = permissions.modules[module] ?? 'off';
  if (module === 'health' && !permissions.healthDataAuthorized) return 'off';
  return level;
}

export function levelAllows(level: ModuleAccessLevel, access: AIAccess): boolean {
  if (access === 'read') return level === 'readOnly' || level === 'readWrite';
  return level === 'readWrite';
}

export function enabledModules(permissions: ClaudePermissions): AIModule[] {
  return AI_MODULES.filter((m) => levelFor(permissions, m) !== 'off');
}
