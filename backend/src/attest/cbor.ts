/**
 * Minimal CBOR decoder (RFC 8949) for App Attest objects: unsigned and negative integers,
 * byte and text strings, arrays, maps and the simple values false, true and null.
 * Definite lengths only, as Apple's encoder produces them. Maps decode to `Map`.
 */

export class CborError extends Error {}

const MAX_DEPTH = 16;

export function decodeCbor(input: Uint8Array): unknown {
  const reader = new Reader(Buffer.from(input.buffer, input.byteOffset, input.byteLength));
  const value = reader.item(0);
  if (reader.offset !== reader.buffer.length) throw new CborError('Trailing bytes after CBOR item');
  return value;
}

class Reader {
  offset = 0;
  constructor(readonly buffer: Buffer) {}

  private need(count: number): void {
    if (count < 0 || this.offset + count > this.buffer.length) throw new CborError('Truncated CBOR');
  }

  private length(info: number): number {
    if (info < 24) return info;
    const size = info === 24 ? 1 : info === 25 ? 2 : info === 26 ? 4 : info === 27 ? 8 : 0;
    if (size === 0) throw new CborError('Unsupported CBOR length encoding');
    this.need(size);
    let value: number;
    if (size === 8) {
      const big = this.buffer.readBigUInt64BE(this.offset);
      if (big > BigInt(Number.MAX_SAFE_INTEGER)) throw new CborError('CBOR integer too large');
      value = Number(big);
    } else {
      value = this.buffer.readUIntBE(this.offset, size);
    }
    this.offset += size;
    return value;
  }

  item(depth: number): unknown {
    if (depth > MAX_DEPTH) throw new CborError('CBOR nested too deeply');
    this.need(1);
    const initial = this.buffer[this.offset++]!;
    const major = initial >> 5;
    const info = initial & 0x1f;
    switch (major) {
      case 0:
        return this.length(info);
      case 1:
        return -1 - this.length(info);
      case 2: {
        const size = this.length(info);
        this.need(size);
        const bytes = Buffer.from(this.buffer.subarray(this.offset, this.offset + size));
        this.offset += size;
        return bytes;
      }
      case 3: {
        const size = this.length(info);
        this.need(size);
        const text = this.buffer.toString('utf8', this.offset, this.offset + size);
        this.offset += size;
        return text;
      }
      case 4: {
        const count = this.length(info);
        const items: unknown[] = [];
        for (let i = 0; i < count; i++) items.push(this.item(depth + 1));
        return items;
      }
      case 5: {
        const count = this.length(info);
        const map = new Map<unknown, unknown>();
        for (let i = 0; i < count; i++) {
          const key = this.item(depth + 1);
          map.set(key, this.item(depth + 1));
        }
        return map;
      }
      case 7:
        if (info === 20) return false;
        if (info === 21) return true;
        if (info === 22) return null;
        throw new CborError('Unsupported CBOR simple value');
      default:
        throw new CborError('Unsupported CBOR type');
    }
  }
}

/** Encoder for the same subset; used by tests to build attestation and assertion objects. */
export function encodeCbor(value: unknown): Buffer {
  const parts: Buffer[] = [];
  const head = (major: number, length: number) => {
    if (length < 24) parts.push(Buffer.from([(major << 5) | length]));
    else if (length < 0x100) parts.push(Buffer.from([(major << 5) | 24, length]));
    else if (length < 0x10000) { const b = Buffer.alloc(3); b[0] = (major << 5) | 25; b.writeUInt16BE(length, 1); parts.push(b); }
    else { const b = Buffer.alloc(5); b[0] = (major << 5) | 26; b.writeUInt32BE(length, 1); parts.push(b); }
  };
  const write = (v: unknown) => {
    if (typeof v === 'number' && Number.isInteger(v)) {
      if (v >= 0) head(0, v);
      else head(1, -1 - v);
    } else if (Buffer.isBuffer(v) || v instanceof Uint8Array) {
      head(2, v.length);
      parts.push(Buffer.from(v));
    } else if (typeof v === 'string') {
      const bytes = Buffer.from(v, 'utf8');
      head(3, bytes.length);
      parts.push(bytes);
    } else if (Array.isArray(v)) {
      head(4, v.length);
      v.forEach(write);
    } else if (v instanceof Map) {
      head(5, v.size);
      for (const [k, item] of v) { write(k); write(item); }
    } else if (v === false || v === true || v === null) {
      parts.push(Buffer.from([v === false ? 0xf4 : v === true ? 0xf5 : 0xf6]));
    } else if (typeof v === 'object') {
      const entries = Object.entries(v as Record<string, unknown>);
      head(5, entries.length);
      for (const [k, item] of entries) { write(k); write(item); }
    } else {
      throw new CborError(`Cannot encode ${typeof v}`);
    }
  };
  write(value);
  return Buffer.concat(parts);
}
