import type { MirrorRecord } from '../bridge/mirror.js';
import { normalize } from '../lib/text.js';
import { addDays, dayKey, formatZoned, parseDayKey, startOfWeekKey } from '../lib/time.js';
import { ToolInputError, type ReadContext } from './reads.js';

/**
 * Free time: what the user did in their free time and for how long (`free_time_entry`, one
 * per activity and day), how each activity counts (`free_time_profile`) and how each recent
 * day's active hours split into calendar, focus and free time (`free_time_day`, worked out by
 * the app). The rules match FreeTimeLog, FreeTimeProfile, FreeTimeLogDraft and BridgeReader in
 * StandardCore (shared/fixtures/read-parity.json).
 */

type Args = Record<string, unknown>;
type Payload = Record<string, unknown>;

export const RATINGS = ['productive', 'neutral', 'unproductive'] as const;
type Rating = (typeof RATINGS)[number];
const TITLES: Record<Rating, string> = { productive: 'Productive', neutral: 'Neutral', unproductive: 'Unproductive' };

export const ACTIVITY_LIMIT = 60;
export const REASON_LIMIT = 200;
export const RATING_LIMIT = 300;
export const RATINGS_PER_CALL = 30;
/** Days of entries the app shares (12 weeks). */
export const SHARED_DAYS = 84;
export const PROFILE_ID = 'current';
/** Minutes of one entry, and of everything logged for one day together. */
export const DAY_MINUTES = 24 * 60;
/** Days before today Claude may log free time for: the last week, as daySplits show it. */
export const LOG_DAYS_BACK = 6;

const isRating = (value: unknown): value is Rating => typeof value === 'string' && (RATINGS as readonly string[]).includes(value);
const length = (text: string) => [...text].length;

/** Whitespace runs as one space, no space at either end. */
export function collapse(text: string): string {
  return text.split(/\s+/u).filter(Boolean).join(' ');
}

/** FreeTimeLog.key: spaces collapsed, case and accents folded, ß as ss. */
export function activityKey(text: string): string {
  return normalize(collapse(text)).replace(/ß/g, 'ss');
}

/** FreeTimeLog.duration: "45 min", "2 h", "1 h 30 min". */
export function duration(minutes: number): string {
  const h = Math.floor(minutes / 60), m = minutes % 60;
  if (h === 0) return `${m} min`;
  return m === 0 ? `${h} h` : `${h} h ${m} min`;
}

const time = (v: unknown): number | undefined => {
  const d = typeof v === 'string' ? Date.parse(v) : NaN;
  return Number.isNaN(d) ? undefined : d;
};

interface Rated { activity: string; rating: Rating; ratedBy?: string; reason?: string; updatedAt?: string }

/** The ratings of the profile record, first one per activity, unknown values left out. */
function ratingsOf(profile: MirrorRecord): Map<string, Rated> {
  const ratings = new Map<string, Rated>();
  const items = Array.isArray(profile.payload.ratings) ? (profile.payload.ratings as Payload[]) : [];
  for (const item of items) {
    if (typeof item !== 'object' || item === null) continue;
    const { activity, rating } = item;
    if (typeof activity !== 'string' || !isRating(rating)) continue;
    const key = activityKey(activity);
    if (ratings.has(key)) continue;
    ratings.set(key, {
      activity, rating,
      ...(typeof item.ratedBy === 'string' ? { ratedBy: item.ratedBy } : {}),
      ...(typeof item.reason === 'string' ? { reason: item.reason } : {}),
      ...(typeof item.updatedAt === 'string' ? { updatedAt: item.updatedAt } : {}),
    });
  }
  return ratings;
}

interface Entry { record: MirrorRecord; date: string; activity: string; minutes: number; created: number; key: string }

