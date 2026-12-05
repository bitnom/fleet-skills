---
name: script-timer
description: Schedule deterministic work as a plain systemd timer that runs the command directly — no agent session; generate the unit pair with fleet-task so the failure path (OnFailure, an appended log, an alert that reaches the owning lane, and a non-zero status) cannot be left out. Use when installing or reviewing a scheduled script, choosing between a script timer and an agent prompt, or when a scheduled task has been failing and nobody noticed.
---

# script-timer — deterministic scheduled work, with the failure made visible

## Which mechanism — the same three lines in both skills

| What the job needs | Mechanism |
|---|---|
| **A steward's judgement** (read the situation, decide, maybe spawn a worker) | **agent-cron** — a labelled prompt fires into the agent's own lane, where mode, profile and context already exist |
| **Deterministic work** (run this script, no decisions) | **script-timer** — a plain systemd timer runs the command directly, no agent session |
| **A headless agent session** | **NOT AN OPTION** |

The last row is the reason the pair exists: `agents-cron` ran every task as a bare
`pi --print` with neither mode nor profile — native mode (swarm-4d6q/swarm-vcr9). A
deterministic job must not pay for a session at all, and a job that needs judgement must
run in the lane that has one.

## The failure this skill exists to prevent

`agents-cron`'s observable failure was **silence**: `subrouter-flash-daily-refresh` errored
twice unnoticed while carrying a stale banned-rule prompt for days. A timer that fails
quietly is the same defect with a cleaner implementation. So this pattern is only complete
when all three questions have an answer:

1. **Where does the output go?** `StandardOutput=append:` and `StandardError=append:` to
   `~/.local/state/fleet-tasks/<name>/out.log`. One file, both streams, appended — a crash
   tail and a normal line are equally preserved.
2. **How does a non-zero exit become visible?** `OnFailure=fleet-task-alert@%n.service`. The
   notifier runs `fleet-task alerted %i`, which **records** the alert (with `Result`,
   `ExecMainStatus`, the unit and the log tail) and then **tells the owning lane** through
   the same guarded delivery as agent-cron — so the message cannot land on the operator's
   draft or an approval dialog. The record is written *first*: an unreachable lane must not
   cost the evidence.
3. **How does a human or agent learn it has been failing?** `fleet-task status` exits
   **non-zero** while any alert is unacknowledged or the last `Result` is not `success`, and
   `fleet-task list` marks the task. `fleet-task ack <name> --by <lane>` clears it once
   someone has actually dealt with it. A wake, a gate or a dashboard can run `status` and
   see red; silence is never the healthy state.

`systemctl --user status <name>.service` and the journal remain the deep record. The point
of the three above is that nobody has to know to look there.

## Install — let the CLI write the units

```sh
fleet-task add --name prompt-watch-direct \
  --exec "/home/bitnom/.overlord/tools/prompt-watch.py tick" \
  --every 5m \
  --owner-lane overlord \
  --timeout 120 \
  --enable
```

What it writes and enables:

```
~/.config/systemd/user/fleet-task-<name>.service
    Type=oneshot
    StandardOutput=append:~/.local/state/fleet-tasks/<name>/out.log
    StandardError=append:…
    ExecStart=<command>
    TimeoutStartSec=<timeout>
    OnFailure=fleet-task-alert@%n.service
~/.config/systemd/user/fleet-task-<name>.timer
    OnCalendar=… | OnUnitActiveSec=…   Persistent=true
    WantedBy=timers.target
~/.config/systemd/user/fleet-task-alert@.service    (shared notifier)
```

`--print` shows the exact bytes before any unit is installed; `--no-enable` (the default is
enable with `--enable`) lets you write and inspect first. (`--print` is not fully side-effect free:
it still writes the task record under `~/.local/state/fleet-tasks/<name>/task.json`, so a later
`add` of the same name needs `--replace`.) `--env KEY=VALUE` passes
environment; it is visible in `systemctl show`, so **never put a secret there** — read it
from a mode-600 file the script owns.

## Inspect

```sh
fleet-task list                 # every task, cadence, owner, and open-alert count
fleet-task status               # last Result + open alerts; NON-ZERO while failing
fleet-task status --json
fleet-task log <name> --limit 60 # the appended output
fleet-task ack <name> --by <lane>   # after the failure has been dealt with
fleet-task remove <name> --disable  # disable, delete the units, keep the log
```

Run `status` when you are asked "is X still running?" — and when you are not asked, from
whatever periodic check owns the task's area. `ActiveState=active` on the timer proves the
clock is armed, **not** that the job works: a oneshot service is normally `inactive` between
runs, and a timer can be active while every run has failed.

## The exemplar: prompt-watch

`~/.overlord/tools/prompt-watch.py` runs every five minutes, decides its actions
deterministically (digest a prompt file, route the change to a reload / reapproval /
relaunch), verifies from artifacts and records every run. It is a **script timer**, and it
stays one. Waking an agent every five minutes to run it would add context, tokens and failure
modes for no judgement gained. When you are asked to "move the scheduled tasks to prompts",
this is the one that must not move.

## Before you install one — checklist

- [ ] The command is **idempotent** and safe to run twice concurrently (`flock` if not).
- [ ] It writes its own run artifacts; the timer only guarantees the exit status.
- [ ] `TimeoutStartSec` is set above the worst legitimate run — the oneshot default of 90s
      kills a real job mid-way.
- [ ] `--owner-lane` names a lane that still exists. An ownerless task records its alert and
      tells nobody; `add` says so on stderr when you omit it.
- [ ] **The command's exit code means what `OnFailure` will read it as.** A tool whose non-zero
      status is its own normal state (prompt-watch: `0` PASS, `1` an action failed, `3` skipped,
      `4` backlog with nothing failed) must not be wired straight to `OnFailure`, or the alert fires
      every run until everyone learns to ignore it. Map the normal codes and let OnFailure mean
      "the mechanism failed": `--exec "/bin/sh -c '… tick; rc=$?; case $rc in 3|4) exit 0;; *)
      exit $rc;; esac'"`. If one code means "work is stuck on something only a human can fix",
      ALSO rate-limit that one code while leaving `2`, `124`, `127` and unexpected codes to fail
      every run — a standing condition must not shout every five minutes, and a broken mechanism
      must never be quiet. Rate-limit on the UNION of failed `lane|action` pairs seen in the window,
      not on a snapshot and not on a bare timestamp: a snapshot re-alerts when a lane merely crosses
      deferred<->failed as it sleeps (measured: the set oscillated 9,6,7,9,7,7,5,8 in eight runs with
      nothing new in it), and a timestamp also silences a NEW failure beside the known one. A pair
      not in the union alerts at once; the union resets with the window so one heartbeat per window
      proves the check is still running. `tools/prompt-watch-timer.sh` in the Overlord space is the
      worked example. Say in the task's record why the mapping and the window exist.
- [ ] The output path exists and is rotated by the script if it can grow without bound.
- [ ] No secret in `--env` or the unit file.
- [ ] `fleet-task status` is green **after** a forced failure test: `systemctl --user start
      fleet-task-<name>.service` with the command temporarily exiting non-zero, then check
      the alert appeared and was delivered.

## Never

- Never install a timer without `OnFailure` and an owner. That is the silent-failure shape
  this skill exists to prevent, and `fleet-task` will not generate one.
- Never use a headless agent session for a deterministic job, and never "temporarily" move a
  script timer onto one.
- Never treat `systemctl is-active` or an empty log as health — check `fleet-task status`.
- Never put a scheduled script's secrets in the unit file or in `--env`.