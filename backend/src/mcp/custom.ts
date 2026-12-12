import type { MirrorRecord } from '../bridge/mirror.js';
import { dayKey, formatZoned, parseDateTime, parseDayKey, zonedDateTime } from '../lib/time.js';
import { ToolInputError } from './reads.js';

/**
 * Checks for the custom-module tools that a JSON schema cannot express. A port of the rules in
 * StandardCore (CustomModules.swift): the device validates every command again before it
 * applies it, so these checks only give Claude an early, precise error.
 */

type Args = Record<string, unknown>;
type Payload = Record<string, unknown>;

export interface CustomField {
  id: string;
  name: string;
  type: 'number' | 'text' | 'toggle' | 'rating' | 'date' | 'choice';
  unit?: string;
  choices?: string[];
  required?: boolean;
  minimum?: number;
  maximum?: number;
}

const MEASURABLE = new Set(['number', 'rating', 'toggle']);
const NAME_LENGTH = 40;
const FIELD_COUNT = 12;
const TEXT_VALUE_LENGTH = 1000;
const NOTE_LENGTH = 2000;

const segmenter = new Intl.Segmenter();
const length = (text: string) => [...segmenter.segment(text)].length;
const fieldsOf = (payload: Payload): CustomField[] => (Array.isArray(payload.fields) ? (payload.fields as CustomField[]) : []);
const removedOf = (payload: Payload): CustomField[] => (Array.isArray(payload.removedFields) ? (payload.removedFields as CustomField[]) : []);
const typeTitle: Record<string, string> = { number: 'number', text: 'text', toggle: 'yes / no', rating: 'rating', date: 'date', choice: 'choice' };

function checkField(field: CustomField): void {
  if (!/^[a-z][a-z0-9_]{0,31}$/.test(field.id)) {
    throw new ToolInputError(`Field id ${field.id} must start with a letter and use only a–z, 0–9 and _ (at most 32).`);
  }
  const name = field.name.trim();
  if (length(name) < 1 || length(name) > NAME_LENGTH) throw new ToolInputError(`The name of field ${field.id} must have 1 to ${NAME_LENGTH} characters.`);
  if (field.type === 'choice') {
    const choices = field.choices ?? [];
    if (choices.length < 2 || choices.length > 20) throw new ToolInputError(`Choice field ${field.id} needs 2 to 20 options.`);
    const seen = new Set<string>();
    for (const choice of choices) {
      const trimmed = choice.trim();
      if (length(trimmed) < 1 || length(trimmed) > 40) throw new ToolInputError(`Options of field ${field.id} must have 1 to 40 characters.`);
      if (seen.has(trimmed.toLowerCase())) throw new ToolInputError(`Field ${field.id} lists the option ${trimmed} twice.`);
      seen.add(trimmed.toLowerCase());
    }
  }
  if (field.type === 'number' && typeof field.minimum === 'number' && typeof field.maximum === 'number' && field.minimum > field.maximum) {
    throw new ToolInputError(`The minimum of field ${field.id} is above its maximum.`);
  }
}

/** Validates a whole definition (the payload shape of a custom_module record). */
export function checkDefinition(definition: Payload): void {
  const name = String(definition.name ?? '').trim();
  if (length(name) < 1 || length(name) > NAME_LENGTH) throw new ToolInputError(`The module name must have 1 to ${NAME_LENGTH} characters.`);
  const fields = fieldsOf(definition);
  if (fields.length < 1 || fields.length > FIELD_COUNT) throw new ToolInputError(`A module needs 1 to ${FIELD_COUNT} fields.`);
  const ids = new Set<string>();
  for (const field of fields) {
    checkField(field);
    if (ids.has(field.id)) throw new ToolInputError(`The field id ${field.id} is used twice.`);
    ids.add(field.id);
  }
  for (const removed of removedOf(definition)) {
    if (ids.has(removed.id)) throw new ToolInputError(`The field id ${removed.id} is also listed as removed.`);
  }
  const primary = definition.primaryFieldId;
  if (typeof primary === 'string') {
    const field = fields.find((f) => f.id === primary);
    if (!field) throw new ToolInputError(`primaryFieldId ${primary} is not a field of this module.`);
    if (!MEASURABLE.has(field.type)) throw new ToolInputError('The charted field must be a number, rating or yes/no field.');
  }
  if (typeof definition.dailyGoal === 'number' && !(definition.dailyGoal > 0)) throw new ToolInputError('dailyGoal must be greater than 0.');
}

