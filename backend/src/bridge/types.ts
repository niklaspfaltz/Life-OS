import { z } from 'zod';
import { AI_ACCESS, AI_MODULES } from '../lib/permissions.js';

/**
 * Wire contract between the app and `/v1/bridge`. Keep in sync with
 * ios/Packages/StandardCore/Sources/StandardCore/Bridge/BridgeModels.swift
 * and EntityKind in Foundation/EntityRef.swift. Payload shapes per kind: docs/BRIDGE.md.
 */

export const ENTITY_KINDS = [
  'task', 'subtask', 'task_list', 'event', 'external_event', 'daily_plan', 'time_block', 'habit',
  'journal_entry', 'collection_item', 'collection', 'note', 'goal', 'milestone', 'focus_session',
  'health_day', 'period_summary', 'custom_module', 'custom_entry', 'app_layout', 'day_context', 'planning_profile',
  'free_time_entry', 'free_time_profile', 'free_time_day', 'mail_mailbox', 'mail_waiting', 'mail_draft',
] as const;
export type EntityKind = (typeof ENTITY_KINDS)[number];
export const isEntityKind = (value: unknown): value is EntityKind =>
  typeof value === 'string' && (ENTITY_KINDS as readonly string[]).includes(value);

/** Module each mirrored kind belongs to; uploads that disagree are rejected. */
export const KIND_MODULE: Partial<Record<EntityKind, (typeof AI_MODULES)[number]>> = {
  task: 'tasks',
  event: 'calendar',
  external_event: 'calendar',
  daily_plan: 'planner',
  habit: 'habits',
  journal_entry: 'journal',
  collection_item: 'collector',
  note: 'knowledge',
  goal: 'goals',
  focus_session: 'focus',
  health_day: 'health',
  period_summary: 'insights',
  custom_module: 'custom',
  custom_entry: 'custom',
  app_layout: 'appearance',
  day_context: 'planner',
  planning_profile: 'planner',
  free_time_entry: 'freeTime',
  free_time_profile: 'freeTime',
  free_time_day: 'freeTime',
  mail_mailbox: 'mail',
  mail_waiting: 'mail',
  mail_draft: 'mail',
};

const isoDate = z.string().refine((v) => !Number.isNaN(Date.parse(v)), 'must be an ISO 8601 date');
const uuidLike = z.string().min(1).max(64).regex(/^[A-Za-z0-9._:-]+$/);

export const bridgeRecordSchema = z.object({
  module: z.enum(AI_MODULES),
  kind: z.enum(ENTITY_KINDS),
  id: uuidLike,
  updatedAt: isoDate,
  payload: z.record(z.string(), z.unknown()),
});
export type BridgeRecord = z.infer<typeof bridgeRecordSchema>;

/**
 * An uploaded record. Kinds and modules this server does not know yet (from a newer app) are
 * rejected one by one in Mirror.applyUpload, so they never block the rest of the upload.
 */
const uploadedRecordSchema = bridgeRecordSchema.extend({
  module: z.string().min(1).max(32),
  kind: z.string().min(1).max(32),
});

export const bridgeUploadSchema = z.object({
  /** Unknown modules are left alone. */
  replaceModules: z.array(z.string().min(1).max(32)).max(64).default([]),
  upserts: z.array(uploadedRecordSchema).max(5000).default([]),
  /** "kind:id", split at the first colon, so ids may contain colons ("period_summary:week:2026-06-08").
   *  Refs of kinds this server does not know match nothing. */
  deletions: z.array(z.string().regex(/^[a-z_]+:[A-Za-z0-9._:-]{1,64}$/)).max(5000).default([]),
  timeZoneIdentifier: z.string().min(1).max(64),
});
export type BridgeUpload = z.infer<typeof bridgeUploadSchema>;

export const COMMAND_STATUSES = ['pending', 'applied', 'rejected', 'awaitingUser'] as const;
export type CommandStatus = (typeof COMMAND_STATUSES)[number];

export interface BridgeCommand {
  id: string;
  toolName: string;
  module: (typeof AI_MODULES)[number];
  access: (typeof AI_ACCESS)[number];
  arguments: Record<string, unknown>;
  assignedEntityID: string | null;
  clientName: string;
  createdAt: string;
  status: CommandStatus;
}

export const bridgeAckSchema = z.object({
  acks: z
    .array(
      z.object({
        commandID: z.string().min(1).max(64),
        status: z.enum(['applied', 'rejected']),
        message: z.string().max(500).nullish(),
      }),
    )
    .max(500),
});

/** APNs device token (hex) of the device that answers Claude requests. */
export const pushTokenSchema = z.object({
  token: z.string().regex(/^[0-9a-fA-F]{64,200}$/),
  environment: z.enum(['development', 'production']),
});
