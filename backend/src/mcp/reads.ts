import type { MirrorRecord } from '../bridge/mirror.js';
import type { EntityKind } from '../bridge/types.js';
import { excerpt, matches, normalize } from '../lib/text.js';
import { getFreeTime } from './freeTime.js';
import { getWaitingMail } from './mail.js';
import {
  addDays, dayInterval, dayKey, formatZoned, parseClock, parseDateTime, parseDayKey, startOfWeekKey, zonedDateTime,
} from '../lib/time.js';

/**
 * Read tools answered from the authorised mirror. Payload shapes are documented in
 * docs/BRIDGE.md; every field is optional here because the app may omit unknown values.
 * Results state what is recorded — nothing is estimated or invented.
 */

export interface ReadContext {
  list(kinds: EntityKind[]): Promise<MirrorRecord[]>;
  get(kind: EntityKind, id: string): Promise<MirrorRecord | null>;
  timeZone: string;
  now: Date;
}

export class ToolInputError extends Error {}

type Args = Record<string, unknown>;
type Payload = Record<string, unknown>;

const str = (v: unknown): string | undefined => (typeof v === 'string' ? v : undefined);
const num = (v: unknown): number | undefined => (typeof v === 'number' && Number.isFinite(v) ? v : undefined);
const bool = (v: unknown): boolean => v === true;
const strings = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : []);
const time = (v: unknown): number | undefined => {
  const d = typeof v === 'string' ? Date.parse(v) : NaN;
  return Number.isNaN(d) ? undefined : d;
};

export function out(record: MirrorRecord, payload: Payload = record.payload): Payload {
  const result: Payload = { id: record.id, ...payload };
  if (record.pendingCommandId) result.pendingSync = true;
  return result;
}

export function limitOf(args: Args, fallback: number, max = 200): number {
  const value = num(args.limit);
  return value ? Math.min(Math.max(1, Math.floor(value)), max) : fallback;
}

function daysOf(args: Args, fallback: number, max = 90): number {
  const value = num(args.days);
  return value ? Math.min(Math.max(1, Math.floor(value)), max) : fallback;
}

function requireDay(value: unknown, name: string): string {
  if (typeof value !== 'string' || !parseDayKey(value)) throw new ToolInputError(`${name} must be a date like 2026-03-01.`);
  return value;
}

// MARK: Calendar

interface EventLike { record: MirrorRecord; start: number; end: number; allDay: boolean }

async function events(ctx: ReadContext): Promise<EventLike[]> {
  return (await ctx.list(['event', 'external_event'])).flatMap((record) => {
    const start = time(record.payload.start), end = time(record.payload.end);
    if (start === undefined || end === undefined) return [];
    return [{ record, start, end: Math.max(end, start), allDay: bool(record.payload.isAllDay) }];
  });
}

export async function getCalendarEvents(ctx: ReadContext, args: Args): Promise<unknown> {
  const start = parseDateTime(args.start), end = parseDateTime(args.end);
  if (!start || !end) throw new ToolInputError('start and end must be ISO 8601 date-times with a time zone offset.');
  if (end <= start) throw new ToolInputError('end must be after start.');
  if (end.getTime() - start.getTime() > 92 * 24 * 3600 * 1000) throw new ToolInputError('The range may span at most 92 days.');
  const found = (await events(ctx))
    .filter((e) => e.start < end.getTime() && (e.end > start.getTime() || (e.end === e.start && e.start >= start.getTime())))
    .sort((a, b) => a.start - b.start)
    .map((e) => out(e.record, { ...e.record.payload, source: e.record.kind === 'external_event' ? 'apple' : str(e.record.payload.source) ?? 'standard' }));
  return { timeZone: ctx.timeZone, count: found.length, events: found };
}

