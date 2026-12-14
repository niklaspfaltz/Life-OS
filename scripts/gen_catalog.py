#!/usr/bin/env python3
"""Generates shared/tool-catalog.json — the single source of truth for Claude tools.

Run: python3 scripts/gen_catalog.py && scripts/sync-tool-catalog.sh
"""
import json, pathlib

DATE = {"type": "string", "description": "Calendar date, YYYY-MM-DD, in the user's time zone."}
DATETIME = {"type": "string", "description": "ISO 8601 date-time with offset, e.g. 2026-03-01T09:00:00+01:00."}
ID = {"type": "string", "description": "Stable Life OS identifier (UUID)."}
LIMIT = {"type": "integer", "minimum": 1, "maximum": 100, "description": "Maximum number of results (default 25)."}
ADDRESS = {"type": "string", "minLength": 3, "maxLength": 320,
           "description": "An email address, e.g. anna@example.org or Anna Example <anna@example.org>."}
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

# Look and layout (keep in sync with AppearancePreference, AccentPreset, LayoutDensity, DashboardSection and
# TabBarModules in StandardCore; AppLayoutTests checks it).
MODES = ["system", "light", "dark"]
ACCENTS = ["champagne", "sage", "ocean", "plum", "rose", "graphite"]
DENSITIES = ["comfortable", "compact"]
HOME_SECTIONS = ["todayOverview", "weather", "agenda", "dayIdeas", "tasks", "replies", "habits", "myModules", "sleep", "goals", "focus", "dailyProgress",
                 "quickActions", "journalPrompt", "screenTime", "freeTime", "flipClock"]
TAB_MODULES = ["planner", "tasks", "journal", "health", "habits", "collector", "knowledge", "goals", "focus", "freeTime", "insights", "modules",
               "travel", "screenTime"]

# Free time (keep in sync with FreeTimeRating, FreeTimeLog and FreeTimeProfile in StandardCore).
FREE_TIME_RATINGS = ["productive", "neutral", "unproductive"]

# Day planning (keep in sync with TimeCategory, ActivityIdea.Category and ActivityIdea.TimeOfDay in StandardCore).
TIME_CATEGORIES = ["work", "school", "vacation", "holiday", "appointment", "flexible"]
IDEA_CATEGORIES = ["movement", "outdoors", "mind", "rest", "learning", "creative", "social", "home", "planning"]
TIMES_OF_DAY = ["morning", "midday", "afternoon", "evening"]

# Custom modules (keep in sync with CustomModuleSymbols / CustomModuleLimits in StandardCore).
CUSTOM_SYMBOLS = ["square.grid.2x2.fill", "drop.fill", "cup.and.saucer.fill", "wineglass.fill", "fork.knife", "carrot.fill", "figure.walk", "figure.run", "dumbbell.fill", "bicycle", "bed.double.fill", "heart.fill", "pills.fill", "brain.head.profile", "face.smiling", "leaf.fill", "sun.max.fill", "moon.fill", "bolt.fill", "flame.fill", "scalemass.fill", "book.fill", "graduationcap.fill", "pencil", "paintbrush.fill", "music.note", "gamecontroller.fill", "camera.fill", "airplane", "car.fill", "house.fill", "briefcase.fill", "cart.fill", "creditcard.fill", "dollarsign.circle.fill", "pawprint.fill", "phone.fill", "tv.fill", "clock.fill", "star.fill", "checkmark.circle.fill", "chart.bar.fill", "sparkles"]
FIELD_ID = {"type": "string", "pattern": "^[a-z][a-z0-9_]{0,31}$",
            "description": "Stable key, e.g. amount_ml. Entry values are keyed by it; it never changes."}
