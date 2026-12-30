---
name: delegation
description: "Delegate work to a worker lane correctly: load before any spawn or delegation, spawn through herdr and pil in the lane's own worktree, have the executor claim its own bead, read back brief delivery, and record justification for the one narrow parent-tab exception. Use whenever a leader lane is about to create, spawn, or brief another lane."
---

# Delegation

A leader never implements. It decides, briefs, reviews and lands; a worker lane in
its own worktree does the implementation, at every size — a one-line fix is a
one-line brief. This skill is the procedure for putting that work into a lane
correctly. Load it before any delegation or spawn; the leader modes require the
load, and `test/verify-delegation-guard.py` pins that requirement.

## The launch-shape preflight

Before the spawn, answer the nine checks below and paste them into the brief
as a **launch shape** record — one line per check, the label and its value.
The brief carries the record; the lane's report does not. A launch with a
missing answer is refused, and the refusal is cheaper than the seam.

1. **Visible lane** — a named Herdr pane the operator can see, not a headless
   process; the pane id is read back from the spawn receipt.
2. **Worktree subspace, not a tab** — the tree comes from `herdr worktree
   create` (or `spawn-lane --role worker`, which does it), so the workspace
   records a linked worktree and the lane owns a branch. A plain parent tab is
   the narrow non-Git exception, with its justification recorded in the brief
   and on the bead before the spawn.
3. **Files present on vici** — every path the brief names is checked on the
   host the worker runs on (`ssh vici` when the lane is elsewhere), and a
   missing path is fixed or named before the spawn, not discovered after it.
4. **Cost tier matches the task** — the brief states the tier and the profile
   that realises it (`spawn-lane --profile NAME`, `PI_PROFILE`). A high-cost
   lane on a routine task is a defect, not a default.
5. **Pairing or token location known before the operator taps** — if the task
   needs the operator to pair, approve or tap, the brief names where the code,
   token or QR lives — file path, inbox, terminal, dashboard — or states that
   no operator interaction is required.
6. **Bead created, ID to the lane** — the bead exists, labelled, with its
   Deployment line, and its ID is in the brief the lane reads back. The
   executor claims it from its own pane.
7. **Follow-up armed** — a successor bead is created, or a named trigger, date
   and owner recorded, before the kick-off. A prose seam is not a follow-up.
8. **Worker verified running** — after the launch, the pane cwd is the
   worktree root and the branch is the lane's branch, read from the pane rather
   than assumed.
9. **Provider route serving** — the route the lane will run on is checked before
   the spawn (the serving canary, which sends a real inference request: a
   health endpoint reading 200 is not a serving route), and a route that is not
   serving is not staffed into — the work is queued with a stretched successor
   instead.

The record keys are fixed, so the check is mechanical — a missing key or an
empty value refuses the launch:

```text
visible lane:
worktree subspace:
files present on vici:
cost tier:
pairing or token:
bead created:
follow-up armed:
worker verified running:
provider route serving:
```

`test/verify-launch-shape-preflight.py` pins this text and proves the checker
discriminates.

## The staffing bundle

The launch-shape record above is the **brief's** view of a kick-off. The **bundle** is its
machine-readable twin, and it is what the staffing wrapper judges: a launch missing any part of it
is refused, with every missing part named.

A bundle carries the bead id, the successor's cron id and next_run, both monitor ids, the
space/cwd/worktree, the lane's PATH, the **serving canary**, and — for an image job — the
image's entrypoint root and sshd:

```bash
kickoff-preflight.py --template > /tmp/bundle.json   # the skeleton
spawn-lane --workspace <ws> --label <lane> --role worker \
  --bead <bead> --bundle /tmp/bundle.json --prompt-file <brief>
```

`spawn-lane` refuses **before it creates anything** when the bundle is missing an element, and it
names every missing element in one refusal — the check is atomic, so a bundle missing the
successor *and* a monitor is fixed once, not twice. A bead-scoped launch needs the bundle; a
launch with no bead does not. The bundle is also cross-checked against the launch it describes,
so a bundle naming another workspace, cwd, worktree or bead is refused under that element's name.

### The serving canary

