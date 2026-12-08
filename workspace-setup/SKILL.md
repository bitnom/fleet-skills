---
name: workspace-setup
description: The fleet procedure for creating a fleet space - build the directory and its scaffold, wire the herdr workspace and tab, launch the leader lane, join the shared beads database, and prove it from artifacts. Drive it with the `space-create` CLI, which enforces the order; the prose here covers the layer the CLI deliberately stubs. Use when the operator asks for a new fleet space, to scaffold a space, to set up a leader lane for a project, to onboard a repo as a space, or when a space already exists with no `.pi/` and no leader lane.
---

# Workspace setup

The job is not "make a directory". A space is a directory, five scaffold files, a named herdr tab,
a leader lane running under an explicit mode and profile, an optional beads join, and a gate run
that proves all of it.

**Run `space-create`. Do not execute this procedure by hand.** The order below is the order the
CLI enforces at runtime; reading it is how you know what it is doing and what is left for you.

```bash
space-create create <name> --dir <path> [--template <type>]     # exit 3 = stubs remain (normal)
space-create create <name> --dir <path> --dry-run                # print the plan; write nothing
space-create check  <name> --dir <path>                         # 3 stubs remain · 0 filled
space-create status <name> --dir <path>                         # state + live reads
space-create destroy <name> --dir <path> [--purge-dir]          # teardown, in the order that works
```

`--dry-run` is ONE flag for EVERY write, and it applies to `create`/`repair` and `destroy`. It
prints the directory and git actions, every scaffold and template path, the resolved template, the
workspace label and path, the tab label and the lane it would launch — and it performs none of them:
no directory, no scaffold, no `git init`, no workspace/tab/lane, no beads join, no home/ mirror, no
gate edit and no state file. It exits 0 when a plan was produced. The acceptance in
`test/verify-space-create.py` counts what the fake transport was asked to do and what the filesystem
holds, because "the tool says it changed nothing" is not evidence. Do not simplify the flag back to
covering only some steps: a dry run that writes is worse than no flag, since it turns caution into a
partial mutation — the same shape as a gate with no failure condition before the destructive step.

The script is `space-create` in this skill directory. Install it by symlink so the checkout stays
resolvable — `ln -sf <yellowstone>/src/skills/fleet-skills/workspace-setup/space-create
~/.local/bin/space-create` — because the mirror and gate steps need to find that checkout. A copy
needs `--repo-root <yellowstone>`; without it those two steps report that they were skipped, and
say why, rather than pretending.

## Why this is a program and not a checklist

Every step below fails *silently* when it is reordered, and each failure leaves a lane that looks
healthy. This is the reason the CLI exists, and it is the part a reader must not delete when they
tidy the prose:

- **A tab named after the launch gives an unnamed lane.** The lane name is taken from the herdr
  tab label *at spawn* (`pil` slugifies it), so it cannot be fixed in the running process. The
  lane runs, its footer looks right, `rooms_who` cannot reach it, and every DM to the expected
  name goes nowhere. herdr auto-names a fresh tab with a bare number (`1`) and `pil` refuses such
  a label — the correct failure, and not the intended outcome.
- **Scaffold files written after the launch give a lane with no contract.** Same shape: nothing
  errors, the lane just composes onto the fleet contract and never sees anything space-specific.
- **`herdr workspace create --cwd <absent path>` neither creates the directory nor errors.** The
  pane silently falls back to `$HOME`. Measured 2026-12-05: `--cwd /tmp/sc-nonexistent-154198`
  returned a workspace whose root pane reported `cwd: /home/bitnom`, with the directory still
  absent afterwards. Everything downstream — scaffold, `git init`, the leader's cwd — then lands
  in the operator's home directory.
- **`bd init` run from the wrong cwd** writes nothing, and leaves an untracked `.beads/` plus
  `.beads.gate.lock` behind, so the "clean tree after setup" check has to be explained away.
- **A half-updated scaffold gate.** The gate carries the space list **twice** — a bash `SPACES`
  array and a python `SPACES = [ ... ]` list — and updating one and not the other is the
  documented way this step half-works: bash-only leaves the new space's mode files never
  skill-checked, python-only means no file comparison at all. Both are silent.
- **A footer is a point-in-time fact.** Measured 2026-12-05 on a live throwaway create: the leader
  read `mode:leader ... profile: leader`, and 9 seconds later the pane was held by `rez keeper`
  with the lane `state=sleeping, reason "idle 3600s (default)"` — idleness computed from a session
  file a lane that had just started had not written yet. Reporting "verified" from that single
  read would have been an unverified success. So the launch re-reads the footer after a stability
  window and treats a footer that has gone as a failed launch, naming the keeper.

A procedure whose failure mode is "it looks like it worked" is a program. So the guards are in the
code and pinned by `test/verify-space-create.py`, not by a comment asking the reader to be careful.

## What the CLI does, in the order it does it

Each step reads its own precondition from live state and refuses rather than proceeding.

