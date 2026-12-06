import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { authorize } from '../src/lib/authorizer.js';
import { availableTools, toolNamed } from '../src/lib/catalog.js';
import { AI_MODULES, defaultPermissions, noPermissions, parsePermissions } from '../src/lib/permissions.js';
import { normalizeScopes, scopesAllow, SUPPORTED_SCOPES } from '../src/lib/scopes.js';
import { validateArguments } from '../src/lib/validator.js';
import { catalog } from './helpers.js';

// These cases mirror ClaudePolicyTests.swift so the server and the device enforce the same policy.

describe('tool catalog', () => {
  it('is identical to the copy bundled in the iOS app', () => {
    const shared = readFileSync(fileURLToPath(new URL('../../shared/tool-catalog.json', import.meta.url)), 'utf8');
    const bundled = readFileSync(
      fileURLToPath(new URL('../../ios/Packages/StandardCore/Sources/StandardCore/Resources/tool-catalog.json', import.meta.url)),
      'utf8',
    );
    expect(JSON.parse(bundled)).toEqual(JSON.parse(shared));
  });

  it('covers every module and the tools required by the specification', () => {
    expect(new Set(catalog.modules)).toEqual(new Set(AI_MODULES));
    for (const tool of catalog.tools) {
      expect(tool.inputSchema.type).toBe('object');
      expect(tool.inputSchema.additionalProperties).toBe(false);
    }
    for (const name of ['get_calendar_events', 'create_task', 'complete_task', 'search_journal', 'get_sleep_summary', 'get_weekly_summary', 'request_deletion']) {
      expect(toolNamed(catalog, name), name).toBeDefined();
    }
  });

  it('offers tools according to permissions', () => {
    const names = new Set(availableTools(catalog, defaultPermissions()).map((t) => t.name));
    expect(names.has('search_journal')).toBe(false);
    expect(names.has('get_sleep_summary')).toBe(false);
    expect(names.has('create_task')).toBe(true);
    const p = defaultPermissions();
    p.modules.tasks = 'readOnly';
    p.modules.health = 'readWrite';
    const restricted = new Set(availableTools(catalog, p).map((t) => t.name));
    expect(restricted.has('get_tasks')).toBe(true);
    expect(restricted.has('create_task')).toBe(false);
    expect(restricted.has('get_sleep_summary')).toBe(false);
    p.healthDataAuthorized = true;
    expect(availableTools(catalog, p).some((t) => t.name === 'get_sleep_summary')).toBe(true);
    expect(availableTools(catalog, noPermissions()).some((t) => t.name === 'request_deletion')).toBe(false);
  });
});

describe('authorizer', () => {
  const permissions = () => ({ ...defaultPermissions(), externalAccessEnabled: true });

  it('executes reads and denies unknown tools and disabled modules', () => {
    expect(authorize(catalog, 'get_tasks', { view: 'today' }, permissions(), 'inApp').kind).toBe('execute');
    expect(authorize(catalog, 'drop_database', {}, permissions(), 'inApp').kind).toBe('denied');
    expect(authorize(catalog, 'search_journal', {}, permissions(), 'inApp').kind).toBe('denied');
  });

  it('read-only modules reject writes with the same message as the app', () => {
    const p = permissions();
    p.modules.tasks = 'readOnly';
    expect(authorize(catalog, 'create_task', { title: 'x' }, p, 'inApp')).toEqual({ kind: 'denied', reason: 'Claude may only read Tasks.' });
  });

  it('requires explicit health authorisation', () => {
    const p = permissions();
    p.modules.health = 'readOnly';
    expect(authorize(catalog, 'get_sleep_summary', {}, p, 'inApp').kind).toBe('denied');
    p.healthDataAuthorized = true;
    expect(authorize(catalog, 'get_sleep_summary', { days: 7 }, p, 'inApp').kind).toBe('execute');
  });

  it('never executes deletions', () => {
    expect(authorize(catalog, 'request_deletion', { entityType: 'task', id: '6A3C3A64-6B0E-4E64-9C9A-4E1D3B7C1F00' }, permissions(), 'external').kind).toBe('pendingDeletion');
    expect(authorize(catalog, 'request_deletion', { entityType: 'journal_entry', id: 'x' }, permissions(), 'external').kind).toBe('denied');
    expect(authorize(catalog, 'request_deletion', { entityType: 'spaceship', id: 'x' }, permissions(), 'external').kind).toBe('denied');
  });

  it('confirms in-app writes unless auto-apply, plans and Apple Calendar always', () => {
    const args = { title: 'Buy milk', priority: 'high' };
    expect(authorize(catalog, 'create_task', args, permissions(), 'inApp').kind).toBe('requireConfirmation');
    const auto = { ...permissions(), autoApplyInAppChanges: true };
    expect(authorize(catalog, 'create_task', args, auto, 'inApp').kind).toBe('execute');
    expect(authorize(catalog, 'create_task', args, permissions(), 'external').kind).toBe('execute');
    const plan = { date: '2026-06-10', blocks: [{ title: 'Study', start: '2026-06-10T09:00:00+02:00', end: '2026-06-10T10:00:00+02:00' }] };
    expect(authorize(catalog, 'create_daily_plan', plan, auto, 'external').kind).toBe('requireConfirmation');
    const event = { title: 'Dentist', start: '2026-06-10T09:00:00+02:00', end: '2026-06-10T10:00:00+02:00', destination: 'apple' };
    expect(authorize(catalog, 'create_calendar_event', event, auto, 'external').kind).toBe('requireConfirmation');
    expect(authorize(catalog, 'update_calendar_event', { id: 'abc', title: 'x' }, auto, 'external', true).kind).toBe('requireConfirmation');
  });

  it('honours the external access switch and rejects invalid input', () => {
    const off = { ...permissions(), externalAccessEnabled: false };
    expect(authorize(catalog, 'get_tasks', {}, off, 'external').kind).toBe('denied');
    expect(authorize(catalog, 'get_tasks', {}, off, 'inApp').kind).toBe('execute');
    const decision = authorize(catalog, 'create_task', { title: '', secret: true }, permissions(), 'external');
    expect(decision.kind === 'denied' && decision.reason.startsWith('Invalid input')).toBe(true);
  });
});