export async function getAvailableTime(ctx: ReadContext, args: Args): Promise<unknown> {
  const date = requireDay(args.date, 'date');
  const dayStart = args.dayStart === undefined ? 8 * 60 : parseClock(args.dayStart);
  const dayEnd = args.dayEnd === undefined ? 20 * 60 : parseClock(args.dayEnd);
  if (dayStart === null || dayEnd === null || dayEnd <= dayStart) throw new ToolInputError('dayStart and dayEnd must be HH:mm with dayStart before dayEnd.');
  const minimum = Math.max(5, Math.floor(num(args.minimumMinutes) ?? 15));
  const p = parseDayKey(date)!;
  const windowStart = zonedDateTime(p.year, p.month, p.day, Math.floor(dayStart / 60), dayStart % 60, ctx.timeZone).getTime();
  const windowEnd = zonedDateTime(p.year, p.month, p.day, Math.floor(dayEnd / 60), dayEnd % 60, ctx.timeZone).getTime();

  const busy = (await events(ctx))
    .filter((e) => !e.allDay && e.start < windowEnd && e.end > windowStart)
    .map((e) => [Math.max(e.start, windowStart), Math.min(e.end, windowEnd)] as [number, number])
    .sort((a, b) => a[0] - b[0]);
  const merged: Array<[number, number]> = [];
  for (const interval of busy) {
    const last = merged[merged.length - 1];
    if (last && interval[0] <= last[1]) last[1] = Math.max(last[1], interval[1]);
    else merged.push([...interval]);
  }
  const free: Array<{ start: string; end: string; minutes: number }> = [];
  let cursor = windowStart;
  for (const [s, e] of [...merged, [windowEnd, windowEnd] as [number, number]]) {
    if (s - cursor >= minimum * 60_000) {
      free.push({ start: formatZoned(new Date(cursor), ctx.timeZone), end: formatZoned(new Date(s), ctx.timeZone), minutes: Math.round((s - cursor) / 60_000) });
    }
    cursor = Math.max(cursor, e);
  }
  const busyMinutes = merged.reduce((sum, [s, e]) => sum + (e - s) / 60_000, 0);
  return {
    date, timeZone: ctx.timeZone,
    window: { start: formatZoned(new Date(windowStart), ctx.timeZone), end: formatZoned(new Date(windowEnd), ctx.timeZone) },
    busyMinutes: Math.round(busyMinutes),
    freeMinutes: free.reduce((sum, f) => sum + f.minutes, 0),
    freeSlots: free,
    note: 'Based on Life OS and Apple Calendar events the app has synced. All-day events are not counted as busy.',
  };
}

// MARK: Tasks

const PRIORITY_RANK: Record<string, number> = { none: 0, low: 1, medium: 2, high: 3 };

