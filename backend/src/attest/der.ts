/**
 * Just enough DER (X.690) to read one extension out of an X.509 certificate; Node's
 * `X509Certificate` verifies signatures and validity but does not expose custom extensions.
 */

export class DerError extends Error {}

export interface Tlv {
  tag: number;
  /** Offset of the value's first byte. */
  start: number;
  /** Offset just past the value. */
  end: number;
}

export function readTlv(buffer: Buffer, offset: number, limit = buffer.length): Tlv {
  if (offset + 2 > limit) throw new DerError('Truncated DER');
  const tag = buffer[offset]!;
  if ((tag & 0x1f) === 0x1f) throw new DerError('High tag numbers are not supported');
  let length = buffer[offset + 1]!;
  let cursor = offset + 2;
  if (length & 0x80) {
    const count = length & 0x7f;
    if (count === 0 || count > 4 || cursor + count > limit) throw new DerError('Unsupported DER length');
    length = 0;
    for (let i = 0; i < count; i++) length = length * 256 + buffer[cursor + i]!;
    cursor += count;
  }
  const end = cursor + length;
  if (end > limit) throw new DerError('Truncated DER value');
  return { tag, start: cursor, end };
}

export function children(buffer: Buffer, parent: Tlv): Tlv[] {
  const items: Tlv[] = [];
  let offset = parent.start;
  while (offset < parent.end) {
    const item = readTlv(buffer, offset, parent.end);
    items.push(item);
    offset = item.end;
  }
  return items;
}

export function encodeOid(dotted: string): Buffer {
  const parts = dotted.split('.').map((p) => Number.parseInt(p, 10));
  if (parts.length < 2 || parts.some((p) => !Number.isInteger(p) || p < 0)) throw new DerError(`Bad OID ${dotted}`);
  const bytes: number[] = [parts[0]! * 40 + parts[1]!];
  for (const part of parts.slice(2)) {
    const chunk: number[] = [part & 0x7f];
    let rest = Math.floor(part / 128);
    while (rest > 0) {
      chunk.unshift((rest & 0x7f) | 0x80);
      rest = Math.floor(rest / 128);
    }
    bytes.push(...chunk);
  }
  return Buffer.from(bytes);
}

const SEQUENCE = 0x30;
const OID = 0x06;
const BOOLEAN = 0x01;
const OCTET_STRING = 0x04;
const EXTENSIONS = 0xa3;

/** The DER value (inside the OCTET STRING) of the extension `oid`, or null when absent. */
export function certificateExtension(certificate: Buffer, oid: string): Buffer | null {
  const target = encodeOid(oid);
  const cert = readTlv(certificate, 0);
  if (cert.tag !== SEQUENCE) throw new DerError('Not a certificate');
  const tbs = children(certificate, cert)[0];
  if (!tbs || tbs.tag !== SEQUENCE) throw new DerError('Missing tbsCertificate');
  const wrapper = children(certificate, tbs).find((item) => item.tag === EXTENSIONS);
  if (!wrapper) return null;
  const list = children(certificate, wrapper)[0];
  if (!list || list.tag !== SEQUENCE) throw new DerError('Malformed extensions');
  for (const extension of children(certificate, list)) {
    const fields = children(certificate, extension);
    const id = fields[0];
    if (!id || id.tag !== OID) continue;
    if (!certificate.subarray(id.start, id.end).equals(target)) continue;
    const value = fields[1]?.tag === BOOLEAN ? fields[2] : fields[1];
    if (!value || value.tag !== OCTET_STRING) throw new DerError('Malformed extension value');
    return Buffer.from(certificate.subarray(value.start, value.end));
  }
  return null;
}

/** App Attest nonce extension: SEQUENCE { [1] EXPLICIT OCTET STRING nonce }. */
export function appAttestNonce(extensionValue: Buffer): Buffer {
  const sequence = readTlv(extensionValue, 0);
  if (sequence.tag !== SEQUENCE) throw new DerError('Nonce extension is not a sequence');
  const tagged = children(extensionValue, sequence).find((item) => item.tag === 0xa1);
  if (!tagged) throw new DerError('Nonce extension has no [1] element');
  const octets = children(extensionValue, tagged)[0];
  if (!octets || octets.tag !== OCTET_STRING) throw new DerError('Nonce is not an octet string');
  return Buffer.from(extensionValue.subarray(octets.start, octets.end));
}
