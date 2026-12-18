import { ErrorCode, McpError, type GetPromptResult, type Prompt } from '@modelcontextprotocol/sdk/types.js';

/**
 * MCP prompts: ready-made requests that Claude apps offer from the Life OS connector.
 *
 * A prompt holds instructions only, never the user's data. Claude reads data through tools,
 * which follow the permissions and are written to the audit log. A prompt is offered only
 * when every tool it needs is available to the connection (scopes ∩ in-app permissions),
 * and its text names only tools the connection has.
 */

/** Longest text "Save to Life OS" accepts. */
export const MAX_SAVE_TEXT_LENGTH = 4000;

/** Most drafts "Draft replies" asks for in one go. */
export const DRAFTS_PER_REQUEST = 5;

type Has = (tool: string) => boolean;

interface PromptDefinition {
  name: string;
  title: string;
  description: string;
  arguments?: Prompt['arguments'];
  /** Whether the connection has the tools this prompt needs. */
  offered(has: Has): boolean;
  text(has: Has, args: Record<string, string>): string;
}

const all = (...tools: string[]) => (has: Has) => tools.every(has);

/** Joins the parts that apply, dropping empty ones. */
const join = (...parts: Array<string | false>) => parts.filter(Boolean).join(' ');

function planText(day: 'today' | 'tomorrow', has: Has): string {
  const tasks = day === 'today'
    ? 'open tasks that are due today or overdue (get_tasks with view "today" and with view "overdue")'
    : 'open tasks that are overdue or due by tomorrow (get_tasks with view "overdue", "today" and "upcoming")';
  const fill = has('get_tasks') ? `${tasks} and fitting suggestions from get_day_context` : 'fitting suggestions from get_day_context';
  return join(
    day === 'today' ? 'Plan my day.' : 'Plan tomorrow.',
    `Call get_day_context for ${day} and get_daily_plan for ${day}.`,
    `If there is no plan yet, propose one with create_daily_plan: plan around my calendar entries and leave them as they are; put ${fill} into my free time; leave short breaks; stay within my active hours${day === 'today' ? ', and plan nothing that has already passed' : ''}.`,
    has('update_daily_plan')
      ? 'If a plan exists, show it to me and propose changes with update_daily_plan only where it no longer fits the calendar.'
      : 'If a plan exists, show it to me and leave it as it is.',
    'I approve the plan in Life OS before it is used.',
  );
}