export async function getTasks(ctx: ReadContext, args: Args): Promise<unknown> {
  const view = str(args.view) ?? 'today';
  const today = dayInterval(dayKey(ctx.now, ctx.timeZone), ctx.timeZone);
  const now = ctx.now.getTime();
  const listName = str(args.listName);
  const query = str(args.query);

  const tasks = (await ctx.list(['task'])).filter((record) => {
    const t = record.payload;
    const completed = bool(t.isCompleted);
    const due = time(t.dueDate), scheduled = time(t.scheduledStart), completedAt = time(t.completedAt);
    const overdue = !completed && due !== undefined && (bool(t.dueHasTime) ? due < now : due < today.start.getTime());
    let inView: boolean;
    switch (view) {
      case 'today':
        if (completed) inView = completedAt !== undefined && completedAt >= today.start.getTime() && completedAt < today.end.getTime() && (due === undefined || due < today.end.getTime());
        else inView = (due !== undefined && due < today.end.getTime()) || (scheduled !== undefined && scheduled >= today.start.getTime() && scheduled < today.end.getTime());
        break;
      case 'upcoming':
        inView = !completed && ((due !== undefined && due >= today.end.getTime()) || (due === undefined && scheduled !== undefined && scheduled >= today.end.getTime()));
        break;
      case 'scheduled': inView = !completed && scheduled !== undefined; break;
      case 'overdue': inView = overdue; break;
      case 'completed': inView = completed; break;
      default: inView = true;
    }
    if (!inView) return false;
    if (listName && normalize(str(t.listName) ?? '') !== normalize(listName)) return false;
    return matches(query, [str(t.title), str(t.notes), ...strings(t.tags)]);
  });

  tasks.sort((a, b) => {
    const pa = a.payload, pb = b.payload;
    if (view === 'completed') return (time(pb.completedAt) ?? 0) - (time(pa.completedAt) ?? 0);
    const ca = bool(pa.isCompleted) ? 1 : 0, cb = bool(pb.isCompleted) ? 1 : 0;
    if (ca !== cb) return ca - cb;
    const da = time(pa.dueDate) ?? Infinity, db = time(pb.dueDate) ?? Infinity;
    if (da !== db) return da - db;
    const ra = PRIORITY_RANK[str(pa.priority) ?? 'none'] ?? 0, rb = PRIORITY_RANK[str(pb.priority) ?? 'none'] ?? 0;
    if (ra !== rb) return rb - ra;
    return (str(pa.title) ?? '').localeCompare(str(pb.title) ?? '');
  });
  const limit = limitOf(args, 50);
  return { view, timeZone: ctx.timeZone, total: tasks.length, tasks: tasks.slice(0, limit).map((r) => out(r)) };
}

// MARK: Habits

export async function getHabits(ctx: ReadContext, args: Args): Promise<unknown> {
  const includeArchived = bool(args.includeArchived);
  const habits = (await ctx.list(['habit']))
    .filter((r) => includeArchived || !bool(r.payload.isArchived))
    .sort((a, b) => (str(a.payload.name) ?? '').localeCompare(str(b.payload.name) ?? ''))
    .map((r) => {
      const { completionDays: _omit, ...rest } = r.payload;
      return out(r, rest);
    });
  return { count: habits.length, habits };
}

export async function getHabitHistory(ctx: ReadContext, args: Args): Promise<unknown> {
  const id = str(args.habitId) ?? '';
  const habit = await ctx.get('habit', id);
  if (!habit) throw new ToolInputError(`No habit with id ${id}.`);
  const days = daysOf(args, 30, 365);
  const today = dayKey(ctx.now, ctx.timeZone);
  const from = addDays(today, -(days - 1));
  const done = new Set(strings(habit.payload.completionDays).filter((d) => d >= from && d <= today));
  return {
    habit: { id: habit.id, name: habit.payload.name, schedule: habit.payload.schedule },
    from, to: today,
    completedDays: [...done].sort(),
    completedCount: done.size,
    note: 'Days on which the habit was recorded as done. Whether a day was scheduled depends on the habit schedule.',
  };
}

// MARK: Health (only present when the user authorised health data for Claude)

async function healthDays(ctx: ReadContext, days: number): Promise<Array<{ day: string; payload: Payload }>> {
  const today = dayKey(ctx.now, ctx.timeZone);
  const from = addDays(today, -(days - 1));
  return (await ctx.list(['health_day']))
    .map((r) => ({ day: str(r.payload.day) ?? r.id, payload: r.payload }))
    .filter((d) => d.day >= from && d.day <= today)
    .sort((a, b) => a.day.localeCompare(b.day));
}

const average = (values: number[]) => (values.length ? values.reduce((a, b) => a + b, 0) / values.length : null);
const round = (value: number | null, digits = 1) => (value === null ? null : Math.round(value * 10 ** digits) / 10 ** digits);

