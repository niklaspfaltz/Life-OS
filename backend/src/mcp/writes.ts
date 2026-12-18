import type { MirrorRecord } from '../bridge/mirror.js';
import type { EntityKind } from '../bridge/types.js';
import { dayKey, parseDateTime, parseDayKey, startOfDay } from '../lib/time.js';
import { ToolInputError } from './reads.js';

/**
 * Write tools from external clients never touch device data directly. They are queued as
 * commands for the app; for changes that do not need the user's confirmation the mirror is
 * updated optimistically so Claude sees a consistent state until the app confirms.
 */

type Args = Record<string, unknown>;
type Payload = Record<string, unknown>;

export interface WriteTarget {
  kind: EntityKind;
  mode: 'create' | 'update';
}

export const WRITE_TARGETS: Record<string, WriteTarget> = {
  create_calendar_event: { kind: 'event', mode: 'create' },
  update_calendar_event: { kind: 'event', mode: 'update' },
  create_task: { kind: 'task', mode: 'create' },
  update_task: { kind: 'task', mode: 'update' },
  complete_task: { kind: 'task', mode: 'update' },
  create_habit: { kind: 'habit', mode: 'create' },
  update_habit: { kind: 'habit', mode: 'update' },
  create_journal_entry: { kind: 'journal_entry', mode: 'create' },
  update_journal_entry: { kind: 'journal_entry', mode: 'update' },
  add_collection_item: { kind: 'collection_item', mode: 'create' },
  update_collection_item: { kind: 'collection_item', mode: 'update' },
  create_note: { kind: 'note', mode: 'create' },
  update_note: { kind: 'note', mode: 'update' },
  create_goal: { kind: 'goal', mode: 'create' },
  update_goal: { kind: 'goal', mode: 'update' },
  create_daily_plan: { kind: 'daily_plan', mode: 'create' },
  update_daily_plan: { kind: 'daily_plan', mode: 'update' },
  create_custom_module: { kind: 'custom_module', mode: 'create' },
  update_custom_module: { kind: 'custom_module', mode: 'update' },
  add_custom_entry: { kind: 'custom_entry', mode: 'create' },
  update_custom_entry: { kind: 'custom_entry', mode: 'update' },
  draft_email: { kind: 'mail_draft', mode: 'create' },
  log_free_time: { kind: 'free_time_entry', mode: 'create' },
};

/** Mirror kinds an entityType of `request_deletion` may refer to. */
export const DELETION_KINDS: Record<string, EntityKind[]> = {
  task: ['task'],
  event: ['event', 'external_event'],
  habit: ['habit'],
  journal_entry: ['journal_entry'],
  collection_item: ['collection_item'],
  note: ['note'],
  goal: ['goal'],
  daily_plan: ['daily_plan'],
  custom_module: ['custom_module'],
  custom_entry: ['custom_entry'],
};

/** Checks that schemas cannot express (ranges, date formats). Throws ToolInputError. */
export function checkSemantics(toolName: string, args: Args): void {
  const dateTime = (key: string, required = false) => {
    if (args[key] === undefined || args[key] === null) {
      if (required) throw new ToolInputError(`${key} is required.`);
      return null;
    }
    const value = parseDateTime(args[key]);
    if (!value) throw new ToolInputError(`${key} must be an ISO 8601 date-time with a time zone offset.`);
    return value;
  };
  const day = (key: string) => {
    if (args[key] === undefined || args[key] === null) return;
    if (typeof args[key] !== 'string' || !parseDayKey(args[key] as string)) throw new ToolInputError(`${key} must be a date like 2026-03-01.`);
  };
  const dayOrDateTime = (key: string) => {
    const value = args[key];
    if (value === undefined || value === null) return;
    if (typeof value === 'string' && (parseDayKey(value) || parseDateTime(value))) return;
    throw new ToolInputError(`${key} must be YYYY-MM-DD or an ISO 8601 date-time with offset.`);
  };

  switch (toolName) {
    case 'create_calendar_event':
    case 'update_calendar_event': {
      const start = dateTime('start', toolName === 'create_calendar_event');
      const end = dateTime('end', toolName === 'create_calendar_event');
      if (start && end && end < start) throw new ToolInputError('end must not be before start.');
      break;
    }
    case 'create_task':
    case 'update_task':
      dayOrDateTime('dueDate');
      dateTime('scheduledStart');
      break;
    case 'create_journal_entry':
      day('day');
      break;
    case 'add_collection_item':
      day('purchaseDate');
      if (args.purchasePrice !== undefined && args.currency === undefined) throw new ToolInputError('currency is required with purchasePrice.');
      break;
    case 'create_goal':
    case 'update_goal':
      day('deadline');
      break;
    case 'create_daily_plan':
    case 'update_daily_plan': {
      day('date');
      const blocks = Array.isArray(args.blocks) ? (args.blocks as Payload[]) : [];
      const intervals = blocks.map((b, i) => {
        const start = parseDateTime(b.start), end = parseDateTime(b.end);
        if (!start || !end || end <= start) throw new ToolInputError(`blocks[${i}] needs a start before its end (ISO 8601 with offset).`);
        return [start.getTime(), end.getTime()] as const;
      });
      const sorted = [...intervals].sort((a, b) => a[0] - b[0]);
      for (let i = 1; i < sorted.length; i++) {
        if (sorted[i]![0] < sorted[i - 1]![1]) throw new ToolInputError('Plan blocks must not overlap.');
      }
      break;
    }
    case 'create_habit':
    case 'update_habit': {
      const schedule = args.schedule as Payload | undefined;
      if (schedule?.type === 'weekdays' && (!Array.isArray(schedule.weekdays) || schedule.weekdays.length === 0)) {
        throw new ToolInputError('schedule.weekdays is required when schedule.type is weekdays.');
      }
      if (schedule?.type === 'timesPerWeek' && typeof schedule.timesPerWeek !== 'number') {
        throw new ToolInputError('schedule.timesPerWeek is required when schedule.type is timesPerWeek.');
      }
      break;
    }
    case 'update_app_layout': {
      // Same rules as AppLayoutPatch.validate in StandardCore.
      const parts = ['mode', 'accent', 'density', 'homeSections', 'tabs'];
      if (!parts.some((key) => args[key] !== undefined && args[key] !== null)) {
        throw new ToolInputError('Set at least one of mode, accent, density, homeSections or tabs.');
      }
      const unique = (key: string, what: string) => {
        const values = Array.isArray(args[key]) ? (args[key] as unknown[]) : null;
        if (values && new Set(values).size !== values.length) throw new ToolInputError(`${key} lists ${what} more than once.`);
      };
      unique('homeSections', 'a card');
      unique('tabs', 'a module');
      break;
    }
    case 'set_availability_rule':
      // Same rules as PlanningProfile.setRule in StandardCore.
      if (typeof args.value !== 'string' || args.value.trim() === '') throw new ToolInputError('value is required.');
      break;
    case 'add_activity_idea':
      // Same rules as PlanningProfile.addIdea in StandardCore.
      if (typeof args.title !== 'string' || args.title.trim() === '') throw new ToolInputError('title is required.');
      break;
    default:
      break;
  }
}

