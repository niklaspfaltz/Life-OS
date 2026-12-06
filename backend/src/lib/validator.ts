/**
 * Validates tool arguments against the JSON Schema subset used by the tool catalog.
 * A line-by-line port of `ToolArgumentValidator` in StandardCore so the server and the
 * device accept and reject exactly the same input, with the same messages.
 */

export interface ValidationResult {
  ok: boolean;
  message?: string;
}

class ValidationError extends Error {
  constructor(path: string, message: string) {
    super(path === '' ? message : `${path}: ${message}`);
  }
}

const segmenter = new Intl.Segmenter();
const characterCount = (s: string) => [...segmenter.segment(s)].length;

export function validateArguments(args: unknown, schema: Record<string, unknown>): ValidationResult {
  try {
    check(args, schema, '');
    return { ok: true };
  } catch (error) {
    return { ok: false, message: error instanceof Error ? error.message : String(error) };
  }
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function deepEqual(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((x, i) => deepEqual(x, b[i]));
  if (isObject(a) && isObject(b)) {
    const ka = Object.keys(a), kb = Object.keys(b);
    return ka.length === kb.length && ka.every((k) => deepEqual(a[k], b[k]));
  }
  return false;
}

const join = (path: string, key: string) => (path === '' ? key : `${path}.${key}`);
const format = (n: number) => (Number.isInteger(n) ? String(n) : String(n));

function check(value: unknown, schema: Record<string, unknown>, path: string): void {
  const allowed = schema.enum;
  if (Array.isArray(allowed) && !allowed.some((a) => deepEqual(a, value))) {
    throw new ValidationError(path, `must be one of ${allowed.filter((a) => typeof a === 'string').join(', ')}`);
  }
  const type = schema.type;
  if (typeof type !== 'string') return;

  switch (type) {
    case 'object': {
      if (!isObject(value)) throw new ValidationError(path, 'must be an object');
      const properties = (isObject(schema.properties) ? schema.properties : {}) as Record<string, Record<string, unknown>>;
      const required = Array.isArray(schema.required) ? schema.required.filter((r): r is string => typeof r === 'string') : [];
      for (const key of required) {
        if (value[key] === undefined || value[key] === null) throw new ValidationError(join(path, key), 'is required');
      }
      if (schema.additionalProperties === false) {
        for (const key of Object.keys(value).sort()) {
          if (!(key in properties)) throw new ValidationError(join(path, key), 'is not allowed');
        }
      }
      for (const key of Object.keys(value).sort()) {
        const child = value[key];
        if (child === null || child === undefined) continue; // optional fields may be explicitly null
        const childSchema = properties[key];
        if (childSchema) check(child, childSchema, join(path, key));
      }
      return;
    }
    case 'array': {
      if (!Array.isArray(value)) throw new ValidationError(path, 'must be an array');
      if (typeof schema.minItems === 'number' && value.length < schema.minItems) {
        throw new ValidationError(path, `needs at least ${schema.minItems} items`);
      }
      if (typeof schema.maxItems === 'number' && value.length > schema.maxItems) {
        throw new ValidationError(path, `allows at most ${schema.maxItems} items`);
      }
      if (isObject(schema.items)) {
        const itemSchema = schema.items;
        value.forEach((item, index) => check(item, itemSchema, `${path}[${index}]`));
      }
      return;
    }
    case 'string': {
      if (typeof value !== 'string') throw new ValidationError(path, 'must be a string');
      const count = characterCount(value);
      if (typeof schema.minLength === 'number' && count < schema.minLength) {
        throw new ValidationError(path, `must have at least ${schema.minLength} characters`);
      }
      if (typeof schema.maxLength === 'number' && count > schema.maxLength) {
        throw new ValidationError(path, `must have at most ${schema.maxLength} characters`);
      }
      if (typeof schema.pattern === 'string') {
        let regex: RegExp | null = null;
        try { regex = new RegExp(schema.pattern, 'u'); } catch { regex = null; }
        if (regex && !regex.test(value)) throw new ValidationError(path, 'has an invalid format');
      }
      return;
    }
    case 'integer':
    case 'number': {
      if (typeof value !== 'number' || !Number.isFinite(value)) throw new ValidationError(path, 'must be a number');
      if (type === 'integer' && !Number.isInteger(value)) throw new ValidationError(path, 'must be an integer');
      if (typeof schema.minimum === 'number' && value < schema.minimum) throw new ValidationError(path, `must be ≥ ${format(schema.minimum)}`);
      if (typeof schema.maximum === 'number' && value > schema.maximum) throw new ValidationError(path, `must be ≤ ${format(schema.maximum)}`);
      return;
    }
    case 'boolean':
      if (typeof value !== 'boolean') throw new ValidationError(path, 'must be true or false');
      return;
    default:
      return;
  }
}
