import { moduleFor, toolNamed, type ToolCatalog } from './catalog.js';
import { levelAllows, levelFor, MODULE_TITLES, type AIModule, type ClaudePermissions } from './permissions.js';
import { validateArguments } from './validator.js';

/**
 * The single policy that decides what Claude may do. A port of `ToolAuthorizer` in
 * StandardCore; the device runs the Swift version again before it applies anything.
 */

export type ToolDecision =
  | { kind: 'execute'; module: AIModule }
  | { kind: 'requireConfirmation'; module: AIModule; reason: string }
  | { kind: 'pendingDeletion'; module: AIModule }
  | { kind: 'denied'; reason: string };

/** Tools that always need the user's confirmation, even when writes are allowed. */
export const ALWAYS_CONFIRM = new Set([
  'create_daily_plan', 'update_daily_plan', 'create_custom_module', 'update_custom_module', 'update_app_layout',
]);

/** Why a tool in ALWAYS_CONFIRM waits for the user (same text as ToolAuthorizer.confirmationReason). */
export function confirmationReason(toolName: string): string {
  if (toolName.endsWith('_custom_module')) return 'Module changes are applied only after you review them.';
  if (toolName === 'update_app_layout') return 'Changes to the look and layout are applied only after you review them.';
  return 'Plans are applied only after you review them.';
}

export function authorize(
  catalog: ToolCatalog,
  toolName: string,
  args: Record<string, unknown>,
  permissions: ClaudePermissions,
  targetIsExternalCalendarEvent = false,
): ToolDecision {
  const tool = toolNamed(catalog, toolName);
  if (!tool) return { kind: 'denied', reason: `Unknown tool ${toolName}.` };
  const module = moduleFor(catalog, tool, args);
  if (!module) return { kind: 'denied', reason: 'The item type is not recognised.' };
  if (!permissions.externalAccessEnabled) {
    return { kind: 'denied', reason: 'External Claude access is turned off in STANDARD.' };
  }
  if (module === 'health' && !permissions.healthDataAuthorized) {
    return { kind: 'denied', reason: 'Health data has not been authorised for Claude.' };
  }
  const level = levelFor(permissions, module);
  if (!levelAllows(level, tool.access)) {
    return level === 'off'
      ? { kind: 'denied', reason: `Claude has no access to ${MODULE_TITLES[module]}.` }
      : { kind: 'denied', reason: `Claude may only read ${MODULE_TITLES[module]}.` };
  }

  const validation = validateArguments(args, tool.inputSchema);
  if (!validation.ok) return { kind: 'denied', reason: `Invalid input: ${validation.message}` };

  switch (tool.access) {
    case 'read':
      return { kind: 'execute', module };
    case 'delete':
      return { kind: 'pendingDeletion', module };
    case 'create':
    case 'update': {
      if (ALWAYS_CONFIRM.has(tool.name)) {
        return { kind: 'requireConfirmation', module, reason: confirmationReason(tool.name) };
      }
      const wantsAppleCalendar = tool.name === 'create_calendar_event' && args.destination === 'apple';
      if (wantsAppleCalendar || (tool.name === 'update_calendar_event' && targetIsExternalCalendarEvent)) {
        return { kind: 'requireConfirmation', module, reason: 'Changes to Apple Calendar need your confirmation.' };
      }
      return { kind: 'execute', module };
    }
  }
}