The bundle's `serving_canary` block names **where the canary result is recorded**
(`chronicle`) and **the command that re-queues the work** (`queue.command` — an argv list, with
`{retry_at}` and `{route}` substituted, never a shell string). The standard command is
`kickoff-queue.py --cron-id <this bundle's successor.cron_id> --at {retry_at}`: it finds the
successor, refuses one it cannot find (naming it), and re-arms it as a one shot at the stretched
time, keeping the successor's id, name, lane and prompt. The preflight refuses a queue command
whose `--cron-id` is not this bundle's own successor, because re-arming somebody else's follow-up
leaves this bead's work queued nowhere.

Before the pane is created, the
route the lane would run on is asked whether it **serves**: a health endpoint reading 200 is not
a serving route (the Dec 29, 2026 audit measured a route that timed out on inference while its
health endpoint read 200), so the canary sends a real inference request and judges the answer —
`serving`, `unavailable`, `timeout`, `error`, or `unmeasurable`. `unmeasurable` means the
canary could not be **run**, and it is never read as `serving`.

A route that is not serving is **queued** with a stretched successor (now + the bundle's
`stretch_minutes`) and the launch is **refused** before anything is created — no pane, no tab,
no lane. A bundle that names a route is cross-checked against the route the launch will use; a
bundle with no canary at all is refused under that element's name. A dry run reports the refusal
and queues nothing.

A lane-status monitor addresses a **pane**, and the pane does not exist before the launch, so its
id cannot be in a bundle written before the launch. Name the monitor without an id and set
`"arm_monitors": true`: the wrapper arms it at launch, reads the id back from the armed monitor,
writes it into the bundle and records it on the bead. A bundle that cannot be sealed is a refused
launch.

`docs/fleet-model/kickoff-bundle.md` has the full bundle, every element, the verdict table and
the refusal.

## The spawn, in order

1. **Create the tree first.** A code-changing worker starts in a worktree that
   herdr created, before the lane exists:

   ```bash
   herdr worktree create --workspace "$HERDR_WORKSPACE_ID" --branch worktree/<lane> --label <lane> --no-focus
   ```

   For a JJ checkout use `worktree-lane --name <lane> --backend jj --role worker`
   instead (see the `herdr` skill). Never start a lane and then ask it to make its
   own checkout, and never create the tree with `git worktree add` yourself: only
   herdr's own worktree actions stamp the workspace membership every other tool
   reads. `spawn-lane --role worker` does this whole step for you and is the
   default; prefer it over hand-rolling the sequence.

2. **Start the lane in the returned root pane**, role and profile explicit — a bare
   `pil` restores the pane's default profile, which is often leader:

   ```bash
   herdr pane run <returned-pane-id> env PI_MODE=worker PI_PROFILE=worker PI_MODE_CONFIRM_PROJECT=1 pil
   ```

   The tab label is the lane's identity (see `lane-identity`); set it before launch
   and verify the returned pane is an idle shell, not an occupied agent.

3. **Brief it, then read the brief back.** Send the brief once `spawn-lane` reports
   the lane named and idle, and prove delivery from the lane's own session —
   read it back by grepping the session file for a phrase only the brief carries.
   A spawn receipt or a session's byte size proves nothing. See the prompt-once
   discipline in the `herdr` skill.

   **A brief that kicks off local-model serving carries the exclusion and the
   preflight.** Any brief starting SGLang, llama-server, ollama or a local
   vLLM must state the server-only exclusion where the standing rule applies
   (LFM3 local work revoked Dec 11 2026; vici server-only), and must carry a
   preflight BEFORE any start: a read-only `proc-find` check that no local
   serving process (sglang, llama-server, ollama) is already running, device
   intent checked (GPU server leg vs accidental local CPU leg), and
   RAM/VRAM/disk headroom measured. After kickoff, verify the serving process
   is the intended server-side one and no local CPU server was started. A
   local leg under the standing rule needs a recorded Operator/Tom exception
   on the bead first — the Dec-13 local CPU SGLang gate burned ~4h before the
   laptop guard stopped it (swarm-a5w9.11.2, third recurrence; swarm-a5w9.11
   ENGINE CANNOT SERVE; swarm-j1pkb headroom warning). `test/verify-local-
   exclusion-preflight.py` pins this text.