1. **preflight** — validates the name against herdr's agent-name rule (the lane is `<name>-leader`,
   so the room is 32 − 7 characters), refuses a name reserved by a human participant, and refuses
   a dirty git tree unless `--allow-dirty`. On a re-run its own five untracked files are excluded
   by path, so a repair is not blocked by the first run's output.
2. **directory** — creates the directory if it is absent, `git init`s it, and makes an empty
   initial commit when the repo has no HEAD (so branch and HEAD can be recorded before *and*
   after). A missing directory is the normal case; it is not a refusal.
3. **scaffold** — writes the five files, each carrying `TODO(space-create)` markers. A file whose
   marker is gone has been filled by an agent and is **kept**, and the run says so.
4. **workspace** — creates the herdr workspace *after* the directory exists, then reads the
   pane's cwd **from its process** and refuses on a mismatch, closing the workspace it just
   created. The workspace record echoes the argument we passed, so it cannot prove the argument
   was honoured; the process is the measurement.
5. **tab** — renames the tab to `<name>-leader` and re-reads the live label. A rename that
   answered ok and did nothing stops here, before any launch.
6. **launch** — asserts the step order, re-reads the tab label *again* immediately before the
   launch, checks the pane's foreground is a shell, then sends
   `env PI_MODE=leader PI_PROFILE=leader PI_MODE_CONFIRM_PROJECT=1 pil`. It then verifies the
   footer **in pane content** (`mode:leader ... profile: leader`) and that herdr resolves the lane
   **by name**. herdr's own `done`/`working` is not evidence: a turn ended, it did not prove a
   launch. Finally it re-reads the footer after `--stability-seconds` (default 15) and fails if it
   has gone. If the pane is held by this lane's **own** keeper (`rez keeper --lane <lane>`), that
   is not a foreign command in the way — it means the lane exists and is asleep, so the repair is
   `rez wake <lane>`, not a second launch into the keeper's pane.
7. **beads** — joins the shared database in the only form that works from any directory:
   `mkdir -p <space>/.beads` then `BEADS_DIR=<space>/.beads bd init --server --server-host
   127.0.0.1 --server-port 3307 --database swarm -p swarm --stealth --skip-agents
   --non-interactive --role maintainer`, **with the space as cwd** (that is the form where
   `--stealth` writes `.git/info/exclude`). Verified with `bd dolt show`, not `bd where`. A space
   that is not a repo, or that is deliberately not tracked, is reported as *not joined* rather
   than left ambiguous.
8. **mirror** — writes the five files into `home/<path-relative-to-$HOME>/` in the yellowstone
   checkout. A live file that has been edited (no stub marker) is **not** copied in either
   direction: the gate treats a divergence as a decision for a person, recorded in
   `test/space-scaffold.divergences`.
9. **register** — adds the space to **both** gate lists, repairs a half-updated gate to the
   union, re-parses what it is about to write and refuses if the two lists would still disagree,
   then runs the gate. It requires a printed `ok` line naming the space: a gate that exits 0 and
   says nothing about this space has not checked it, so silence is not a pass.
10. **verify** — prints what it verified from artefacts: each file's path and sha256, the herdr
    labels it created, the footer it read from pane content, the beads reading, the gate's exit
    code, and the git branch/HEAD before and after.

Re-running **repairs**: an existing workspace is reused, an existing tab label is left alone, an
already-live lane is not launched twice, an existing `.beads` on the right database is reused, a
filled scaffold file is never overwritten, and a template choice recorded on the first run is kept
when `--template` is omitted (omitting the flag means "what this space already decided"; passing
`--template none` means no template, really).

## The layer the CLI cannot do — and stubs instead

Exit **3** means "every step ran, and judgement remains". That is the normal result of a create,
not a failure. Two distinct kinds of stub, and both are named in the output:

1. **Space-specific judgement.** `AGENTS.md` carries three stubs (what the space is, its boundary,
   and the claim it will not let a lane round up) — four when no directory template was installed,
   because the template section is then a stub too — and each mode file's `systemPrompt` is a stub.
   Write them yourself; the CLI will not.
2. **The template's files vs its skills.** A template is a **directory** per type
   (`~/.overlord/workspace-templates/<type>/`), and the CLI **copies its contents** into the new
   space root — `README.md`, plus any `skills/`, `scripts/`, `config/` and seed files — preserving
   relative paths and never overwriting a file that already exists and differs. What it cannot
   install is the **skills its `README.md` lists**: that is a separate agent-executed step, and
   claiming a name equals an install would be a false success — worse than the manual step it
   replaced. A legacy `<type>.md` still resolves, and still gets the old stub: named, not installed.

### Filling them

**`AGENTS.md`** — space-specific only. Fleet rule `08bbf2ce5`: a space file carries only what is
specific to that space, and restating a global rule is a defect (the copy, not the global rule,
drifts and is what the lane follows). Pick a template under `~/.overlord/workspace-templates/` when
one fits the space's type (today `game-development` and `reverse-engineering`), otherwise write the
minimal file naming what the space is, its boundary, and the one claim it will not let a lane round
up. Keep it to what a lane in *this* directory needs and cannot get from the fleet contract.