export async function getSleepSummary(ctx: ReadContext, args: Args): Promise<unknown> {
  const days = daysOf(args, 7);
  const nights = (await healthDays(ctx, days)).flatMap((d) => {
    const sleep = d.payload.sleep as Payload | undefined;
    const asleep = num(sleep?.asleepSeconds);
    return sleep && asleep !== undefined ? [{ day: d.day, ...sleep } as Payload] : [];
  });
  const asleepHours = nights.map((n) => (num(n.asleepSeconds) ?? 0) / 3600);
  return {
    days, nightsWithData: nights.length,
    averageAsleepHours: round(average(asleepHours)),
    nights,
    note: nights.length === 0
      ? 'No sleep data was recorded in Apple Health for this period.'
      : 'Recorded by Apple Health. This is not medical advice.',
  };
}

export async function getActivitySummary(ctx: ReadContext, args: Args): Promise<unknown> {
  const days = daysOf(args, 7);
  const entries = (await healthDays(ctx, days)).map((d) => ({
    day: d.day,
    steps: num(d.payload.steps) ?? null,
    activeEnergyKcal: num(d.payload.activeEnergyKcal) ?? null,
    exerciseMinutes: num(d.payload.exerciseMinutes) ?? null,
    standHours: num(d.payload.standHours) ?? null,
    workouts: Array.isArray(d.payload.workouts) ? d.payload.workouts : [],
  }));
  const pick = (key: 'steps' | 'activeEnergyKcal' | 'exerciseMinutes') =>
    entries.map((e) => e[key]).filter((v): v is number => v !== null);
  return {
    days, daysWithData: entries.filter((e) => e.steps !== null || e.activeEnergyKcal !== null || e.exerciseMinutes !== null).length,
    averages: { steps: round(average(pick('steps')), 0), activeEnergyKcal: round(average(pick('activeEnergyKcal')), 0), exerciseMinutes: round(average(pick('exerciseMinutes')), 0) },
    entries,
    note: 'Recorded by Apple Health; days without data are omitted from averages. This is not medical advice.',
  };
}

// MARK: Journal (only present when the user enabled journal access)

export async function searchJournal(ctx: ReadContext, args: Args): Promise<unknown> {
  const query = str(args.query), tag = str(args.tag);
  const from = args.from === undefined ? undefined : requireDay(args.from, 'from');
  const to = args.to === undefined ? undefined : requireDay(args.to, 'to');
  const entries = (await ctx.list(['journal_entry']))
    .filter((r) => {
      const p = r.payload, day = str(p.day) ?? '';
      if (from && day < from) return false;
      if (to && day > to) return false;
      if (tag && !strings(p.tags).some((t) => normalize(t) === normalize(tag))) return false;
      return matches(query, [str(p.title), str(p.body), ...strings(p.tags), ...strings(p.gratitude)]);
    })
    .sort((a, b) => (str(b.payload.day) ?? '').localeCompare(str(a.payload.day) ?? ''));
  const limit = limitOf(args, 20, 100);
  return {
    total: entries.length,
    entries: entries.slice(0, limit).map((r) => ({
      id: r.id, day: r.payload.day, title: r.payload.title ?? null, mood: r.payload.mood ?? null, tags: strings(r.payload.tags),
      excerpt: excerpt(str(r.payload.body) ?? '', query, 120),
    })),
    note: 'Use get_journal_entry for the full text of one entry.',
  };
}

export async function getJournalEntry(ctx: ReadContext, args: Args): Promise<unknown> {
  const id = str(args.id) ?? '';
  const entry = await ctx.get('journal_entry', id);
  if (!entry) throw new ToolInputError(`No journal entry with id ${id}.`);
  return out(entry);
}

// MARK: Collector