/** `create_custom_module` arguments as a definition, with the app's defaults. */
export function definitionFromArgs(args: Args): Payload {
  const fields = (args.fields as CustomField[]) ?? [];
  const primary = args.primaryFieldId === undefined ? fields.find((f) => MEASURABLE.has(f.type))?.id ?? null : args.primaryFieldId;
  const primaryType = fields.find((f) => f.id === primary)?.type;
  const defaultAggregation = primaryType === 'rating' ? 'average' : primaryType ? 'sum' : 'count';
  return {
    name: args.name, symbol: args.symbol ?? 'square.grid.2x2.fill', fields,
    primaryFieldId: primary, aggregation: args.aggregation ?? defaultAggregation, chart: args.chart ?? 'bar',
    showOnHome: args.showOnHome ?? true, dailyGoal: args.dailyGoal ?? null,
  };
}

/** Applies `update_custom_module` arguments to a stored definition (same rules as CustomModulePatch). */
export function applyModulePatch(current: Payload, args: Args): Payload {
  const keys = ['name', 'symbol', 'addFields', 'updateFields', 'removeFieldIds', 'primaryFieldId', 'aggregation', 'chart', 'showOnHome', 'dailyGoal'];
  if (!keys.some((k) => args[k] !== undefined)) throw new ToolInputError('The change is empty.');
  const next: Payload = { ...current };
  let fields = [...fieldsOf(current)];
  let removed = [...removedOf(current)];
  if (typeof args.name === 'string') next.name = args.name;
  if (typeof args.symbol === 'string') next.symbol = args.symbol;
  for (const id of (args.removeFieldIds as string[] | undefined) ?? []) {
    const field = fields.find((f) => f.id === id);
    if (!field) throw new ToolInputError(`removeFieldIds: ${id} is not a field of this module.`);
    fields = fields.filter((f) => f.id !== id);
    removed = [...removed.filter((f) => f.id !== id), field];
    if (next.primaryFieldId === id) next.primaryFieldId = null;
  }
  for (const update of (args.updateFields as Array<Partial<CustomField> & { id: string }> | undefined) ?? []) {
    const index = fields.findIndex((f) => f.id === update.id);
    if (index < 0) throw new ToolInputError(`updateFields: ${update.id} is not a field of this module.`);
    const field = { ...fields[index]! };
    for (const key of ['name', 'unit', 'choices', 'required', 'minimum', 'maximum'] as const) {
      if (update[key] !== undefined) (field as Record<string, unknown>)[key] = update[key];
    }
    fields[index] = field;
  }
  for (const field of (args.addFields as CustomField[] | undefined) ?? []) {
    if (fields.some((f) => f.id === field.id)) throw new ToolInputError(`addFields: a field with id ${field.id} already exists.`);
    const old = removed.find((f) => f.id === field.id);
    if (old) {
      if (old.type !== field.type) throw new ToolInputError(`addFields: the id ${field.id} belonged to a removed ${typeTitle[old.type]} field. Choose another id.`);
      removed = removed.filter((f) => f.id !== field.id);
    }
    fields.push(field);
  }
  next.fields = fields;
  next.removedFields = removed;
  for (const key of ['primaryFieldId', 'aggregation', 'chart', 'showOnHome', 'dailyGoal']) {
    if (args[key] !== undefined) next[key] = args[key];
  }
  return next;
}

function isDayKey(value: unknown): value is string {
  return typeof value === 'string' && value.length === 10 && parseDayKey(value) !== null;
}