FIELD = obj({
    "id": FIELD_ID,
    "name": {"type": "string", "minLength": 1, "maxLength": 40},
    "type": {"type": "string", "enum": ["number", "text", "toggle", "rating", "date", "choice"],
             "description": "toggle = yes/no, rating = 1–5, date = YYYY-MM-DD, choice = one of choices."},
    "unit": {"type": "string", "maxLength": 12, "description": "Number fields only, e.g. ml, km, €."},
    "choices": {"type": "array", "items": {"type": "string", "minLength": 1, "maxLength": 40}, "minItems": 2, "maxItems": 20,
                "description": "Choice fields only."},
    "required": {"type": "boolean"},
    "minimum": {"type": "number", "description": "Number fields only."},
    "maximum": {"type": "number", "description": "Number fields only."},
}, ["id", "name", "type"])
FIELD_UPDATE = obj({
    "id": FIELD_ID,
    "name": {"type": "string", "minLength": 1, "maxLength": 40},
    "unit": {"type": "string", "maxLength": 12},
    "choices": {"type": "array", "items": {"type": "string", "minLength": 1, "maxLength": 40}, "minItems": 2, "maxItems": 20},
    "required": {"type": "boolean"},
    "minimum": {"type": "number"},
    "maximum": {"type": "number"},
}, ["id"])
MODULE_LOOK = {
    "symbol": {"type": "string", "enum": CUSTOM_SYMBOLS, "description": "SF Symbol shown for the module."},
    "primaryFieldId": {"type": "string", "description": "Number, rating or toggle field that is charted and shown on Home. null: count entries."},
    "aggregation": {"type": "string", "enum": ["sum", "average", "latest", "count"], "description": "How a day's values are combined."},
    "chart": {"type": "string", "enum": ["bar", "line", "none"]},
    "showOnHome": {"type": "boolean", "description": "Show a card for the module on the Home screen."},
    "dailyGoal": {"type": "number", "minimum": 0, "description": "Target for a day's value, e.g. 2000 (ml). null removes it."},
}
ENTRY_VALUES = {"type": "object",
                "description": "Field id → value: number for number fields, 1–5 for rating, true/false for toggle, YYYY-MM-DD for date, one of the choices for choice, text for text."}