export async function searchCollection(ctx: ReadContext, args: Args): Promise<unknown> {
  const query = str(args.query), category = str(args.category);
  const items = (await ctx.list(['collection_item']))
    .filter((r) => {
      const p = r.payload;
      if (category && normalize(str(p.category) ?? '') !== normalize(category)) return false;
      if (typeof args.wishlist === 'boolean' && bool(p.isWishlist) !== args.wishlist) return false;
      if (bool(args.favoritesOnly) && !bool(p.isFavorite)) return false;
      return matches(query, [str(p.name), str(p.brand), str(p.model), str(p.category), str(p.notes), ...strings(p.tags)]);
    })
    .sort((a, b) => (str(a.payload.name) ?? '').localeCompare(str(b.payload.name) ?? ''));
  const limit = limitOf(args, 50);
  return {
    total: items.length,
    items: items.slice(0, limit).map((r) => out(r)),
    note: 'Prices are the purchase prices the user recorded, not market values.',
  };
}

export async function getCollectionItem(ctx: ReadContext, args: Args): Promise<unknown> {
  const id = str(args.id) ?? '';
  const item = await ctx.get('collection_item', id);
  if (!item) throw new ToolInputError(`No collection item with id ${id}.`);
  return out(item);
}

// MARK: Knowledge

export async function searchNotes(ctx: ReadContext, args: Args): Promise<unknown> {
  const query = str(args.query), kind = str(args.kind), tag = str(args.tag);
  const notes = (await ctx.list(['note']))
    .filter((r) => {
      const p = r.payload;
      if (kind && str(p.kind) !== kind) return false;
      if (tag && !strings(p.tags).some((t) => normalize(t) === normalize(tag))) return false;
      return matches(query, [str(p.title), str(p.body), str(p.source), ...strings(p.tags)]);
    })
    .sort((a, b) => (time(b.payload.updatedAt) ?? Date.parse(b.updatedAt)) - (time(a.payload.updatedAt) ?? Date.parse(a.updatedAt)));
  const limit = limitOf(args, 50);
  return {
    total: notes.length,
    notes: notes.slice(0, limit).map((r) => {
      const { body, ...rest } = r.payload;
      return out(r, { ...rest, excerpt: excerpt(str(body) ?? '', query, 160) });
    }),
  };
}

// MARK: Goals

export async function getGoals(ctx: ReadContext, args: Args): Promise<unknown> {
  const includeCompleted = bool(args.includeCompleted);
  const goals = (await ctx.list(['goal']))
    .filter((r) => includeCompleted || !r.payload.completedAt)
    .sort((a, b) => (time(a.payload.deadline) ?? Infinity) - (time(b.payload.deadline) ?? Infinity))
    .map((r) => out(r));
  return { count: goals.length, goals };
}

// MARK: Planner

export async function getDailyPlan(ctx: ReadContext, args: Args): Promise<unknown> {
  const date = requireDay(args.date, 'date');
  const plan = (await ctx.list(['daily_plan'])).find((r) => r.payload.date === date);
  if (!plan) return { date, plan: null, note: 'No plan has been created for this day.' };
  return { date, plan: out(plan) };
}

// MARK: Focus

export async function getFocusHistory(ctx: ReadContext, args: Args): Promise<unknown> {
  const days = daysOf(args, 7);
  const today = dayKey(ctx.now, ctx.timeZone);
  const from = dayInterval(addDays(today, -(days - 1)), ctx.timeZone).start.getTime();
  const sessions = (await ctx.list(['focus_session']))
    .filter((r) => (time(r.payload.startedAt) ?? 0) >= from)
    .sort((a, b) => (time(b.payload.startedAt) ?? 0) - (time(a.payload.startedAt) ?? 0));
  const byCategory: Record<string, number> = {};
  let totalSeconds = 0;
  for (const s of sessions) {
    const seconds = num(s.payload.focusedSeconds) ?? 0;
    totalSeconds += seconds;
    const category = str(s.payload.category) ?? 'Uncategorised';
    byCategory[category] = (byCategory[category] ?? 0) + Math.round(seconds / 60);
  }
  return { days, sessionCount: sessions.length, totalFocusMinutes: Math.round(totalSeconds / 60), minutesByCategory: byCategory, sessions: sessions.slice(0, 100).map((r) => out(r)) };
}

