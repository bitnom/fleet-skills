---
name: agent-cron
description: Schedule work that needs an agent's judgement so it fires as a labelled prompt into the agent's own lane — create, inspect and remove per-task systemd unit pairs with lane-cron; the guards (blocked, operator draft, working queue, dedupe), missed-slot catch-up, hibernation, and how to write the prompt. Use when scheduling recurring or one-shot work that a steward must judge, when asking what is scheduled or how a fire went, or when deciding between a lane prompt and a plain script timer.
---

# agent-cron — scheduled work that needs an agent's judgement

## Which mechanism — the same three lines in both skills

| What the job needs | Mechanism |
|---|---|
| **A steward's judgement** (read the situation, decide, maybe spawn a worker) | **agent-cron** — a labelled prompt fires into the agent's own lane, where mode, profile and context already exist |
| **Deterministic work** (run this script, no decisions) | **script-timer** (`systemd-timer` skill) — a plain systemd timer runs the command directly, no agent session |
| **A headless agent session** | **NOT AN OPTION** |

The last row is the whole reason this pair exists. `agents-cron` ran every task as an
isolated `pi --print`, which inherits **neither mode nor profile** — a bare pi with default
settings, i.e. **native mode** (swarm-4d6q/swarm-vcr9). Measured cost: no situational
awareness, silent failure, and no steward owning the outcome. If a job needs a session, it
needs *your* session, with your context.

Who may use this: **leader and overlord lanes**, for themselves. A worker that needs
something scheduled reports the requirement, the cadence and why it cannot be a one-off to
the leader that owns its work; that leader decides and installs it.

## When this is right, and when it is not

Use agent-cron when the answer to "run this now" is *a judgement*, not a command:

