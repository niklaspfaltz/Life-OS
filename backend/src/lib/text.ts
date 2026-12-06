/** Case- and diacritic-insensitive matching, equivalent to `TextSearch` in StandardCore. */

export function fold(text: string): string {
  return text.normalize('NFD').replace(/\p{M}+/gu, '').toLocaleLowerCase('en-US');
}

export function normalize(text: string): string {
  return fold(text).trim();
}

/** True when every whitespace-separated term occurs in at least one field. */
export function matches(query: string | undefined | null, fields: Array<string | undefined | null>): boolean {
  const terms = normalize(query ?? '').split(/\s+/).filter(Boolean);
  if (terms.length === 0) return true;
  const haystack = fields.filter((f): f is string => typeof f === 'string').map(normalize);
  return terms.every((term) => haystack.some((h) => h.includes(term)));
}

export function truncate(text: string, length: number): string {
  const chars = Array.from(text);
  if (chars.length <= length) return text;
  return chars.slice(0, length).join('').trimEnd() + '…';
}

/** A short excerpt around the first occurrence of the first query term. */
export function excerpt(text: string, query: string | undefined | null, radius = 80): string {
  const collapsed = text.replace(/[\r\n]+/g, ' ');
  const term = normalize(query ?? '').split(/\s+/).filter(Boolean)[0];
  if (!term) return truncate(collapsed, radius * 2);
  const chars = Array.from(collapsed);
  const foldedChars = chars.map((c) => fold(c));
  // Find the term on folded characters so offsets map back to the original text.
  const joined = foldedChars.join('');
  const index = joined.indexOf(term);
  if (index < 0) return truncate(collapsed, radius * 2);
  let charOffset = 0, consumed = 0;
  while (charOffset < foldedChars.length && consumed + (foldedChars[charOffset]?.length ?? 0) <= index) {
    consumed += foldedChars[charOffset]?.length ?? 0;
    charOffset += 1;
  }
  const termChars = Array.from(term).length;
  const start = Math.max(0, charOffset - radius);
  const end = Math.min(chars.length, charOffset + termChars + radius);
  let result = chars.slice(start, end).join('').trim();
  if (start > 0) result = '…' + result;
  if (end < chars.length) result += '…';
  return result;
}
