#!/usr/bin/env python3
"""Generates shared/tool-catalog.json — the single source of truth for Claude tools.

Run: python3 scripts/gen_catalog.py && scripts/sync-tool-catalog.sh
"""
import json, pathlib

DATE = {"type": "string", "description": "Calendar date, YYYY-MM-DD, in the user's time zone."}
DATETIME = {"type": "string", "description": "ISO 8601 date-time with offset, e.g. 2026-03-01T09:00:00+01:00."}
ID = {"type": "string", "description": "Stable STANDARD identifier (UUID)."}
LIMIT = {"type": "integer", "minimum": 1, "maximum": 100, "description": "Maximum number of results (default 25)."}
TAGS = {"type": "array", "items": {"type": "string", "maxLength": 40}, "maxItems": 20}
PRIORITY = {"type": "string", "enum": ["none", "low", "medium", "high"]}
DAYS = lambda d: {"type": "integer", "minimum": 1, "maximum": 365, "description": f"Number of past days to include (default {d})."}

def obj(props, required=()):
    return {"type": "object", "properties": props, "required": list(required), "additionalProperties": False}

HABIT_SCHEDULE = obj({
    "type": {"type": "string", "enum": ["daily", "weekdays", "timesPerWeek"]},
    "weekdays": {"type": "array", "items": {"type": "integer", "minimum": 1, "maximum": 7},
                  "description": "1 = Sunday … 7 = Saturday. Required when type is weekdays."},
    "timesPerWeek": {"type": "integer", "minimum": 1, "maximum": 7},
}, ["type"])

BLOCK = obj({
    "title": {"type": "string", "minLength": 1, "maxLength": 120},
    "start": DATETIME, "end": DATETIME,
    "kind": {"type": "string", "enum": ["task", "focus", "break", "personal"]},
    "taskId": ID,
}, ["title", "start", "end"])