/** Validates entry values against the module and merges them into `existing` (null removes a value). */
export function normalizeEntryValues(module: Payload, input: Payload, existing: Payload | null, note: string): Payload {
  const fields = fieldsOf(module);
  const result: Payload = { ...(existing ?? {}) };
  for (const key of Object.keys(input).sort()) {
    const value = input[key];
    const field = fields.find((f) => f.id === key);
    if (!field) throw new ToolInputError(`Unknown field ${key}. The fields of this module are: ${fields.map((f) => f.id).join(', ')}.`);
    if (value === null || value === undefined) {
      delete result[key];
      continue;
    }
    switch (field.type) {
      case 'number':
        if (typeof value !== 'number' || !Number.isFinite(value)) throw new ToolInputError(`${key} must be a number.`);
        if (typeof field.minimum === 'number' && value < field.minimum) throw new ToolInputError(`${key} must be at least ${field.minimum}.`);
        if (typeof field.maximum === 'number' && value > field.maximum) throw new ToolInputError(`${key} must be at most ${field.maximum}.`);
        result[key] = value;
        break;
      case 'text': {
        if (typeof value !== 'string') throw new ToolInputError(`${key} must be text.`);
        const trimmed = value.trim();
        if (trimmed === '') { delete result[key]; break; }
        if (length(trimmed) > TEXT_VALUE_LENGTH) throw new ToolInputError(`${key} may have at most ${TEXT_VALUE_LENGTH} characters.`);
        result[key] = trimmed;
        break;
      }
      case 'toggle':
        if (typeof value !== 'boolean') throw new ToolInputError(`${key} must be true or false.`);
        result[key] = value;
        break;
      case 'rating':
        if (typeof value !== 'number' || !Number.isInteger(value) || value < 1 || value > 5) throw new ToolInputError(`${key} must be a whole number from 1 to 5.`);
        result[key] = value;
        break;
      case 'date':
        if (!isDayKey(value)) throw new ToolInputError(`${key} must be a date like 2026-03-01.`);
        result[key] = value;
        break;
      case 'choice': {
        const wanted = typeof value === 'string' ? value.trim().toLowerCase() : null;
        const match = (field.choices ?? []).find((c) => c.toLowerCase() === wanted);
        if (!match) throw new ToolInputError(`${key} must be one of: ${(field.choices ?? []).join(', ')}.`);
        result[key] = match;
        break;
      }
    }
  }
  for (const field of fields) {
    if (field.required && result[field.id] === undefined) throw new ToolInputError(`${field.name} (${field.id}) is required.`);
  }
  if (!fields.some((f) => result[f.id] !== undefined) && note.trim() === '') throw new ToolInputError('An entry needs at least one value or a note.');
  if (length(note) > NOTE_LENGTH) throw new ToolInputError(`The note may have at most ${NOTE_LENGTH} characters.`);
  return result;
}

/** `YYYY-MM-DD` (noon that day) or a date-time with offset; null when absent. */
export function entryDate(value: unknown, timeZone: string): Date | null {
  if (value === undefined || value === null) return null;
  if (isDayKey(value)) {
    const p = parseDayKey(value)!;
    return zonedDateTime(p.year, p.month, p.day, 12, 0, timeZone);
  }
  const date = parseDateTime(value);
  if (!date) throw new ToolInputError('date must be YYYY-MM-DD or an ISO 8601 date-time with offset.');
  return date;
}

export interface CustomWriteContext {
  target: MirrorRecord | null;
  moduleRecord: (id: string) => Promise<MirrorRecord | null>;
  now: Date;
  timeZone: string;
}

/**
 * Checks a custom-module write and returns the optimistic mirror payload for entries
 * (module changes wait for the user, so the mirror keeps the current definition).
 * Returns undefined for tools that are not custom-module writes.
 */
export async function checkCustomWrite(toolName: string, args: Args, ctx: CustomWriteContext): Promise<Payload | null | undefined> {
  switch (toolName) {
    case 'create_custom_module':
      checkDefinition(definitionFromArgs(args));
      return null;
    case 'update_custom_module':
      checkDefinition(applyModulePatch(ctx.target!.payload, args));
      return null;
    case 'add_custom_entry': {
      const moduleId = String(args.moduleId ?? '');
      const module = await ctx.moduleRecord(moduleId);
      if (!module) throw new ToolInputError(`No custom module with id ${moduleId} is shared with Claude.`);
      const note = typeof args.note === 'string' ? args.note.trim() : '';
      const values = normalizeEntryValues(module.payload, (args.values ?? {}) as Payload, null, note);
      const date = entryDate(args.date, ctx.timeZone) ?? ctx.now;
      return { moduleId, date: formatZoned(date, ctx.timeZone), day: dayKey(date, ctx.timeZone), values, ...(note ? { note } : {}) };
    }
    case 'update_custom_entry': {
      const entry = ctx.target!;
      const moduleId = String(entry.payload.moduleId ?? '');
      const module = await ctx.moduleRecord(moduleId);
      if (!module) throw new ToolInputError(`The module of entry ${entry.id} is not shared with Claude.`);
      const keys = ['values', 'date', 'note'];
      if (!keys.some((k) => args[k] !== undefined)) throw new ToolInputError('The change is empty.');
      const note = typeof args.note === 'string' ? args.note.trim() : String(entry.payload.note ?? '');
      const values = normalizeEntryValues(module.payload, (args.values ?? {}) as Payload, (entry.payload.values ?? {}) as Payload, note);
      const date = entryDate(args.date, ctx.timeZone);
      const next: Payload = { ...entry.payload, values };
      if (date) Object.assign(next, { date: formatZoned(date, ctx.timeZone), day: dayKey(date, ctx.timeZone) });
      if (note) next.note = note; else delete next.note;
      return next;
    }
    default:
      return undefined;
  }
}