// MARK: Insights (summaries computed on the device from recorded data)

export async function getWeeklySummary(ctx: ReadContext, args: Args): Promise<unknown> {
  const reference = args.weekOf === undefined ? dayKey(ctx.now, ctx.timeZone) : requireDay(args.weekOf, 'weekOf');
  const start = startOfWeekKey(reference);
  return periodSummary(ctx, 'week', start);
}

export async function getMonthlySummary(ctx: ReadContext, args: Args): Promise<unknown> {
  let month = str(args.month);
  if (month === undefined) month = dayKey(ctx.now, ctx.timeZone).slice(0, 7);
  if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) throw new ToolInputError('month must look like 2026-03.');
  return periodSummary(ctx, 'month', `${month}-01`);
}

async function periodSummary(ctx: ReadContext, period: 'week' | 'month', start: string): Promise<unknown> {
  const summary = (await ctx.list(['period_summary'])).find((r) => r.payload.period === period && r.payload.start === start);
  if (!summary) {
    return {
      period, start, summary: null,
      note: 'Life OS has not synced a summary for this period. The app shares the current and recent weeks and months only.',
    };
  }
  return { period, start, summary: out(summary) };
}

// MARK: Custom modules (rules shared with CustomModuleStats in StandardCore)

/** Oldest first; ties by id. */
function chronological(records: MirrorRecord[]): MirrorRecord[] {
  return [...records].sort((a, b) => {
    const ta = time(a.payload.date) ?? -Infinity, tb = time(b.payload.date) ?? -Infinity;
    if (ta !== tb) return ta - tb;
    return a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
  });
}

const MEASURABLE = new Set(['number', 'rating', 'toggle']);
const round2 = (value: number) => Math.round(value * 100) / 100;

/** A day's value: the charted field combined by the module's aggregation, or the number of entries. */
export function customDayValue(module: Payload, entries: MirrorRecord[]): number | null {
  const primaryId = str(module.primaryFieldId);
  const fields = Array.isArray(module.fields) ? (module.fields as Payload[]) : [];
  if (!primaryId || !fields.some((f) => f.id === primaryId && MEASURABLE.has(String(f.type)))) return entries.length;
  const numbers = entries.flatMap((r) => {
    const values = (r.payload.values ?? {}) as Payload;
    const value = values[primaryId];
    if (typeof value === 'boolean') return [value ? 1 : 0];
    return typeof value === 'number' && Number.isFinite(value) ? [value] : [];
  });
  if (numbers.length === 0) return null;
  const sum = numbers.reduce((a, b) => a + b, 0);
  switch (module.aggregation) {
    case 'average': return round2(sum / numbers.length);
    case 'latest': return round2(numbers[numbers.length - 1]!);
    case 'count': return numbers.length;
    default: return round2(sum);
  }
}

export async function getCustomModules(ctx: ReadContext, _args: Args): Promise<unknown> {
  const entries = await ctx.list(['custom_entry']);
  const today = dayKey(ctx.now, ctx.timeZone);
  const modules = (await ctx.list(['custom_module']))
    .sort((a, b) => {
      const ta = time(a.payload.createdAt) ?? -Infinity, tb = time(b.payload.createdAt) ?? -Infinity;
      if (ta !== tb) return ta - tb;
      return a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
    })
    .map((record) => {
      const mine = chronological(entries.filter((e) => e.payload.moduleId === record.id));
      const todays = mine.filter((e) => e.payload.day === today);
      return out(record, {
        ...record.payload,
        entryCount: mine.length,
        lastEntryAt: mine.length ? mine[mine.length - 1]!.payload.date ?? null : null,
        today: todays.length ? customDayValue(record.payload, todays) : null,
      });
    });
  return { count: modules.length, today, modules };
}

