import type { MirrorRecord } from '../bridge/mirror.js';
import type { EntityKind } from '../bridge/types.js';
import { READ_TOOLS, ToolInputError, type ReadContext } from './reads.js';

/** Runs the shared read-parity fixture (shared/fixtures/read-parity.json). Errors become `{ error }`. */
export interface ParityFixture {
  timeZone: string;
  now: string;
  records: Array<Omit<MirrorRecord, 'pendingCommandId'>>;
  calls: Array<{ tool: string; arguments: Record<string, unknown>; expected?: unknown }>;
}

export async function runParityFixture(fixture: ParityFixture): Promise<unknown[]> {
  const records: MirrorRecord[] = fixture.records.map((r) => ({ ...r, pendingCommandId: null }));
  const ctx: ReadContext = {
    list: async (kinds: EntityKind[]) => records.filter((r) => kinds.includes(r.kind)),
    get: async (kind: EntityKind, id: string) => records.find((r) => r.kind === kind && r.id === id) ?? null,
    timeZone: fixture.timeZone,
    now: new Date(fixture.now),
  };
  const results: unknown[] = [];
  for (const call of fixture.calls) {
    const tool = READ_TOOLS[call.tool];
    if (!tool) {
      results.push({ error: `Unknown read tool ${call.tool}.` });
      continue;
    }
    try {
      results.push(JSON.parse(JSON.stringify(await tool(ctx, call.arguments))));
    } catch (error) {
      if (error instanceof ToolInputError) results.push({ error: error.message });
      else throw error;
    }
  }
  return results;
}