function defined(source: Args, keys: string[]): Payload {
  const result: Payload = {};
  for (const key of keys) if (source[key] !== undefined) result[key] = source[key];
  return result;
}

function normalizeDue(args: Args, timeZone: string): Payload {
  if (args.dueDate === undefined) return {};
  if (args.dueDate === null) return { dueDate: null, dueHasTime: false };
  const value = args.dueDate as string;
  if (parseDayKey(value)) return { dueDate: startOfDay(value, timeZone).toISOString(), dueHasTime: false };
  return { dueDate: parseDateTime(value)!.toISOString(), dueHasTime: true };
}

/** The mirror payload after a queued change, or null when the mirror is left untouched. */
export function optimisticPayload(toolName: string, args: Args, existing: MirrorRecord | null, now: Date, timeZone: string): Payload | null {
  const nowISO = now.toISOString();
  const base = existing?.payload ?? {};
  switch (toolName) {
    case 'create_calendar_event':
      return { ...defined(args, ['title', 'start', 'end', 'location', 'notes']), isAllDay: args.isAllDay === true, source: 'standard' };
    case 'update_calendar_event':
      return { ...base, ...defined(args, ['title', 'start', 'end', 'location', 'notes']) };
    case 'create_task':
      return {
        ...defined(args, ['title', 'notes', 'estimatedMinutes', 'listName']),
        ...normalizeDue(args, timeZone),
        priority: args.priority ?? 'none', tags: args.tags ?? [], isCompleted: false, createdAt: nowISO,
      };
    case 'update_task':
      return { ...base, ...defined(args, ['title', 'notes', 'priority', 'estimatedMinutes', 'scheduledStart', 'tags']), ...normalizeDue(args, timeZone) };
    case 'complete_task':
      return { ...base, isCompleted: true, completedAt: nowISO };
    case 'create_habit':
      return {
        ...defined(args, ['name', 'schedule', 'category']),
        routine: args.routine ?? 'anytime', isArchived: false, streak: 0, isDoneToday: false, completionDays: [],
      };
    case 'update_habit':
      return { ...base, ...defined(args, ['name', 'schedule', 'routine', 'isArchived']) };
    case 'create_journal_entry':
      return {
        ...defined(args, ['title', 'body', 'mood']),
        day: (args.day as string | undefined) ?? dayKey(now, timeZone), gratitude: args.gratitude ?? [], tags: args.tags ?? [],
      };
    case 'update_journal_entry':
      return { ...base, ...defined(args, ['title', 'body', 'mood', 'tags']) };
    case 'add_collection_item':
      return {
        ...defined(args, ['name', 'brand', 'category', 'purchaseDate', 'rating', 'notes']),
        purchasePrice: typeof args.purchasePrice === 'number' ? { amount: args.purchasePrice, currency: args.currency } : null,
        isWishlist: args.isWishlist === true, isFavorite: false,
      };
    case 'update_collection_item':
      return { ...base, ...defined(args, ['name', 'brand', 'rating', 'notes', 'isWishlist', 'isFavorite']) };
    case 'create_note':
      return { ...defined(args, ['title']), body: args.body ?? '', kind: args.kind ?? 'note', tags: args.tags ?? [], isFavorite: false, updatedAt: nowISO };
    case 'update_note':
      return { ...base, ...defined(args, ['title', 'body', 'tags', 'isFavorite']), updatedAt: nowISO };
    case 'create_goal':
      return {
        ...defined(args, ['title', 'details', 'deadline']),
        horizon: args.horizon ?? 'short', progress: 0,
        milestones: ((args.milestones as string[] | undefined) ?? []).map((title) => ({ title, isCompleted: false })),
      };
    case 'update_goal': {
      const next: Payload = { ...base, ...defined(args, ['title', 'details', 'deadline', 'progress']) };
      if (typeof args.completeMilestoneId === 'string' && Array.isArray(base.milestones)) {
        next.milestones = (base.milestones as Payload[]).map((m) => (m.id === args.completeMilestoneId ? { ...m, isCompleted: true } : m));
      }
      return next;
    }
    default:
      return null;
  }
}