4. **The executor claims its own bead.** The worker runs, from its own pane:

   ```bash
   BEADS_ACTOR=<lane> bd update <bead> --claim
   ~/.overlord/tools/heartbeat-while.sh --bead <id> --cadence 240 --actor <lane>
   ```

   Claim by executor, not by delegator: a leader that claims and hands off burns
   the binding it published, leaving the working lane invisible to stall detection.
   The leader never claims on the worker's behalf and never closes the bead — the
   leader lands, pushes, live-verifies, and only then closes.

   **Worker self-arm at DONE.** A worker that discovers followup work creates
   the followup bead itself before its DONE report (self-arm: labeled, with its
   Deployment line stated, assignee = the deploy-owning leader, not the
   worker) and cites the id in its report comment and DM. A prose seam is not
   a successor — followup named only in the report prose is followup lost
   until someone chases it. Self-arming creates no other authority: the worker
   still never closes the parent bead and never pushes or installs beyond its
   brief; the leader close gate resolves the successor id at the object before
   closing.

5. **Monitor and land.** Arm a wait on the lane settling (never a blocking
   `herdr agent wait`), review the artifact at its commit sha in the bead, and
   land it yourself. Verify the landing by path and by patch at the named ref,
   not by a branch name that can move. Nothing waits needlessly: if a step needs
   no result from another lane, person, or system, do it now in-turn; never end a
   turn, idle, or sleep solely to wait for a monitor, timer, lease, or another lane
   when gainful work in your remit remains — waiting is only for a named dependency
   with a reliable wake condition (monitor armed + PID-proved, or a dated record),
   stated explicitly, and config injections repeating standing configuration are
   not new work and never a reason to wait.

   **Three monitors, one lane.** The bead monitor fires on bead **closure**; the
   lane-status monitor fires on the pane going **idle / done / blocked**. Neither
   fires when a lane keeps `working` while making no progress — the loop the
   Dec 28 19:23 - Dec 29 01:23 EST audit found (pass-8 P9: about eighteen
   twenty-minute timer checks in six hours against one looping lane). Arm the
   progress-delta monitor for that case:

   ```bash
   muse monitor add \
     --when "/usr/bin/python3 /home/bitnom/.overlord/tools/progress-delta.py --bead <bead> --lane <pane> --watch <absolute-worktree-path> --interval 2700 --state-dir /home/bitnom/.local/state/progress-delta" \
     --message "progress-delta: no progress on <bead> while <pane> reports running" \
     --chat 890e3920-bd5f-4bf2-bdc9-e97b224b2077 --name progress-delta-<bead> \
     --repeat --every 60s --ttl 1d
   ```

   Every path in a `--when` command is **absolute**: the monitor daemon's `PATH`
   does not contain `~/.local/bin`, so a bare `bd` or `herdr` in the command is a
   silent failure waiting to happen. `docs/fleet-model/progress-delta-monitor.md`
   has the full arming, the interval choice and its measured basis, and how to
   read the monitor back.

   The daemon's own PATH now carries `~/.local/bin` through a systemd drop-in
   (`~/.config/systemd/user/muse-monitor.service.d/override.conf`), so a bare
   `bd` resolves there too — but the absolute paths stay, because the drop-in is
   a host fact and the absolute path is a rule that travels with the recipe.

## The one exception: a parent-tab spawn

A worker may run as a plain tab in the parent workspace only where no worktree
can exist: the location is not tracked by Git and cannot be made into a worktree
(a Documents space, a scratch directory). That is the whole exception.

- Every worker that changes files in a repository gets a worktree, even
  read-only and research workers: give them a tree, or record the justification
  below and spawn the tab deliberately.
- State the justification where anyone can read it — in the brief and on the bead —
  before spawning, not after.
- Through `spawn-lane` the justification is a flag, and it is recorded in the
  spawn summary whether the workspace describes a Git checkout or not:

  ```bash
  spawn-lane --workspace <ws> --label <lane> --role worker --no-worktree \
    --parent-tab-justification "<why no worktree can exist>" --prompt-file <brief>
  ```

  Without the flag the spawn refuses before creating anything; with it, the
  spawn proceeds and the justification is recorded in the spawn summary — and
  it must also be in the brief and on the bead. A worker default spawn in a Git
  workspace never reaches the tab path at all: it plans a worktree.

An unjustified parent-tab spawn is a compliance defect: the lane has no branch,
no isolated tree, and no diff to review, and work done that way is invisible to
the tools that account for the fleet. If you find one, say so on its bead rather
than working around it.

## What this skill is not

Spawn mechanics live in the `herdr` skill; naming and identity in `lane-identity`;
the bead lifecycle in `beads`. This skill owns the delegation procedure itself:
tree first, executor claims, brief readback, leader lands, exception recorded.
