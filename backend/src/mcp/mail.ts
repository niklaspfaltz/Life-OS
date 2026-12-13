import type { MirrorRecord } from '../bridge/mirror.js';
import { limitOf, out, ToolInputError, type ReadContext } from './reads.js';

/**
 * Mail, shared only when the user turns on Mail under Settings → Claude (off by default): the
 * mailboxes that are on (`mail_mailbox`), the mail that waits for a reply (`mail_waiting`:
 * sender, subject and time; Life OS never reads message text) and the drafts Claude wrote that
 * are not sent yet (`mail_draft`). Claude writes drafts; it cannot send mail. The rules match
 * BridgeReader, ToolWriteParser and EmailDraftRequest in StandardCore
 * (shared/fixtures/read-parity.json).
 */

type Args = Record<string, unknown>;
type Payload = Record<string, unknown>;

export const BODY_LIMIT = 20_000;
export const NOTE_LIMIT = 300;
export const SUBJECT_LIMIT = 300;
export const RECIPIENT_LIMIT = 20;

const NO_MAILBOX = 'Life OS has not shared a mailbox. Ask the user to add one under Settings → Mail, to allow Mail in Settings → Claude and to open the app once.';

export interface Address { name?: string; email: string }

const hasControl = (text: string) => /[\u0000-\u001f\u007f]/u.test(text);