function entriesOf(records: MirrorRecord[]): Entry[] {
  const entries: Entry[] = [];
  for (const record of records) {
    const { date, activity, minutes } = record.payload;
    if (typeof date !== 'string' || date.length !== 10 || !parseDayKey(date)) continue;
    if (typeof activity !== 'string' || !activityKey(activity)) continue;
    if (typeof minutes !== 'number' || !Number.isFinite(minutes) || minutes < 1) continue;
    entries.push({ record, date, activity, minutes: Math.round(minutes), created: time(record.payload.createdAt) ?? 0, key: activityKey(activity) });
  }
  return entries.sort((x, y) => {
    if (x.date !== y.date) return x.date < y.date ? -1 : 1;
    if (x.created !== y.created) return x.created - y.created;
    return x.record.id < y.record.id ? -1 : x.record.id > y.record.id ? 1 : 0;
  });
}

/** get_free_time: a week (Monday to Sunday) of free time by rating, day and activity. */
export async function getFreeTime(ctx: ReadContext, args: Args): Promise<unknown> {
  const profile = await ctx.get('free_time_profile', PROFILE_ID);
  if (!profile) {
    throw new ToolInputError('Life OS has not shared free time yet. Ask the user to allow Free time in Settings → Claude and open the app once.');
  }
  let reference = dayKey(ctx.now, ctx.timeZone);
  if (args.weekOf !== undefined) {
    if (typeof args.weekOf !== 'string' || !parseDayKey(args.weekOf)) throw new ToolInputError('weekOf must be a date like 2026-03-01.');
    reference = args.weekOf;
  }
  const start = startOfWeekKey(reference);
  const end = addDays(start, 6);
  const previousStart = addDays(start, -7);

  const ratings = ratingsOf(profile);
  const entries = entriesOf(await ctx.list(['free_time_entry']));
  const byRating = (items: Entry[]) => {
    const minutes: Record<string, number> = { productive: 0, neutral: 0, unproductive: 0, unrated: 0 };
    for (const item of items) {
      const rating = ratings.get(item.key)?.rating ?? 'unrated';
      minutes[rating] = (minutes[rating] ?? 0) + item.minutes;
    }
    return { total: Object.values(minutes).reduce((a, b) => a + b, 0), minutes };
  };

  const week = entries.filter((e) => e.date >= start && e.date <= end);
  const previous = entries.filter((e) => e.date >= previousStart && e.date < start);
  const weekTotals = byRating(week), previousTotals = byRating(previous);

  const byDay = new Map<string, Entry[]>();
  for (const item of week) byDay.set(item.date, [...(byDay.get(item.date) ?? []), item]);
  const days = [...byDay.entries()].map(([date, items]) => ({
    date,
    totalMinutes: items.reduce((sum, item) => sum + item.minutes, 0),
    entries: items.map((item) => ({
      id: item.record.id, activity: item.activity, minutes: item.minutes, rating: ratings.get(item.key)?.rating ?? null,
    })),
  }));

  // Each day's split as Life OS worked it out (the last week), with what is logged of it.
  const minutesOf = (value: unknown): number | undefined =>
    typeof value === 'number' && Number.isFinite(value) && value >= 0 ? Math.round(value) : undefined;
  const daySplits: Array<[string, Payload]> = [];
  for (const record of await ctx.list(['free_time_day'])) {
    const { date } = record.payload;
    if (typeof date !== 'string' || date.length !== 10 || !parseDayKey(date) || date < start || date > end) continue;
    const active = minutesOf(record.payload.activeMinutes), busy = minutesOf(record.payload.calendarMinutes);
    const focused = minutesOf(record.payload.focusMinutes), free = minutesOf(record.payload.freeMinutes);
    if (active === undefined || busy === undefined || focused === undefined || free === undefined) continue;
    const logged = (byDay.get(date) ?? []).reduce((sum, item) => sum + item.minutes, 0);
    const split: Payload = {
      date, activeMinutes: active, calendarMinutes: busy, focusMinutes: focused,
      freeMinutes: free, loggedMinutes: logged, unloggedMinutes: Math.max(0, free - logged),
    };
    if (Array.isArray(record.payload.focus)) {
      split.focus = (record.payload.focus as unknown[]).flatMap((item) => {
        if (typeof item !== 'object' || item === null) return [];
        const { label } = item as Payload;
        const minutes = minutesOf((item as Payload).minutes);
        return typeof label === 'string' && label.length > 0 && minutes !== undefined ? [{ label, minutes }] : [];
      });
    }
    daySplits.push([date, split]);
  }
  daySplits.sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));

  const activities = new Map<string, { key: string; title: string; minutes: number; days: Set<string> }>();
  for (const item of week) {
    const activity = activities.get(item.key) ?? { key: item.key, title: item.activity, minutes: 0, days: new Set<string>() };
    activity.title = item.activity;
    activity.minutes += item.minutes;
    activity.days.add(item.date);
    activities.set(item.key, activity);
  }
  const ordered = [...activities.values()].sort((a, b) =>
    a.minutes !== b.minutes ? b.minutes - a.minutes : a.key < b.key ? -1 : a.key > b.key ? 1 : 0);

  const result: Payload = {
    timeZone: ctx.timeZone, weekStart: start, weekEnd: end,
    totalMinutes: weekTotals.total, minutesByRating: weekTotals.minutes, days,
    daySplits: daySplits.map(([, split]) => split),
    activities: ordered.map((activity) => {
      const rated = ratings.get(activity.key);
      return {
        activity: activity.title, minutes: activity.minutes, days: activity.days.size, rating: rated?.rating ?? null,
        ...(rated?.ratedBy !== undefined ? { ratedBy: rated.ratedBy } : {}),
        ...(rated?.reason !== undefined ? { reason: rated.reason } : {}),
      };
    }),
    unratedActivities: ordered.filter((activity) => !ratings.has(activity.key)).map((activity) => activity.title),
    previousWeek: { weekStart: previousStart, totalMinutes: previousTotals.total, minutesByRating: previousTotals.minutes },
  };
  if (week.length === 0) {
    result.note = 'No free time was logged this week. The user logs it in the evening reflection or under Free time; Life OS shares the last 12 weeks.';
  }
  return result;
}

