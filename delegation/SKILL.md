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
