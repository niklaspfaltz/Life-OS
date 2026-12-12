import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import { runParityFixture, type ParityFixture } from '../src/mcp/parity.js';

const read = (relative: string) => readFileSync(fileURLToPath(new URL(relative, import.meta.url)), 'utf8');

describe('read-tool parity fixture', () => {
  const raw = read('../../shared/fixtures/read-parity.json');
  const fixture = JSON.parse(raw) as ParityFixture;

  it('matches the stored expectations (regenerate with scripts/read-parity.mjs after intended changes)', async () => {
    const actual = await runParityFixture(fixture);
    fixture.calls.forEach((call, i) => expect({ tool: call.tool, result: actual[i] }).toEqual({ tool: call.tool, result: call.expected }));
  });

  it('is the same file the Swift tests use', () => {
    expect(read('../../ios/Packages/StandardCore/Tests/StandardCoreTests/Fixtures/read-parity.json')).toBe(raw);
  });
});