export interface RatingDraft { activity: string; rating: Rating; reason: string }

/** The shape rules of rate_free_time (ToolWrite.parse in StandardCore). */
export function parseRatings(args: Args): RatingDraft[] {
  const items = Array.isArray(args.ratings) ? args.ratings : [];
  if (items.length < 1 || items.length > RATINGS_PER_CALL) {
    throw new ToolInputError(`ratings must list 1 to ${RATINGS_PER_CALL} activities.`);
  }
  const seen = new Set<string>();
  return items.map((item, index) => {
    const o = typeof item === 'object' && item !== null ? (item as Payload) : {};
    const activity = typeof o.activity === 'string' ? collapse(o.activity) : '';
    if (!activity || length(activity) > ACTIVITY_LIMIT) {
      throw new ToolInputError(`ratings[${index}].activity must have 1 to ${ACTIVITY_LIMIT} characters.`);
    }
    if (!isRating(o.rating)) throw new ToolInputError(`ratings[${index}].rating must be productive, neutral or unproductive.`);
    const reason = collapse(typeof o.reason === 'string' ? o.reason : '');
    if (length(reason) > REASON_LIMIT) throw new ToolInputError(`ratings[${index}].reason may be at most ${REASON_LIMIT} characters.`);
    const key = activityKey(activity);
    if (seen.has(key)) throw new ToolInputError(`“${activity}” is listed twice.`);
    seen.add(key);
    return { activity, rating: o.rating, reason };
  });
}

/**
 * Checks rate_free_time against the shared data and returns the profile as the device will
 * have it afterwards: only activities logged in the last 12 weeks, never over the user's own
 * ratings, at most 300 rated activities. All ratings of a call are saved together or none.
 */