/** MailComposer.isSendableAddress: plain ASCII, one @, a domain with a dot. */
export function isSendableAddress(email: string): boolean {
  const parts = email.split('@');
  if (parts.length !== 2) return false;
  const [local, domain] = parts as [string, string];
  if (!local || !domain.includes('.') || domain.startsWith('.') || domain.endsWith('.')) return false;
  return /^[\x21-\x7e]+$/.test(email) && !/[<>(),;:\\"[\]]/.test(email);
}

/**
 * One address as Claude writes it: "anna@example.org" or "Anna Example <anna@example.org>",
 * the name optionally in quotes (MailAddress.recipient).
 */
export function parseRecipient(text: string): Address | null {
  const trimmed = text.trim();
  let name = '';
  let email = trimmed;
  const open = trimmed.lastIndexOf('<');
  if (trimmed.endsWith('>') && open >= 0) {
    email = trimmed.slice(open + 1, -1).trim();
    name = trimmed.slice(0, open).trim();
    if (name.length >= 2 && name.startsWith('"') && name.endsWith('"')) {
      name = name.slice(1, -1).replaceAll('\\"', '"').replaceAll('\\\\', '\\').trim();
    }
  }
  if (!isSendableAddress(email) || hasControl(name) || name.includes('<') || name.includes('>')) return null;
  return name ? { name, email } : { email };
}

/** MailReply.subject: "Re: Subject", without stacking prefixes ("Re: Re:", "AW:"). */
export function replySubject(original: string): string {
  const trimmed = original.replace(/^[ \t]+|[ \t]+$/g, '');
  const lower = trimmed.toLowerCase();
  if (['re:', 'aw:', 'antw:', 'sv:', 'vs:', 'r:'].some((prefix) => lower.startsWith(prefix))) return trimmed;
  return trimmed === '' || trimmed === '(No subject)' ? 'Re:' : `Re: ${trimmed}`;
}

const time = (v: unknown): number => {
  const d = typeof v === 'string' ? Date.parse(v) : NaN;
  return Number.isNaN(d) ? 0 : d;
};
const byID = (x: MirrorRecord, y: MirrorRecord) => (x.id < y.id ? -1 : x.id > y.id ? 1 : 0);
const lower = (v: unknown) => (typeof v === 'string' ? v.toLowerCase() : '');

/** get_waiting_mail: the mailboxes, the mail that waits for a reply (newest first) and Claude's drafts. */
export async function getWaitingMail(ctx: ReadContext, args: Args): Promise<unknown> {
  const records = await ctx.list(['mail_mailbox', 'mail_waiting', 'mail_draft']);
  const mailboxes = records.filter((r) => r.kind === 'mail_mailbox' && typeof r.payload.address === 'string')
    .sort((x, y) => (lower(x.payload.address) < lower(y.payload.address) ? -1 : lower(x.payload.address) > lower(y.payload.address) ? 1 : byID(x, y)));
  if (mailboxes.length === 0) throw new ToolInputError(NO_MAILBOX);

  const drafts = records.filter((r) => r.kind === 'mail_draft')
    .sort((x, y) => time(y.payload.updatedAt) - time(x.payload.updatedAt) || byID(x, y));
  const waiting = records.filter((r) => r.kind === 'mail_waiting')
    .sort((x, y) => time(y.payload.receivedAt) - time(x.payload.receivedAt) || byID(x, y));
  const limit = limitOf(args, 25, 100);

  const result: Payload = {
    mailboxes: mailboxes.map((r) => out(r)),
    total: waiting.length,
    messages: waiting.slice(0, limit).map((r) => {
      const draft = drafts.find((d) => d.payload.replyTo === r.id);
      return out(r, draft ? { ...r.payload, draftId: draft.id } : r.payload);
    }),
    drafts: drafts.map((r) => out(r)),
  };
  if (waiting.length === 0) result.note = 'No mail waits for a reply. Life OS leaves out spam, newsletters, advertising and mail the user set aside.';
  return result;
}

function recipients(args: Args, key: string): Address[] {
  const items = Array.isArray(args[key]) ? (args[key] as unknown[]) : [];
  const result: Address[] = [];
  items.forEach((item, index) => {
    const address = typeof item === 'string' ? parseRecipient(item) : null;
    if (!address) throw new ToolInputError(`${key}[${index}] is not an email address Life OS can send to.`);
    if (!result.some((a) => a.email.toLowerCase() === address.email.toLowerCase())) result.push(address);
  });
  return result;
}

const trimmedText = (v: unknown): string | undefined => {
  if (typeof v !== 'string') return undefined;
  const text = v.trim();
  return text ? text : undefined;
};

/** The shape rules of draft_email (ToolWriteParser in StandardCore). */
export function checkDraftEmail(args: Args): void {
  recipients(args, 'to');
  recipients(args, 'cc');
  const subject = trimmedText(args.subject);
  if (subject !== undefined && hasControl(subject)) throw new ToolInputError('subject must be one line.');
  if (typeof args.body !== 'string' || !args.body.trim()) throw new ToolInputError('body is required.');
  if (trimmedText(args.replyTo) === undefined) {
    if (recipients(args, 'to').length === 0) throw new ToolInputError('to is required unless replyTo is set.');
    if (subject === undefined) throw new ToolInputError('subject is required unless replyTo is set.');
  }
}

/**
 * Checks draft_email against the shared mailboxes and waiting mail and returns the draft as
 * the device will keep it (EmailDraftRequest.draft in StandardCore).
 */
export function draftEmail(args: Args, records: MirrorRecord[], now: Date): Payload {
  checkDraftEmail(args);
  const mailboxes = records.filter((r) => r.kind === 'mail_mailbox' && typeof r.payload.address === 'string');
  if (mailboxes.length === 0) throw new ToolInputError(NO_MAILBOX);
  const mailboxNamed = (address: string) => mailboxes.find((r) => lower(r.payload.address) === address.toLowerCase());

  let mailbox: MirrorRecord | undefined;
  const from = trimmedText(args.from);
  if (from !== undefined) {
    mailbox = mailboxNamed(from);
    if (!mailbox) throw new ToolInputError(`No mailbox with the address ${from} is shared. Use one get_waiting_mail lists.`);
  }

  const given = recipients(args, 'to');
  let to = given;
  let subject = trimmedText(args.subject) ?? '';
  const replyTo = trimmedText(args.replyTo);
  if (replyTo !== undefined) {
    const original = records.find((r) => r.kind === 'mail_waiting' && r.id === replyTo);
    if (!original) throw new ToolInputError(`No mail with id ${replyTo} waits for a reply. Use an id get_waiting_mail lists.`);
    const sender = (original.payload.replyAddress ?? original.payload.from) as Address | undefined;
    if (given.length === 0) to = sender && typeof sender.email === 'string' ? [sender.name ? { name: sender.name, email: sender.email } : { email: sender.email }] : [];
    if (trimmedText(args.subject) === undefined) subject = replySubject(typeof original.payload.subject === 'string' ? original.payload.subject : '');
    mailbox ??= typeof original.payload.mailbox === 'string' ? mailboxNamed(original.payload.mailbox) : undefined;
  }
  mailbox ??= mailboxes.find((r) => r.payload.isDefault === true);

  const cc = recipients(args, 'cc').filter((c) => !to.some((t) => t.email.toLowerCase() === c.email.toLowerCase()));
  const note = trimmedText(args.note);
  const nowISO = now.toISOString();
  return {
    ...(mailbox ? { mailbox: mailbox.payload.address } : {}),
    to, cc, subject, body: args.body as string,
    ...(replyTo !== undefined ? { replyTo } : {}),
    ...(note !== undefined ? { note } : {}),
    createdAt: nowISO, updatedAt: nowISO,
  };
}
