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

export function runParityFixture(fixture: ParityFixture): unknown[] {
  const records: MirrorRecord[] = fixture.records.map((r) => ({ ...r, pendingCommandId: null }));
  const ctx: ReadContext = {
    list: (kinds: EntityKind[]) => records.filter((r) => kinds.includes(r.kind)),
    get: (kind: EntityKind, id: string) => records.find((r) => r.kind === kind && r.id === id) ?? null,
    timeZone: fixture.timeZone,
    now: new Date(fixture.now),
  };
  return fixture.calls.map((call) => {
    const tool = READ_TOOLS[call.tool];
    if (!tool) return { error: `Unknown read tool ${call.tool}.` };
    try {
      return JSON.parse(JSON.stringify(tool(ctx, call.arguments)));
    } catch (error) {
      if (error instanceof ToolInputError) return { error: error.message };
      throw error;
    }
  });
}
