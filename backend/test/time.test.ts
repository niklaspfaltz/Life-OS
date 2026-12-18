import { describe, expect, it } from 'vitest';
import { Sealer } from '../src/lib/crypto.js';
import { excerpt, matches } from '../src/lib/text.js';
import {
  addDays, dayInterval, dayKey, formatZoned, parseDateTime, parseDayKey, startOfWeekKey, zonedDateTime,
} from '../src/lib/time.js';
import { TEST_KEY } from './helpers.js';

describe('time zone math', () => {
  const tz = 'Europe/Berlin';

  it('computes local days and offsets', () => {
    expect(dayKey(new Date('2026-06-09T22:30:00Z'), tz)).toBe('2026-06-10');
    expect(formatZoned(new Date('2026-06-10T07:00:00Z'), tz)).toBe('2026-06-10T09:00:00+02:00');
    expect(formatZoned(new Date('2026-01-10T07:00:00Z'), tz)).toBe('2026-01-10T08:00:00+01:00');
    expect(formatZoned(new Date('2026-01-10T07:00:00Z'), 'America/New_York')).toBe('2026-01-10T02:00:00-05:00');
  });

  it('handles daylight saving transitions', () => {
    const spring = dayInterval('2026-03-29', tz);
    expect((spring.end.getTime() - spring.start.getTime()) / 3600_000).toBe(23);
    const autumn = dayInterval('2026-10-25', tz);
    expect((autumn.end.getTime() - autumn.start.getTime()) / 3600_000).toBe(25);
    // 02:30 does not exist on the spring-forward day; it resolves forward.
    expect(formatZoned(zonedDateTime(2026, 3, 29, 2, 30, tz), tz)).toBe('2026-03-29T03:30:00+02:00');
    expect(formatZoned(zonedDateTime(2026, 3, 29, 9, 0, tz), tz)).toBe('2026-03-29T09:00:00+02:00');
  });

  it('validates days and date-times', () => {
    expect(parseDayKey('2026-02-31')).toBeNull();
    expect(parseDayKey('2026-02-28')).toEqual({ year: 2026, month: 2, day: 28 });
    expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
    expect(startOfWeekKey('2026-06-14')).toBe('2026-06-08'); // Sunday → Monday
    expect(parseDateTime('2026-06-10T09:00:00')).toBeNull(); // offset required
    expect(parseDateTime('2026-06-10T09:00:00+02:00')?.toISOString()).toBe('2026-06-10T07:00:00.000Z');
  });
});

describe('text search', () => {
  it('folds case and diacritics', () => {
    expect(matches('zurich', ['Trip to Zürich'])).toBe(true);
    expect(matches('geneva', ['Trip to Zürich', null])).toBe(false);
  });

  it('builds excerpts around the first term', () => {
    const text = 'a '.repeat(100) + 'needle here ' + 'b '.repeat(100);
    const result = excerpt(text, 'NEEDLE', 10);
    expect(result).toContain('needle');
    expect(result.startsWith('…')).toBe(true);
    expect(result.endsWith('…')).toBe(true);
  });
});

describe('sealer', () => {
  it('round-trips and binds associated data', () => {
    const sealer = new Sealer(TEST_KEY);
    const sealed = sealer.sealJSON({ secret: 'journal text' }, 'aad-1');
    expect(sealed).not.toContain('journal');
    expect(sealer.openJSON(sealed, 'aad-1')).toEqual({ secret: 'journal text' });
    expect(() => sealer.open(sealed, 'aad-2')).toThrow();
  });
});