tools = [
  # CALENDAR
  ("get_calendar_events", "calendar", "read",
   "List calendar events (STANDARD events and connected Apple calendars) that overlap a time range. External events are marked with source 'apple'.",
   obj({"start": DATETIME, "end": DATETIME}, ["start", "end"])),
  ("get_available_time", "calendar", "read",
   "Find free time on a day between existing events and time blocks.",
   obj({"date": DATE,
        "dayStart": {"type": "string", "pattern": "^([01]\\d|2[0-3]):[0-5]\\d$", "description": "HH:mm, default 08:00"},
        "dayEnd": {"type": "string", "pattern": "^([01]\\d|2[0-3]):[0-5]\\d$", "description": "HH:mm, default 20:00"},
        "minimumMinutes": {"type": "integer", "minimum": 5, "maximum": 600}}, ["date"])),
  ("create_calendar_event", "calendar", "create",
   "Create an appointment. destination 'standard' (default) stores it in STANDARD; 'apple' proposes it for the user's default Apple calendar and needs confirmation in the app.",
   obj({"title": {"type": "string", "minLength": 1, "maxLength": 200}, "start": DATETIME, "end": DATETIME,
        "isAllDay": {"type": "boolean"}, "location": {"type": "string", "maxLength": 200},
        "notes": {"type": "string", "maxLength": 4000},
        "destination": {"type": "string", "enum": ["standard", "apple"]}}, ["title", "start", "end"])),
  ("update_calendar_event", "calendar", "update",
   "Update a STANDARD event. Changes to Apple Calendar events are proposals the user must confirm.",
   obj({"id": ID, "title": {"type": "string", "minLength": 1, "maxLength": 200}, "start": DATETIME, "end": DATETIME,
        "location": {"type": "string", "maxLength": 200}, "notes": {"type": "string", "maxLength": 4000}}, ["id"])),
  # TASKS
  ("get_tasks", "tasks", "read", "List tasks for a view, optionally filtered by a search query or list.",
   obj({"view": {"type": "string", "enum": ["today", "upcoming", "scheduled", "overdue", "completed", "all"]},
        "query": {"type": "string", "maxLength": 200}, "listName": {"type": "string", "maxLength": 80}, "limit": LIMIT})),
  ("create_task", "tasks", "create", "Create a task.",
   obj({"title": {"type": "string", "minLength": 1, "maxLength": 200}, "notes": {"type": "string", "maxLength": 4000},
        "dueDate": {"type": "string", "description": "YYYY-MM-DD or ISO 8601 date-time"},
        "priority": PRIORITY, "estimatedMinutes": {"type": "integer", "minimum": 5, "maximum": 1440},
        "listName": {"type": "string", "maxLength": 80}, "tags": TAGS}, ["title"])),
  ("update_task", "tasks", "update", "Update fields of an existing task.",
   obj({"id": ID, "title": {"type": "string", "minLength": 1, "maxLength": 200}, "notes": {"type": "string", "maxLength": 4000},
        "dueDate": {"type": "string"}, "priority": PRIORITY,
        "estimatedMinutes": {"type": "integer", "minimum": 5, "maximum": 1440},
        "scheduledStart": DATETIME, "tags": TAGS}, ["id"])),
  ("complete_task", "tasks", "update", "Mark a task as completed.", obj({"id": ID}, ["id"])),
  # HABITS
  ("get_habits", "habits", "read", "List active habits with today's status and current streak.",
   obj({"includeArchived": {"type": "boolean"}})),
  ("get_habit_history", "habits", "read", "Completion history and streaks for one habit.",
   obj({"habitId": ID, "days": DAYS(30)}, ["habitId"])),
  ("create_habit", "habits", "create", "Create a habit.",
   obj({"name": {"type": "string", "minLength": 1, "maxLength": 80}, "schedule": HABIT_SCHEDULE,
        "routine": {"type": "string", "enum": ["morning", "evening", "anytime"]},
        "category": {"type": "string", "maxLength": 40}}, ["name", "schedule"])),
  ("update_habit", "habits", "update", "Update a habit (name, schedule, routine, archived).",
   obj({"id": ID, "name": {"type": "string", "minLength": 1, "maxLength": 80}, "schedule": HABIT_SCHEDULE,
        "routine": {"type": "string", "enum": ["morning", "evening", "anytime"]},
        "isArchived": {"type": "boolean"}}, ["id"])),
  # HEALTH
  ("get_sleep_summary", "health", "read",
   "Sleep summary from Apple Health: nightly durations, stages where available, bedtime consistency. Informational, not medical.",
   obj({"days": DAYS(7)})),
  ("get_activity_summary", "health", "read",
   "Activity summary from Apple Health: steps, distance, active energy, workouts, resting heart rate where available.",
   obj({"days": DAYS(7)})),
  # JOURNAL
  ("search_journal", "journal", "read", "Search journal entries by text, tag or date range. Returns excerpts.",
   obj({"query": {"type": "string", "maxLength": 200}, "from": DATE, "to": DATE,
        "tag": {"type": "string", "maxLength": 40}, "limit": LIMIT})),
  ("get_journal_entry", "journal", "read", "Read one journal entry in full.", obj({"id": ID}, ["id"])),
  ("create_journal_entry", "journal", "create", "Create a journal entry.",
   obj({"day": DATE, "title": {"type": "string", "maxLength": 200}, "body": {"type": "string", "minLength": 1, "maxLength": 20000},
        "mood": {"type": "integer", "minimum": 1, "maximum": 5},
        "gratitude": {"type": "array", "items": {"type": "string", "maxLength": 300}, "maxItems": 10},
        "tags": TAGS}, ["body"])),
  ("update_journal_entry", "journal", "update", "Update a journal entry.",
   obj({"id": ID, "title": {"type": "string", "maxLength": 200}, "body": {"type": "string", "minLength": 1, "maxLength": 20000},
        "mood": {"type": "integer", "minimum": 1, "maximum": 5}, "tags": TAGS}, ["id"])),
  # COLLECTOR
  ("search_collection", "collector", "read", "Search collection items (watches, perfumes, clothing, …).",
   obj({"query": {"type": "string", "maxLength": 200}, "category": {"type": "string", "maxLength": 60},
        "wishlist": {"type": "boolean", "description": "true = only wishlist, false = only owned"},
        "favoritesOnly": {"type": "boolean"}, "limit": LIMIT})),
  ("get_collection_item", "collector", "read", "Read one collection item with specifications.", obj({"id": ID}, ["id"])),
  ("add_collection_item", "collector", "create", "Add an item to the collection or wishlist. Prices are recorded purchase prices, not market values.",
   obj({"name": {"type": "string", "minLength": 1, "maxLength": 200}, "brand": {"type": "string", "maxLength": 120},
        "category": {"type": "string", "minLength": 1, "maxLength": 60}, "purchaseDate": DATE,
        "purchasePrice": {"type": "number", "minimum": 0}, "currency": {"type": "string", "pattern": "^[A-Z]{3}$"},
        "rating": {"type": "integer", "minimum": 0, "maximum": 5}, "notes": {"type": "string", "maxLength": 4000},
        "isWishlist": {"type": "boolean"}}, ["name", "category"])),
  ("update_collection_item", "collector", "update", "Update a collection item.",
   obj({"id": ID, "name": {"type": "string", "minLength": 1, "maxLength": 200}, "brand": {"type": "string", "maxLength": 120},
        "rating": {"type": "integer", "minimum": 0, "maximum": 5}, "notes": {"type": "string", "maxLength": 4000},
        "isWishlist": {"type": "boolean"}, "isFavorite": {"type": "boolean"}}, ["id"])),
  # KNOWLEDGE
  ("search_notes", "knowledge", "read", "Search knowledge notes, ideas, book summaries, quotes and learning material.",
   obj({"query": {"type": "string", "maxLength": 200},
        "kind": {"type": "string", "enum": ["note", "idea", "bookSummary", "quote", "learning"]},
        "tag": {"type": "string", "maxLength": 40}, "limit": LIMIT})),
  ("create_note", "knowledge", "create", "Create a knowledge note.",
   obj({"title": {"type": "string", "minLength": 1, "maxLength": 200}, "body": {"type": "string", "maxLength": 20000},
        "kind": {"type": "string", "enum": ["note", "idea", "bookSummary", "quote", "learning"]}, "tags": TAGS}, ["title"])),
  ("update_note", "knowledge", "update", "Update a knowledge note.",
   obj({"id": ID, "title": {"type": "string", "minLength": 1, "maxLength": 200}, "body": {"type": "string", "maxLength": 20000},
        "tags": TAGS, "isFavorite": {"type": "boolean"}}, ["id"])),
  # GOALS
  ("get_goals", "goals", "read", "List goals with progress and milestones.",
   obj({"includeCompleted": {"type": "boolean"}})),
  ("create_goal", "goals", "create", "Create a goal with optional milestones.",
   obj({"title": {"type": "string", "minLength": 1, "maxLength": 200}, "details": {"type": "string", "maxLength": 4000},
        "horizon": {"type": "string", "enum": ["short", "long"]}, "deadline": DATE,
        "milestones": {"type": "array", "items": {"type": "string", "minLength": 1, "maxLength": 200}, "maxItems": 20}}, ["title"])),
  ("update_goal", "goals", "update", "Update a goal, record manual progress (0–1) or complete a milestone.",
   obj({"id": ID, "title": {"type": "string", "minLength": 1, "maxLength": 200}, "details": {"type": "string", "maxLength": 4000},
        "deadline": DATE, "progress": {"type": "number", "minimum": 0, "maximum": 1},
        "completeMilestoneId": ID}, ["id"])),
  # PLANNER
  ("get_daily_plan", "planner", "read", "Get the time-blocked plan for a day.", obj({"date": DATE}, ["date"])),
  ("create_daily_plan", "planner", "create",
   "Propose a time-blocked plan for a day. The user reviews and approves it in STANDARD before it is applied.",
   obj({"date": DATE, "blocks": {"type": "array", "items": BLOCK, "minItems": 1, "maxItems": 40},
        "notes": {"type": "string", "maxLength": 2000}}, ["date", "blocks"])),
  ("update_daily_plan", "planner", "update", "Replace the blocks of an existing daily plan (proposal, user approves).",
   obj({"date": DATE, "blocks": {"type": "array", "items": BLOCK, "maxItems": 40},
        "notes": {"type": "string", "maxLength": 2000}}, ["date", "blocks"])),
  # FOCUS
  ("get_focus_history", "focus", "read", "Focus sessions and totals for recent days.", obj({"days": DAYS(7)})),
  # INSIGHTS
  ("get_weekly_summary", "insights", "read",
   "Weekly summary computed from recorded data of the modules Claude may read. Metrics are labelled recorded or estimate.",
   obj({"weekOf": DATE})),
  ("get_monthly_summary", "insights", "read", "Monthly summary computed from recorded data.",
   obj({"month": {"type": "string", "pattern": "^\\d{4}-(0[1-9]|1[0-2])$"}})),
  # DELETION
  ("request_deletion", None, "delete",
   "Ask the user to delete an item. Nothing is deleted immediately: STANDARD shows a pending deletion the user must approve.",
   obj({"entityType": {"type": "string", "enum": ["task", "event", "habit", "journal_entry", "collection_item", "note", "goal", "daily_plan"]},
        "id": ID, "reason": {"type": "string", "maxLength": 500}}, ["entityType", "id"])),
]

catalog = {
  "version": 1,
  "modules": ["calendar", "tasks", "habits", "health", "journal", "collector", "knowledge", "goals", "planner", "focus", "insights"],
  "entityModules": {"task": "tasks", "event": "calendar", "habit": "habits", "journal_entry": "journal",
                     "collection_item": "collector", "note": "knowledge", "goal": "goals", "daily_plan": "planner"},
  "tools": [
    {"name": n, "module": m, "access": a, "description": d, "inputSchema": s}
    for (n, m, a, d, s) in tools
  ],
}

root = pathlib.Path(__file__).resolve().parent.parent
(root / "shared" / "tool-catalog.json").write_text(json.dumps(catalog, indent=2, ensure_ascii=False) + "\n")
print(f"wrote {len(tools)} tools")