**`.pi/launch.env`** — written for you, byte-identical to every other space:
`PI_MODE=leader PI_PROFILE=leader PI_MODE_CONFIRM_PROJECT=1`. `PI_MODE_CONFIRM_PROJECT=1` is part
of the line, not an option: without it the project half is dropped and the lane falls back to the
native prompt, losing its role contract. The file records the project default; `pil` decides the
profile from the tab or role and overrides it, so the launch command the CLI runs is what counts.

**`.pi/pi-persist.json`** — `{}` is the honest value when there is nothing space-specific to
inject; an empty object is not a placeholder for forgotten work. Load the `pi-persist-usage` skill
before putting anything real in it.

**`.pi/modes/leader.json` and `.pi/modes/worker.json`** — `schemaVersion: 2`, `key` equal to the
fleet mode key it composes onto, `promptStrategy: "append"`, and **exactly six keys**:
`schemaVersion`, `key`, `label`, `description`, `promptStrategy`, `systemPrompt`. Never
`replace_base` or `replace_final` in a space role delta - those shadow the fleet contract. Both
roles need a rule: it goes in `AGENTS.md`, not in both mode files. One role needs it: that role's
file only.

**Installing a template's list** — read the file, install only the sections matching this space's
type, and record what you installed and what you skipped *with the caveat that made you skip it*.
Naming the template as "installed" without doing it is the exact false success the stub exists to
prevent.

## Verifying, when you did not use the CLI

Three checks, all required. A lane's report is `reported`; only these make it `verified`.

1. **The lane is up.** `herdr agent list` shows the agent in the expected tab with the expected
   name, and the pane footer reads `mode:leader ... profile: leader`. Read the footer from pane
   content; a launch receipt is not the check.
2. **The gate passes.** `bash test/verify-space-scaffold.sh` from the yellowstone checkout prints
   an `ok` line for the new space and exits 0 overall. For that, the space must appear in **both**
   places in that script and `home/<path-relative-to-$HOME>/` must hold the byte-identical mirror.
   A space absent from `SPACES` is not checked, so silence there is not a pass.
3. **The map is updated.** Whatever index lists the fleet's spaces (`~/.overlord/README.md`, the
   space's own record) names the new space and its cwd.

## Teardown

Order it deliberately:

```bash
space-create destroy <name> --dir <path> [--purge-dir]
```

A lane the keeper has put to sleep is resumed with `rez wake <lane>`, not re-created; the keeper
holds the pane, so there is nothing to launch into.

A **worktree-backed** workspace must give its checkout back **before** its tabs are closed:
`herdr worktree remove --workspace <id>` needs the workspace id that closing the tab first
destroys. The CLI checks `herdr worktree list` for the workspace and removes the worktree first,
then closes the workspace. `--purge-dir` removes the directory; without it the directory is left
in place and the run says so.

## The delegation rule - read this even when you did the rest

**A leader does not write a space's files by hand.** It runs `space-create`, then briefs a worker
of its own space with the stubs left over - which files to fill, what content, what "done" is, and
what not to touch - and verifies from artifacts: `space-create check` exiting 0, the gate passing,
the lane up.

This is the rule that makes Overlord stall, so it is stated in the terms it needs: **creating the
workspace is not finishing it.** The stubs and the lane *are* the job. "I am not allowed to write
files" is the beginning of the brief, not a reason to stop and report that setup is blocked. If no
lane exists yet to brief - the normal case for a brand-new space - the leader creates the
directory, runs `space-create`, spawns the worker, and verifies the result; it does not fill the
scaffold itself.

The same rule binds any other leader executing this skill. A worker filling the stubs for its own
leader is not a leader writing files by hand; it is the brief being carried out, and it reports
the artifact paths back.

## Anti-patterns, all observed

- A space created with a research document in it and no `.pi/`, and no leader lane to ask: the
  exact gap this skill closes.
- Files written, gate never run: the space is not in `SPACES`, so nothing checked it.
- Lane launched with a bare `pil`, no `PI_MODE_CONFIRM_PROJECT`: the project half is dropped and
  the lane runs on the native prompt while looking healthy.
- Tab named after the launch: the lane is unnamed, `rooms_who` cannot reach it, and every DM to
  the expected name goes nowhere.
- `bd init` run from the wrong cwd: `.beads/` and `.beads.gate.lock` appear as untracked files and
  the "clean tree after setup" check has to be explained away.
- A `--cwd` that does not exist, typed by hand: no error, and the space is born in `$HOME`.
- A lane declared up from one footer read: on 2026-12-05 that lane was asleep behind its keeper
  9 seconds later.
- A gate list updated in one place: `ok` for every other space, and nothing said about the new one.