export function rateFreeTime(args: Args, profile: MirrorRecord | null, entryRecords: MirrorRecord[], now: Date, timeZone: string): Payload {
  const drafts = parseRatings(args);
  if (!profile) {
    throw new ToolInputError('Life OS has not shared free time yet. Ask the user to allow Free time in Settings → Claude and open the app once.');
  }
  const from = addDays(dayKey(now, timeZone), -SHARED_DAYS);
  const logged = new Set(entriesOf(entryRecords).filter((e) => e.date >= from).map((e) => e.key));
  const unknown = drafts.find((draft) => !logged.has(activityKey(draft.activity)));
  if (unknown) {
    throw new ToolInputError(`No free time called “${unknown.activity}” was logged in the last 12 weeks. Rate only activities get_free_time lists.`);
  }
  const ratings = ratingsOf(profile);
  const updatedAt = formatZoned(now, timeZone);
  for (const draft of drafts) {
    const key = activityKey(draft.activity);
    const old = ratings.get(key);
    if (old?.ratedBy === 'user') {
      throw new ToolInputError(`The user rated “${old.activity}” as ${TITLES[old.rating].toLowerCase()} themselves. Leave it out; they can change it in Free time.`);
    }
    if (!old && ratings.size >= RATING_LIMIT) {
      throw new ToolInputError(`There are already ${RATING_LIMIT} rated activities. Remove some in Free time first.`);
    }
    ratings.set(key, { activity: draft.activity, rating: draft.rating, ...(draft.reason ? { reason: draft.reason } : {}), ratedBy: 'claude', updatedAt });
  }
  return {
    ratings: [...ratings.entries()].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)).map(([, rated]) => ({
      activity: rated.activity, rating: rated.rating,
      ...(rated.reason ? { reason: rated.reason } : {}),
      ...(rated.ratedBy !== undefined ? { ratedBy: rated.ratedBy } : {}),
      ...(rated.updatedAt !== undefined ? { updatedAt: rated.updatedAt } : {}),
    })),
    options: { ratings: [...RATINGS] },
  };
}

export interface FreeTimeLogResult {
  /** The entry the time is added to, or null for a new entry (the command's assigned id). */
  id: string | null;
  payload: Payload;
}

/**
 * Checks log_free_time (FreeTimeLogDraft, ToolWriteParser and FreeTimeLog.add in StandardCore)
 * and returns the entry as the device will have it afterwards: added to the activity's entry
 * of that day if it has one, else a new entry. Only today and the six days before; a day's
 * entries together stay within 24 hours.
 */
export function logFreeTime(args: Args, entryRecords: MirrorRecord[], now: Date, timeZone: string): FreeTimeLogResult {
  if (args.date === undefined || args.date === null) throw new ToolInputError('date is required.');
  if (typeof args.date !== 'string' || args.date.length !== 10 || !parseDayKey(args.date)) {
    throw new ToolInputError('date must be a date like 2026-03-01.');
  }
  const date = args.date;
  const activity = typeof args.activity === 'string' ? collapse(args.activity) : '';
  if (!activity || length(activity) > ACTIVITY_LIMIT) throw new ToolInputError(`activity must have 1 to ${ACTIVITY_LIMIT} characters.`);
  const minutes = args.minutes;
  if (typeof minutes !== 'number' || !Number.isInteger(minutes) || minutes < 1 || minutes > DAY_MINUTES) {
    throw new ToolInputError(`minutes must be a whole number from 1 to ${DAY_MINUTES}.`);
  }
  const today = dayKey(now, timeZone);
  const first = addDays(today, -LOG_DAYS_BACK);
  if (date < first || date > today) {
    throw new ToolInputError(`date must be today or one of the ${LOG_DAYS_BACK} days before (${first} to ${today}).`);
  }

  const day = entriesOf(entryRecords).filter((entry) => entry.date === date);
  const key = activityKey(activity);
  const existing = day.find((entry) => entry.key === key);
  const updated = existing ? Math.min(existing.minutes + minutes, DAY_MINUTES) : minutes;
  const total = day.reduce((sum, entry) => sum + (entry === existing ? 0 : entry.minutes), 0) + updated;
  if (total > DAY_MINUTES) {
    throw new ToolInputError(`A day has 24 hours. Together the entries of this day would be ${duration(total)}.`);
  }
  const stamp = formatZoned(now, timeZone);
  if (existing) {
    return { id: existing.record.id, payload: { ...existing.record.payload, minutes: updated, updatedAt: stamp } };
  }
  return { id: null, payload: { date, activity, minutes, createdAt: stamp, updatedAt: stamp } };
}