- a periodic audit where the next step depends on what you find;
- a watch that should **decide** whether to spawn a worker (e.g. "is the release candidate
  published? if yes, hand the verification to a worker");
- anything that may need to ask itself "is this still relevant?" — the prompt can say
  "if this is obsolete, say so and stop", and the lane can act on that.

Do **not** use it for:

- a script that always does the same thing → `script-timer`: a timer running the script is
  cheaper and cannot fail in a new way. Waking an agent every five minutes to run a script
  is strictly worse: more context, more tokens, more failure modes. `prompt-watch` is the
  fleet's exemplar of this class and **must not be converted to a prompt**.
- a wait inside this session → `bash_bg`/`monitor` (`context-economy` skill).
- one wall-clock action you will still be alive for → `systemd-run --user --collect
  --on-active=…`.

## Create

```sh
lane-cron add --lane "$PI_ROOMS_NAME" --name cve-audit \
  --prompt-file ~/Documents/Fleet/prompts/cve-audit.md \
  --every 6h
```

`--lane` defaults to `$PI_ROOMS_NAME`, so an agent normally omits it: the schedule is for
itself. Cadences: `--every 15m|6h|1d`, `--daily 08:00` (local), or `--at 2026-12-05T13:00Z`
for a one-shot. `--prompt-file` is preferred over `--prompt`: the file is re-read at **fire**
time, so editing it takes effect without re-registering, and `list` reports `PROMPT-DRIFT`
when it no longer matches the bytes that were registered.

What `add` writes, and nothing else writes it:

```
~/.config/systemd/user/lane-cron-<name>.service   ExecStart=<lane-cron> fire <name>
~/.config/systemd/user/lane-cron-<name>.timer     OnCalendar=<cadence>, Persistent=true, Unit=…
~/.local/state/lane-cron/tasks.json               the record (and tasks/<name>.json)
```

`add` runs `systemctl --user daemon-reload` and `enable --now` for you. `--no-enable`
writes the units without starting the timer; `--dry-run` prints the unit bytes and registers
nothing. **systemd owns the scheduling**: `Persistent=true` is the missed-slot rule (a slot
that falls while the machine is off fires once after boot), and the journal is the record of
the delivery attempt. Do not build a dispatcher, a queue, or a second clock.

A cadence that does not divide its parent unit (`45m`, `7h`) maps to `OnUnitActiveSec`,
which has **no boot catch-up**; `show` says so rather than implying a guarantee the unit
cannot keep. Prefer a dividing cadence when the catch-up matters.

## Inspect — never guess, never read a journal first

```sh
lane-cron list                     # this lane's tasks: cadence, last run, last outcome
lane-cron list --all               # every lane
lane-cron show cve-audit           # units, catch-up, last fires, and the prompt verbatim
lane-cron runs cve-audit --limit 10
lane-cron status                   # non-zero on a stale timer, a failed fire, PROMPT-DRIFT
```

`runs.jsonl` (`~/.local/state/lane-cron/runs.jsonl`) gets **one JSON line per fire** —
`at`, `task`, `slot`, `missed`, `outcome`, `detail`, `session`, `state_change_seq` — so
"when did this last run and did it work" is answerable without reading journals. `status`
is the check to run before trusting a schedule: a task whose timer is dead, whose last fire
failed, or whose last three fires were skipped by a guard is a finding, not a quiet success.

## Remove and disable

```sh
lane-cron disable cve-audit        # stop the timer, keep the record and history
lane-cron enable cve-audit
lane-cron remove cve-audit --yes    # disable, delete both units, keep runs.jsonl
```

Removal deletes the units and the record; the history stays, because "it used to run and
here is the evidence" outlives the schedule. A `remove` without `--yes` refuses — deleting a
schedule is the silent-failure repair, so it should not be a typo away.

## What every fire looks like

The CLI **composes** the prompt; the operator's text is the body, never the whole prompt:

```
[lane-cron:cve-audit — self-scheduled every 6h by yellowstone-leader, slot 2026-12-05T03:00:00Z — NOT from the operator]
CATCH-UP: the 2026-12-05T03:00:00Z slot (and 0 after it) did not fire. This is ONE catch-up run; the missed slots are NOT replayed.
                                    (or "On time: slot …")
<…the task body…>

FIRE RECORD (added by lane-cron): task cve-audit (lc-1a2b3c4d), slot …, fired …, dispatch session <uuid> (<session path>).
Record what this fire did — one short line naming what changed and where — so this schedule has an auditable outcome; the session above is where a reader can check it.
Dedupe: if a run of cve-audit is already in flight — a worker still working it, or the previous prompt not yet acted on — stop and report that instead of starting a second.
```

The provenance line exists because a prompt delivered mid-turn is indistinguishable from
the operator speaking. The fire record is what makes a fire auditable after the fact: the
session id ties the turn to a transcript a reader can open.

## The guards, and the costs they carry

| Situation | Behaviour |
|---|---|
| lane **blocked** (approval dialog) | **skipped**. herdr rejects a prompt there, so an attempt would be a lie. |
| operator **draft** in the composer | **skipped**. Never type over in-flight text. A *withheld* read is not an empty box and is skipped too. |
| lane **working** | **QUEUED** behind the live turn (it delivers). **Cost, and it is real: on a GOAL lane the queued prompt PAUSES THE GOAL.** If pausing the goal would be wrong, do not schedule into that lane while it is running a goal. |
| lane **hibernated** (rez) | woken first (`rez wake`), then delivered. A wake that fails is a *failure*: the fire fails, the journal shows it, `status` reports it. |
| same job already queued | **deduped**: suppressed while the previous prompt is unconsumed (`state_change_seq` unchanged). Re-allowed as soon as the lane takes a turn. |
| missed slots | **ONE catch-up**, the prompt names the missed slot, later slots are not replayed. |
| three fires in a row skipped | `status` reports it. A skipped fire is healthy; a *series* of them means the job is not running. |

## Writing the prompt — it is a memo to your future self

Short. The future you has the context, the repo and the tools; it does not need the spec
restated. What it needs:

1. **What to decide or do**, in one or two sentences.
2. **Name the worker to spawn** when the heavy lifting is real: which lane, in which
   worktree, with what brief — e.g. "spawn a worker in a worktree with `bd show <bead>`".
3. **What to report, and to whom** — one line, and the lane or leader that needs it.
4. **The dedupe guard** — say what "already in flight" looks like and to stop if it is.
5. **An exit clause** — "if the bead is closed, or the release is already published, say so
   and stop" is what stops a schedule outliving its purpose. A stale prompt armed for days
   was one of the measured failures this mechanism replaces.

Never put a secret in a prompt (`show` prints it verbatim). Never write a prompt that needs
an answer from the operator — there is nobody at the keyboard at 03:00; the prompt must be
decidable, and the escalate-to-operator route is the `unblock` skill.

## Never

- Never schedule a headless `pi --print` session, and never re-introduce one "just for this
  job". That is the defect, not a shortcut.
- Never build a dispatcher/queue on top of this: systemd already schedules, catches up and
  journals, and a second implementation of any of the three is how they disagree.
- Never edit a generated unit by hand: `lane-cron units <name>` rewrites it from the record,
  and the next `add --replace` would drop the edit.
- Never treat `systemctl is-active` as evidence a job works. Read `lane-cron status` and
  `runs.jsonl`.