export async function getCustomEntries(ctx: ReadContext, args: Args): Promise<unknown> {
  const id = str(args.moduleId) ?? '';
  const module = await ctx.get('custom_module', id);
  if (!module) throw new ToolInputError(`No custom module with id ${id}.`);
  const days = daysOf(args, 30, 365);
  const limit = limitOf(args, 100, 500);
  const today = dayKey(ctx.now, ctx.timeZone);
  const from = addDays(today, -(days - 1));
  const inRange = chronological((await ctx.list(['custom_entry'])).filter((e) => {
    const day = str(e.payload.day);
    return e.payload.moduleId === id && day !== undefined && day >= from && day <= today;
  }));
  const byDay = new Map<string, MirrorRecord[]>();
  for (const entry of inRange) {
    const day = str(entry.payload.day) ?? '';
    byDay.set(day, [...(byDay.get(day) ?? []), entry]);
  }
  const daily = [...byDay.keys()].sort().map((day) => ({ day, value: customDayValue(module.payload, byDay.get(day)!), entries: byDay.get(day)!.length }));
  const p = module.payload;
  return {
    module: { id: module.id, name: p.name, fields: p.fields, primaryFieldId: p.primaryFieldId, aggregation: p.aggregation, dailyGoal: p.dailyGoal },
    from, to: today, count: inRange.length,
    entries: [...inRange].reverse().slice(0, limit).map((r) => out(r)),
    daily,
  };
}

// MARK: Look and layout

/** The look and layout as the app uploaded it, with the presets update_app_layout accepts. */
export async function getAppLayout(ctx: ReadContext, _args: Args): Promise<unknown> {
  const record = await ctx.get('app_layout', 'current');
  if (!record) throw new ToolInputError('Life OS has not shared its look and layout yet. Ask the user to open the app once.');
  return record.payload;
}

// MARK: Day planning

/**
 * The days the app shared (today and the next 13): what is on and what it means, busy and
 * free time and STANDARD's suggestions, plus the user's planning preferences.
 */
export async function getDayContext(ctx: ReadContext, args: Args): Promise<unknown> {
  const records = await ctx.list(['day_context']);
  if (records.length === 0) throw new ToolInputError('Life OS has not shared its day planning yet. Ask the user to open the app once.');
  const from = args.date === undefined || args.date === null ? dayKey(ctx.now, ctx.timeZone) : requireDay(args.date, 'date');
  const count = daysOf(args, 1, 14);
  const to = addDays(from, count - 1);
  const days = records
    .filter((r) => r.id >= from && r.id <= to)
    .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
    .map((r) => out(r));
  const profile = await ctx.get('planning_profile', 'current');
  const result: Payload = { timeZone: ctx.timeZone, from, to, days, profile: profile ? profile.payload : null };
  if (days.length < count) {
    result.note = 'Life OS shares its day planning for today and the next 13 days and refreshes it when the app opens.';
  }
  return result;
}

export const READ_TOOLS: Record<string, (ctx: ReadContext, args: Args) => Promise<unknown>> = {
  get_calendar_events: getCalendarEvents,
  get_available_time: getAvailableTime,
  get_tasks: getTasks,
  get_habits: getHabits,
  get_habit_history: getHabitHistory,
  get_sleep_summary: getSleepSummary,
  get_activity_summary: getActivitySummary,
  search_journal: searchJournal,
  get_journal_entry: getJournalEntry,
  search_collection: searchCollection,
  get_collection_item: getCollectionItem,
  search_notes: searchNotes,
  get_goals: getGoals,
  get_daily_plan: getDailyPlan,
  get_focus_history: getFocusHistory,
  get_weekly_summary: getWeeklySummary,
  get_monthly_summary: getMonthlySummary,
  get_custom_modules: getCustomModules,
  get_custom_entries: getCustomEntries,
  get_app_layout: getAppLayout,
  get_day_context: getDayContext,
  get_free_time: getFreeTime,
  get_waiting_mail: getWaitingMail,
};
