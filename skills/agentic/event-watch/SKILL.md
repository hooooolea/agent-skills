---
name: event-watch
description: "Use when the user wants an agent to react to new messages, orders, or other events without polling with the model: '实时盯', '有消息通知我', '不要巡检', 'event-driven', 'watch for new', 'notify me when'. Build a three-layer watcher: a dumb collector appends events to a local inbox file, a zero-token checker notices new lines, and the agent wakes only when an event actually arrives. Idle cost is zero model tokens."
disable-model-invocation: true
user-invocable: true
license: MIT
compatibility: "Agent-agnostic. Needs a long-running collector process (any CLI, webhook receiver, or websocket client) and a scheduler or hook that can run a shell script on an interval. No model calls while idle."
allowed-tools: Read, Write, Bash
metadata:
  version: 1.0.0
  author: ejuer
  hermes:
    tags: [agentic, automation, monitoring, event-driven, notifications]
---

# Event Watch — wake the agent only when something happens

Polling with a model is the expensive way to watch anything: every check
burns tokens, and most checks find nothing. This skill builds the opposite
shape. A dumb process collects events, a cheap script notices them, and the
agent runs only when there is real work.

```
source ──websocket / webhook / CLI watch──> collector (no model)
                                                │ appends one JSON line per event
                                                ▼
                                          inbox/events.jsonl
                                                │ checker script, every N seconds (no model)
                                                ▼
                                    new lines? ──yes──> wake agent, handle events
                                                └─no───> exit silently
```

## When to use

- The user wants to be notified or wants the agent to act when a message,
  order, comment, build result, or file change arrives.
- The current setup is a scheduled agent run that usually finds nothing.
- The source has any push channel: websocket, webhook, server-sent events,
  a CLI with a `watch` / `tail` / `subscribe` command, or a log file.

## When NOT to use

- The source only offers a search or list API with no push channel and no
  log. Then polling is unavoidable; poll with a plain script and wake the
  agent only on change, which is still this pattern with a dumber collector.
- Events arrive constantly. If the inbox never stays empty, batch on a
  schedule instead of waking per event.
- A missed event is unacceptable and there is no way to replay. Keep a slow
  polling fallback as a safety net (see below).

## Build it in four steps

### 1. Collector: dumb, append-only, no model

- Use the source's own watch command or a minimal websocket/webhook client.
  The collector's only job is appending one JSON object per line to
  `inbox/events.jsonl`. It must not call a model, filter by meaning, or
  reply to anything.
- Every event line carries at minimum: a stable `id` from the source, a
  `type`, a timestamp, and the raw payload. Deduplication later depends on
  the stable id, so never invent one from arrival time.
- Credentials (cookies, tokens) live in the collector tool's own config
  directory with owner-only permissions. Never paste them into chat, the
  inbox, or logs.
- The collector must survive disconnects: reconnect with backoff, and on
  restart resume from the source if it supports replay. If it cannot
  replay, say so plainly and keep the polling fallback.

### 2. Checker: zero-token change detection

- A small script (see `scripts/inbox-check.sh`) compares the inbox line
  count against a cursor file. No new lines: exit 0 silently. New lines:
  print only the new lines and advance the cursor.
- Run the checker on the cheapest scheduler available: a hook, cron, or a
  file-watcher. A 60-second interval costs nothing while idle because no
  model runs. Shorter intervals only add process spawns, not tokens.
- The cursor makes handling idempotent: if the agent crashes mid-batch,
  the same lines are not silently skipped, and re-running the checker
  never replays old events. Advance the cursor only after the batch is
  handed off, never before.

### 3. Wake: hand the agent the batch, not the whole inbox

- When the checker prints new lines, start the agent with exactly those
  lines plus the standing instructions for handling them (reply templates,
  escalation rules, bookkeeping). Do not dump the full inbox into context.
- Dedupe by event `id` before acting. Sources redeliver; a duplicate
  message must not produce a duplicate reply or a double-counted order.
- Define escalation up front: which events the agent handles alone, and
  which ones (refunds, disputes, price changes, spending) stop and ask
  the human.

### 4. Verify before trusting it

- Empty inbox: run the checker, confirm it exits silently.
- Synthetic event: append one clearly marked test line, confirm the
  checker prints exactly that line and the agent wakes. Then remove the
  test line and reset the cursor so it is never handled as real.
- Restart test: kill and restart the collector, confirm it reconnects and
  new events still land in the inbox.
- Only after all three pass, retire or slow down the old polling job.
  Keep a slow fallback (for example every few hours) until the collector
  has run cleanly through at least one real event.

## Failure modes that actually happen

- **Login state expires.** The collector dies quietly and the inbox stays
  empty, which looks exactly like "nothing happened". The collector must
  log auth failures to a separate file, and the checker should surface a
  stale collector (no heartbeat, dead process) as its own event.
- **The collector and the checker live on different machines.** Events
  written on machine A are invisible to a checker on machine B, and the
  design silently degrades back to polling. Keep collector, inbox, and
  checker on the same filesystem, or sync the inbox explicitly.
- **Proxy and network quirks.** A browser may reach the source through a
  proxy that terminal tools do not use. Test the collector from the same
  environment it will run in, not from the browser.
- **Unofficial APIs.** Community CLIs for platforms without a public API
  carry account risk (rate limits, risk control). Prefer read/listen-only
  modes first, respect the tool's built-in throttling, and tell the user
  the risk before connecting their account.

## Report honestly

State which parts are verified and which are assumed: collector connected
or waiting on login, checker tested with a synthetic event or not, fallback
polling still on or retired. "Real-time" means the collector pushes; a
60-second checker on top of it is near-real-time, and the difference is
worth one honest sentence.
