// Regenerates `expected` in shared/fixtures/read-parity.json from the TypeScript read tools.
// Usage: npm run build && node scripts/read-parity.mjs
import { readFileSync, writeFileSync } from 'node:fs';
import { runParityFixture } from '../dist/mcp/parity.js';

const path = new URL('../../shared/fixtures/read-parity.json', import.meta.url);
const fixture = JSON.parse(readFileSync(path, 'utf8'));
fixture.calls = (await runParityFixture(fixture)).map((expected, i) => ({ ...fixture.calls[i], expected }));
writeFileSync(path, JSON.stringify(fixture, null, 1) + '\n');
console.log(`wrote ${fixture.calls.length} expectations`);