describe('argument validator (parity with ToolArgumentValidator.swift)', () => {
  const schema = {
    type: 'object', additionalProperties: false, required: ['title'],
    properties: {
      title: { type: 'string', minLength: 1, maxLength: 5 },
      count: { type: 'integer', minimum: 1, maximum: 3 },
      mode: { type: 'string', enum: ['a', 'b'] },
      time: { type: 'string', pattern: '^\\d{2}:\\d{2}$' },
      tags: { type: 'array', items: { type: 'string' }, maxItems: 2 },
    },
  };
  const error = (args: unknown) => validateArguments(args, schema).message ?? null;

  it('accepts valid input and explicit nulls', () => {
    expect(error({ title: 'Hi', count: 2, mode: 'a', time: '09:30', tags: ['x'] })).toBeNull();
    expect(error({ title: 'Hi', count: null })).toBeNull();
  });

  it('produces the same messages as the app', () => {
    expect(error({})).toBe('title: is required');
    expect(error({ title: 'toolong' })).toBe('title: must have at most 5 characters');
    expect(error({ title: 'ok', count: 1.5 })).toBe('count: must be an integer');
    expect(error({ title: 'ok', count: 9 })).toBe('count: must be ≤ 3');
    expect(error({ title: 'ok', mode: 'c' })).toBe('mode: must be one of a, b');
    expect(error({ title: 'ok', time: '9:30' })).toBe('time: has an invalid format');
    expect(error({ title: 'ok', tags: ['a', 'b', 'c'] })).toBe('tags: allows at most 2 items');
    expect(error({ title: 'ok', tags: [1] })).toBe('tags[0]: must be a string');
    expect(error({ title: 'ok', extra: 1 })).toBe('extra: is not allowed');
    expect(error('string')).toBe('must be an object');
  });
});

describe('permissions and scopes', () => {
  it('parses the app JSON and fails closed', () => {
    const parsed = parsePermissions({ modules: { tasks: 'readWrite', journal: 'bogus' }, externalAccessEnabled: true });
    expect(parsed?.modules.tasks).toBe('readWrite');
    expect(parsed?.modules.journal).toBe('off');
    expect(parsed?.modules.calendar).toBe('off');
    expect(parsed?.healthDataAuthorized).toBe(false);
    expect(parsePermissions('nope')).toBeNull();
  });

  it('write scope implies read; unknown scopes are dropped', () => {
    expect(scopesAllow(['tasks:write'], 'tasks', 'read')).toBe(true);
    expect(scopesAllow(['tasks:read'], 'tasks', 'create')).toBe(false);
    expect(scopesAllow(['tasks:read'], 'calendar', 'read')).toBe(false);
    expect(normalizeScopes(['admin', 'tasks:read', 'tasks:read'])).toEqual(['tasks:read']);
    expect(SUPPORTED_SCOPES).toHaveLength(AI_MODULES.length * 2);
  });
});