tools = [
  # CALENDAR
  ("get_calendar_events", "calendar", "read",
   "List calendar events (Life OS events and connected Apple calendars) that overlap a time range. External events are marked with source 'apple'.",
   obj({"start": DATETIME, "end": DATETIME}, ["start", "end"])),
  ("get_available_time", "calendar", "read",
   "Find free time on a day between existing events and time blocks.",
   obj({"date": DATE,
        "dayStart": {"type": "string", "pattern": "^([01]\\d|2[0-3]):[0-5]\\d$", "description": "HH:mm, default 08:00"},
        "dayEnd": {"type": "string", "pattern": "^([01]\\d|2[0-3]):[0-5]\\d$", "description": "HH:mm, default 20:00"},
        "minimumMinutes": {"type": "integer", "minimum": 5, "maximum": 600}}, ["date"])),
  ("create_calendar_event", "calendar", "create",
   "Create an appointment. destination 'standard' (default) stores it in Life OS; 'apple' proposes it for the user's default Apple calendar and needs confirmation in the app.",
   obj({"title": {"type": "string", "minLength": 1, "maxLength": 200}, "start": DATETIME, "end": DATETIME,
        "isAllDay": {"type": "boolean"}, "location": {"type": "string", "maxLength": 200},
        "notes": {"type": "string", "maxLength": 4000},
        "destination": {"type": "string", "enum": ["standard", "apple"]}}, ["title", "start", "end"])),
  ("update_calendar_event", "calendar", "update",
   "Update a Life OS event. Changes to Apple Calendar events are proposals the user must confirm.",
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
   "Propose a time-blocked plan for a day. The user reviews and approves it in Life OS before it is applied.",
   obj({"date": DATE, "blocks": {"type": "array", "items": BLOCK, "minItems": 1, "maxItems": 40},
        "notes": {"type": "string", "maxLength": 2000}}, ["date", "blocks"])),
  ("update_daily_plan", "planner", "update", "Replace the blocks of an existing daily plan (proposal, user approves).",
   obj({"date": DATE, "blocks": {"type": "array", "items": BLOCK, "maxItems": 40},
        "notes": {"type": "string", "maxLength": 2000}}, ["date", "blocks"])),
  ("get_day_context", "planner", "read",
   "What the user's days look like, refreshed whenever the app opens: for each day what is on, what kind of day it is "
   "(workday, school day, time off, public holiday, weekend or open), what each calendar entry means (work, school, time off, "
   "appointment or not blocking) and how that was decided (classifiedBy: the user's or Claude's rule, the calendar's name, a "
   "keyword, marked free, or standard), busy and free time within the user's active hours, and for today and tomorrow "
   "the app's own suggestions. Also the user's planning preferences: rules, own ideas, ideas they are not interested in and "
   "ideas they plan often. Titles are included when Calendar is allowed. Shared for today and the next 13 days.",
   obj({"date": {"type": "string", "description": "First day, YYYY-MM-DD in the user's time zone (default today)."},
        "days": {"type": "integer", "minimum": 1, "maximum": 14, "description": "Number of days from date (default 1)."}})),
  ("set_availability_rule", "planner", "update",
   "Say what certain calendar entries mean for the user's free time, e.g. that titles containing \"Schicht\" are work or "
   "that everything in the calendar \"Schulferien\" is time off. It applies to every matching entry, now and later, and "
   "replaces an earlier rule for the same title or calendar. Use it when get_day_context shows an entry whose meaning is "
   "wrong or only guessed (classifiedBy standard or keyword). The user sees the rule in Life OS and can remove it; rules "
   "the user made cannot be changed.",
   obj({"match": {"type": "string", "enum": ["title", "calendar"],
                  "description": "title: the entry's title contains value (case and accents do not matter). calendar: the entry is in the calendar named value."},
        "value": {"type": "string", "minLength": 1, "maxLength": 80},
        "category": {"type": "string", "enum": TIME_CATEGORIES,
                     "description": "work and school block their time, all-day entries the whole active day; vacation and holiday free the day, so recurring work and school entries on it are ignored; appointment blocks its time; flexible does not block time."}},
       ["match", "value", "category"])),
  ("add_activity_idea", "planner", "create",
   "Add an idea the day planner can suggest for free time, e.g. a sport the user does or something they want to do "
   "more often. It is suggested when it fits the free time, the time of day and the kind of day; the user can plan it, "
   "skip it for a day or mark it as not interesting.",
   obj({"title": {"type": "string", "minLength": 1, "maxLength": 60},
        "minutes": {"type": "integer", "minimum": 5, "maximum": 480},
        "category": {"type": "string", "enum": IDEA_CATEGORIES},
        "times": {"type": "array", "items": {"type": "string", "enum": TIMES_OF_DAY}, "maxItems": 4,
                  "description": "When it fits: morning 05–11, midday 11–14, afternoon 14–18, evening 18–23. Leave out for any time."},
        "freeDaysOnly": {"type": "boolean", "description": "Only on weekends, public holidays and days off."}},
       ["title", "minutes", "category"])),
  # FOCUS
  ("get_focus_history", "focus", "read", "Focus sessions and totals for recent days.", obj({"days": DAYS(7)})),
  # FREE TIME
  ("get_free_time", "freeTime", "read",
   "What the user did in their free time in one week (Monday to Sunday) and for how long, as they logged it in the "
   "evening reflection or under Free time: minutes by rating (productive, neutral, unproductive, unrated), each day's "
   "entries, every activity with its time, on how many days, its rating, who rated it (the user or Claude) and why, the "
   "activities nobody has rated yet, and the week before for comparison. Shared for the last 12 weeks. daySplits shows "
   "for each of the last seven days how Life OS split the user's active hours: time in calendar entries and focus "
   "sessions (with their labels when Focus is shared) counts by itself, the rest is free time; loggedMinutes is what is "
   "logged of it and unloggedMinutes what is still open.",
   obj({"weekOf": {"type": "string", "description": "Any day of the week, YYYY-MM-DD in the user's time zone (default this week)."}})),
  ("rate_free_time", "freeTime", "update",
   "Rate activities the user did in their free time as productive, neutral or unproductive, with one short reason the "
   "user sees: e.g. learning, sport or making something can be productive, rest neutral and endless scrolling "
   "unproductive; judge by what the user wants for themselves where you know it. Rate only activities get_free_time "
   "lists and leave out those the user rated themselves (ratedBy user). A rating counts for every entry of the activity, "
   "earlier and later ones, and replaces your earlier rating of it. The user sees the weekly review in Life OS and can "
   "change any rating.",
   obj({"ratings": {"type": "array", "minItems": 1, "maxItems": 30, "items": obj({
          "activity": {"type": "string", "minLength": 1, "maxLength": 60,
                       "description": "As get_free_time lists it; case, accents and extra spaces do not matter."},
          "rating": {"type": "string", "enum": FREE_TIME_RATINGS},
          "reason": {"type": "string", "maxLength": 200, "description": "One short sentence the user sees."}},
         ["activity", "rating"])}},
       ["ratings"])),
  ("log_free_time", "freeTime", "create",
   "Log what the user did in their free time, as they told you: one activity per call, e.g. \"Gaming\" for 90 minutes. "
   "Log only free time: calendar entries and focus sessions count by themselves (get_free_time daySplits shows how much "
   "is still unlogged). Time for an activity the day already has is added to its entry. Today or one of the six days "
   "before; a day's entries together stay within 24 hours. The user sees it under Free time and can change it.",
   obj({"date": {"type": "string", "description": "The day, YYYY-MM-DD in the user's time zone: today or one of the six days before."},
        "activity": {"type": "string", "minLength": 1, "maxLength": 60,
                     "description": "What the user did, in their words; the same spelling as earlier entries keeps it one activity."},
        "minutes": {"type": "integer", "minimum": 1, "maximum": 1440}},
       ["date", "activity", "minutes"])),
  # MAIL
  ("get_waiting_mail", "mail", "read",
   "Mail that waits for the user's reply, as Life OS shows it on Home: who sent it, the subject, when it came and to "
   "which mailbox, newest first. Spam, newsletters and advertising are left out, and so is mail the user set aside. "
   "Life OS never reads message text, so ask the user what a mail says when it matters. Also lists the user's mailboxes "
   "(isDefault marks the one new mail goes out from) and the drafts you wrote that the user has not sent yet.",
   obj({"limit": LIMIT})),
  ("draft_email", "mail", "create",
   "Write an email for the user to check. You cannot send mail: the draft waits in Life OS under Drafts to check, where "
   "the user can change it and send it from Life OS or open it in their mail app. To answer a mail get_waiting_mail "
   "lists, pass its id as replyTo: the draft goes to its sender with a Re: subject and stays in the conversation, and a "
   "draft you wrote earlier for that mail is replaced. Life OS does not read the mail you answer, so write only what the "
   "user asked you to say.",
   obj({"replyTo": {"type": "string", "minLength": 1, "maxLength": 64,
                    "description": "id of a mail get_waiting_mail lists, to answer it."},
        "to": {"type": "array", "items": ADDRESS, "minItems": 1, "maxItems": 20,
               "description": "Required unless replyTo is set; with replyTo it replaces the sender."},
        "cc": {"type": "array", "items": ADDRESS, "maxItems": 20},
        "subject": {"type": "string", "maxLength": 300,
                    "description": "Required unless replyTo is set; a reply's default is Re: and the original subject."},
        "body": {"type": "string", "minLength": 1, "maxLength": 20000, "description": "Plain text, with the greeting and sign-off."},
        "from": {"type": "string", "maxLength": 254,
                 "description": "Address of one of the mailboxes get_waiting_mail lists. Default: for a reply the mailbox the mail came to, else the default one."},
        "note": {"type": "string", "maxLength": 300, "description": "A short word to the user about the draft, shown above it."}},
       ["body"])),
  # INSIGHTS
  ("get_weekly_summary", "insights", "read",
   "Weekly summary computed from recorded data of the modules Claude may read. Metrics are labelled recorded or estimate.",
   obj({"weekOf": DATE})),
  ("get_monthly_summary", "insights", "read", "Monthly summary computed from recorded data.",
   obj({"month": {"type": "string", "pattern": "^\\d{4}-(0[1-9]|1[0-2])$"}})),
  # CUSTOM MODULES
  ("get_custom_modules", "custom", "read",
   "List the user's own modules (trackers they or Claude defined): fields, how a day is summarised, today's value and how many entries the last year has.",
   obj({})),
  ("get_custom_entries", "custom", "read",
   "Entries of one custom module for recent days (up to a year), newest first, plus one summary value per day.",
   obj({"moduleId": ID, "days": DAYS(30), "limit": {"type": "integer", "minimum": 1, "maximum": 500, "description": "Maximum entries (default 100)."}},
       ["moduleId"])),
  ("create_custom_module", "custom", "create",
   "Propose a new module, e.g. a water or mood tracker, with typed fields. The user reviews and approves it in Life OS before it exists; read get_custom_modules afterwards for its id.",
   obj({"name": {"type": "string", "minLength": 1, "maxLength": 40},
        "fields": {"type": "array", "items": FIELD, "minItems": 1, "maxItems": 12}, **MODULE_LOOK},
       ["name", "fields"])),
  ("update_custom_module", "custom", "update",
   "Propose changes to a custom module (rename, add, change or remove fields, chart, Home card, daily goal). The user approves them and can undo them. Removed fields keep their values; field types cannot change.",
   obj({"id": ID, "name": {"type": "string", "minLength": 1, "maxLength": 40},
        "addFields": {"type": "array", "items": FIELD, "maxItems": 12},
        "updateFields": {"type": "array", "items": FIELD_UPDATE, "maxItems": 12},
        "removeFieldIds": {"type": "array", "items": FIELD_ID, "maxItems": 12}, **MODULE_LOOK},
       ["id"])),
  ("add_custom_entry", "custom", "create",
   "Record an entry in a custom module, e.g. values {\"amount_ml\": 250}.",
   obj({"moduleId": ID, "values": ENTRY_VALUES,
        "date": {"type": "string", "description": "YYYY-MM-DD or ISO 8601 date-time with offset. Default: now."},
        "note": {"type": "string", "maxLength": 2000}}, ["moduleId", "values"])),
  ("update_custom_entry", "custom", "update",
   "Change an entry of a custom module. values are merged; null removes a value.",
   obj({"id": ID, "values": ENTRY_VALUES,
        "date": {"type": "string", "description": "YYYY-MM-DD or ISO 8601 date-time with offset."},
        "note": {"type": "string", "maxLength": 2000}}, ["id"])),
  # LOOK AND LAYOUT
  ("get_app_layout", "appearance", "read",
   "The app's look and layout: light or dark mode, accent colour, spacing, the cards Home shows in order, the three modules in the tab bar, the presets each accepts and recent changes.",
   obj({})),
  ("update_app_layout", "appearance", "update",
   "Propose a change to the app's look or layout; set only what should change. The user reviews it in Life OS before it applies and can undo it later. Only the presets get_app_layout lists exist: no custom colours, fonts, screens or code.",
   obj({"mode": {"type": "string", "enum": MODES},
        "accent": {"type": "string", "enum": ACCENTS},
        "density": {"type": "string", "enum": DENSITIES, "description": "compact puts cards and lists closer together."},
        "homeSections": {"type": "array", "items": {"type": "string", "enum": HOME_SECTIONS}, "minItems": 1,
                         "maxItems": len(HOME_SECTIONS),
                         "description": "Cards Home shows, in order; cards not listed are hidden. Each card once."},
        "tabs": {"type": "array", "items": {"type": "string", "enum": TAB_MODULES}, "minItems": 3, "maxItems": 3,
                 "description": "The three modules in the tab bar, in order. Home is always first and More (with Settings) last. Each module once."}})),
  # DELETION
  ("request_deletion", None, "delete",
   "Ask the user to delete an item. Nothing is deleted immediately: Life OS shows a pending deletion the user must approve.",
   obj({"entityType": {"type": "string", "enum": ["task", "event", "habit", "journal_entry", "collection_item", "note", "goal", "daily_plan", "custom_module", "custom_entry"]},
        "id": ID, "reason": {"type": "string", "maxLength": 500}}, ["entityType", "id"])),
]

catalog = {
  "version": 1,
  "modules": ["calendar", "tasks", "habits", "health", "journal", "collector", "knowledge", "goals", "planner", "focus", "freeTime", "insights",
              "custom", "appearance", "mail"],
  "entityModules": {"task": "tasks", "event": "calendar", "habit": "habits", "journal_entry": "journal",
                     "collection_item": "collector", "note": "knowledge", "goal": "goals", "daily_plan": "planner",
                     "custom_module": "custom", "custom_entry": "custom"},
  "tools": [
    {"name": n, "module": m, "access": a, "description": d, "inputSchema": s}
    for (n, m, a, d, s) in tools
  ],
}

root = pathlib.Path(__file__).resolve().parent.parent
(root / "shared" / "tool-catalog.json").write_text(json.dumps(catalog, indent=2, ensure_ascii=False) + "\n")
print(f"wrote {len(tools)} tools")