const DEFINITIONS: readonly PromptDefinition[] = [
  {
    name: 'plan_my_day',
    title: 'Plan my day',
    description: 'Claude proposes a time-blocked plan for today around your calendar. You approve it in Life OS.',
    offered: all('get_day_context', 'get_daily_plan', 'create_daily_plan'),
    text: (has) => planText('today', has),
  },
  {
    name: 'plan_tomorrow',
    title: 'Plan tomorrow',
    description: 'Claude proposes a time-blocked plan for tomorrow around your calendar. You approve it in Life OS.',
    offered: all('get_day_context', 'get_daily_plan', 'create_daily_plan'),
    text: (has) => planText('tomorrow', has),
  },
  {
    name: 'weekly_review',
    title: 'Weekly review',
    description: 'Claude looks back at your week in Life OS and suggests three priorities for the next one.',
    offered: all('get_weekly_summary'),
    text: (has) => {
      const reads = [
        has('get_free_time') && 'get_free_time for the same week',
        has('get_goals') && 'get_goals',
        has('get_habits') && 'get_habits',
      ].filter(Boolean);
      const writes = [
        has('create_task') && 'add the priorities as tasks with create_task',
        has('update_goal') && 'record goal progress with update_goal',
      ].filter(Boolean);
      return join(
        'Review my week.',
        `Call get_weekly_summary for this week, or for last week if this week has only just begun${reads.length ? `, and ${reads.join(', ')}` : ''}.`,
        'In a few short lines, tell me what went well, what did not, and one pattern you notice. Use only recorded numbers and say when a number is an estimate.',
        `Then suggest three priorities for the coming week${has('get_goals') ? ' that move my goals forward' : ''}${has('get_calendar_events') ? ' and fit around my calendar for that week (get_calendar_events)' : ''}.`,
        writes.length ? `Change nothing until I agree. Once I do, ${writes.join(' and ')}.` : 'Do not change anything.',
      );
    },
  },
  {
    name: 'save_to_life_os',
    title: 'Save to Life OS',
    description: 'Claude files what you type in the right place: a task, a note, your collection or one of your trackers.',
    arguments: [{ name: 'text', description: 'What to save, in your own words', required: true }],
    offered: (has) => ['create_task', 'create_note', 'add_collection_item'].some(has)
      || (has('get_custom_modules') && has('add_custom_entry')),
    text: (has, args) => {
      const targets = [
        has('create_task') && '- something to do: create_task, with a due date only if I gave one',
        has('create_note') && '- an idea, something I learned or a quote: create_note',
        has('add_collection_item') && '- something I bought or want: add_collection_item (isWishlist for wishes)',
        has('get_custom_modules') && has('add_custom_entry') && '- a value for one of my own trackers (get_custom_modules): add_custom_entry',
      ].filter(Boolean);
      return [
        'Save this in Life OS:',
        '',
        args.text!,
        '',
        'Decide what it is and save it once with the matching tool:',
        ...targets,
        'If it fits none of these, or you are not sure, ask me before you save anything. Then tell me in one line what you saved and where.',
      ].join('\n');
    },
  },
  {
    name: 'draft_replies',
    title: 'Draft replies',
    description: 'Claude writes short replies to mail that waits for you. Life OS keeps them as drafts for you to check and send.',
    offered: all('get_waiting_mail', 'draft_email'),
    text: () => join(
      'Draft replies. Call get_waiting_mail.',
      'For mail that has no draft yet (no draftId) and whose answer is clear from the sender and the subject alone, write a short, friendly reply with draft_email and its replyTo, in the language the sender most likely uses.',
      'Never invent facts, dates or promises, and add a note when I need to check something.',
      'You cannot read what a mail says, so leave out mail whose answer depends on it.',
      `Write at most ${DRAFTS_PER_REQUEST} drafts. You cannot send mail: I check the drafts and send them myself.`,
    ),
  },
];

/** The prompts this connection may use, given the names of the tools it has. */
export function promptsFor(tools: ReadonlySet<string>): Prompt[] {
  const has: Has = (tool) => tools.has(tool);
  return DEFINITIONS.filter((p) => p.offered(has)).map((p) => ({
    name: p.name,
    title: p.title,
    description: p.description,
    ...(p.arguments ? { arguments: p.arguments } : {}),
  }));
}

/** The messages of one prompt. Fails like an unknown prompt when the connection lacks its tools. */
export function getPrompt(tools: ReadonlySet<string>, name: string, rawArgs: Record<string, string> | undefined): GetPromptResult {
  const has: Has = (tool) => tools.has(tool);
  const prompt = DEFINITIONS.find((p) => p.name === name);
  if (!prompt) throw new McpError(ErrorCode.InvalidParams, `Unknown prompt: ${name}`);
  if (!prompt.offered(has)) {
    throw new McpError(
      ErrorCode.InvalidParams,
      `"${prompt.title}" needs modules that Life OS does not share with this connection. Allow them in Life OS under Settings, Claude.`,
    );
  }
  const args: Record<string, string> = {};
  for (const argument of prompt.arguments ?? []) {
    const value = (rawArgs?.[argument.name] ?? '').trim();
    if (argument.required && !value) throw new McpError(ErrorCode.InvalidParams, `"${prompt.title}" needs ${argument.name}.`);
    if (value.length > MAX_SAVE_TEXT_LENGTH) {
      throw new McpError(ErrorCode.InvalidParams, `${argument.name} is too long (at most ${MAX_SAVE_TEXT_LENGTH} characters).`);
    }
    args[argument.name] = value;
  }
  return {
    description: prompt.description,
    messages: [{ role: 'user', content: { type: 'text', text: prompt.text(has, args) } }],
  };
}
