---
name: workspace-setup
description: The fleet procedure for creating a fleet space - build the directory and its scaffold, wire the herdr workspace and tab, launch the leader lane, join the shared beads database, and prove it from artifacts. Use when the operator asks for a new fleet space, to scaffold a space, to set up a leader lane for a project, to onboard a repo as a space, or when a space already exists with no `.pi/` and no leader lane.
---

# Workspace setup

The job is not "make a directory". A space is a directory, five scaffold files, a named herdr tab,
a leader lane running under an explicit mode and profile, an optional beads join, and a gate run
that proves all of it. Half of that list produces the failure this skill exists to stop: a
directory with a survey in it, no `.pi/`, and nobody reachable.

## Why this skill lives in fleet-skills

Not Overlord-local, for three reasons:

1. **Any lane may need it.** A leader sets up a space for a project it was handed; a worker may be
   the one told to write the files. Restricting the procedure to Overlord makes it unavailable to
   the lane doing the work.
2. **Loading path.** fleet-skills rows are `kind=repo` in `skills/skills.tsv` and are symlinked into
   `~/.agents/skills`, which is exactly how every skill in the leader profile's allowlist loads. A
   skill nowhere on that path cannot be named by a mode file, and the scaffold gate fails any mode
   file that names a skill outside the lane's profile allowlist.
3. **`~/.overlord/skills/` is Overlord's alone.** A skill there is invisible to a worker lane that
   has to execute the file-writing half of this checklist.

## Order

Work it in this order. Each step is cheap to verify and expensive to redo out of sequence.

1. Target directory and repo.
2. The five scaffold files.
3. herdr workspace and tab, named before the lane starts.
4. The leader lane, explicit launch form.
5. Beads join, when it applies.
6. Verify from artifacts.

**Naming the tab after the lane starts gives an unnamed lane. Writing the files after launching
gives a lane with no contract.** Both are silent: the lane runs and the footer looks fine.

## a. Target directory and repo

- New repo: create the directory, `git init`, make the first commit or an empty initial commit,
  confirm `git status --porcelain` is empty, and record `git rev-parse --short HEAD`.
- Existing repo: **before touching anything** record the branch and HEAD
  (`git rev-parse --abbrev-ref HEAD`, `git rev-parse --short HEAD`) and confirm the tree is clean.
  A scaffold landing must never be mistaken for product work, and a dirty tree means you cannot
  tell afterwards which changes were yours.

Record both facts before and after. The "after" is what step f checks.

## b. The five scaffold files, in this order

These are exactly the files `test/verify-space-scaffold.sh` collects (`scaffold_files()`):
`AGENTS.md`, `.pi/launch.env`, `.pi/pi-persist.json`, `.pi/modes/leader.json`,
`.pi/modes/worker.json`. Anything else in a space - continuations, notes, captures - is state and
is not mirrored and not this skill's business.

**`AGENTS.md`** - space-specific only. Fleet rule `08bbf2ce5`: a space file carries only what is
specific to that space, and restating a global rule is a defect (the copy, not the global rule,
drifts and is what the lane follows). Source, in this order:

1. A workspace template under `home/.overlord/workspace-templates/` when one fits, looked up by the
   space's type - currently `game-development.md` and `reverse-engineering.md`.
2. Otherwise a minimal space `AGENTS.md` naming what the space is, its boundary (what a lane may
   not do here), and the one claim the space will not let a lane round up.

Keep it to what a lane in *this* directory needs and cannot get from the fleet contract.

**`.pi/launch.env`** - the launch line the space's default reflects:

    PI_MODE=leader PI_PROFILE=leader PI_MODE_CONFIRM_PROJECT=1

`PI_MODE_CONFIRM_PROJECT=1` is part of the line, not an option: an unconfirmed project mode blocks
the whole composition and the lane falls back to the native prompt, losing its entire role
contract. Note that this file records the project default; `pil` decides the profile from the tab
or role and overrides it, so the launch command in step d is what actually runs.

**`.pi/pi-persist.json`** - per-request injected context for this space. `{}` is the honest value
when there is nothing space-specific to inject; an empty object is not a placeholder for forgotten
work. Load the `pi-persist-usage` skill before putting anything real in it.

**`.pi/modes/leader.json` and `.pi/modes/worker.json`** - `schemaVersion: 2`, `key` equal to the
fleet mode key it composes onto (`leader` / `worker`), `promptStrategy: "append"`, and **exactly
six keys**: `schemaVersion`, `key`, `label`, `description`, `promptStrategy`, `systemPrompt`.
Never `replace_base` or `replace_final` in a space role delta - those shadow the fleet contract.
Both roles need a rule: it goes in `AGENTS.md`, not in both mode files. One role needs it: that
role's file only.

## c. herdr workspace and tab

Create the workspace, create its tab, and **name the tab before the lane starts**. herdr auto-names
a fresh tab with a bare number, and `pil` refuses such a label - so an unnamed tab yields an
*unnamed* lane, which is the correct failure but not the intended outcome. The tab label is
`<space>-leader`; the lane name is derived from it, slugified (`lane-identity` skill).

## d. Launch the leader lane, explicit form

Verify the returned pane is the new pane and is ready, then:

    herdr pane run <verified-new-pane-id> "env PI_MODE=leader PI_PROFILE=leader PI_MODE_CONFIRM_PROJECT=1 pil"

Never a bare `pil`: in a worktree pane it restores that pane's default profile and can silently
start the lane as something else. Agent shell calls do not source rc files, so the environment must
be on the command line. Then confirm the footer reads `mode:leader ... profile: leader`. A launch
receipt is not the check; the footer is.

## e. Joining the shared beads database

Load the `beads` skill for the topology. Procedure is Overlord operations, section "Joining a space
to the shared database". The load-bearing details:

- Run `bd init` **with the repo as cwd**: `cd <space> && BEADS_DIR=<space>/.beads bd init ...`.
  That is the form where `--stealth` writes `.git/info/exclude`. Invoked via `BEADS_DIR` from
  another cwd it writes nothing and leaves an untracked `.beads/` plus `.beads.gate.lock`.
- Flags: `--database swarm --server-host 127.0.0.1 --server-port 3307 -p swarm --stealth
  --skip-agents --non-interactive --role maintainer`.
- Verify with `bd dolt show` (Database `swarm`, Host `127.0.0.1`, Port `3307`), **not** `bd where`.
- Confirm `git status --porcelain` returns to its previous entry count and `git check-ignore -q
  .beads` exits 0.

**When joining does not apply:** a space that is not a repo, or that has no durable work to track,
is not joined. Say so in the report rather than leaving the question open - an unjoined space with
a `.beads/` on disk is the ambiguous state this line exists to prevent.

## f. Verify, from artifacts

Three checks, all required. A lane's report is `reported`; only these make it `verified`.

1. **The lane is up.** `herdr agent list` shows the agent in the expected tab with the expected
   name, and the pane footer reads `mode:leader ... profile: leader`. Do not trust a receipt.
2. **The gate passes.** `bash test/verify-space-scaffold.sh` from the yellowstone checkout prints
   an `ok` line for the new space and exits 0 overall. For that, the space must be listed in
   **both** places in that script - the bash `SPACES` array and the python `SPACES = [...]` list -
   and `home/<path-relative-to-$HOME>/` must hold the byte-identical mirror. A space absent from
   `SPACES` is not checked, so silence there is not a pass.
3. **The map is updated.** Whatever index lists the fleet's spaces (`~/.overlord/README.md`, the
   space's own record) names the new space and its cwd.

## g. The delegation rule - read this even when you did the rest

**A leader does not write a space's files by hand.** For workspace setup, the leader spawns a
worker of its own space with a precise brief - which files to write, what content, what "done" is,
and what not to touch - and then verifies from artifacts: files present, gate passing, lane up.

This is the rule that makes Overlord stall, so it is stated in the terms it needs: **creating the
workspace is not finishing it.** The files and the lane *are* the job, and they are a worker's
brief. "I am not allowed to write files" is the beginning of the brief, not a reason to stop and
report that setup is blocked. If no lane exists yet to brief - which is the normal case for a
brand-new space - the leader creates the directory and the herdr tab, spawns the worker, and
verifies the result; it does not type the scaffold itself.

The same rule binds any other leader executing this skill. A worker executing this checklist for
its own leader is not a leader writing files by hand; it is the brief being carried out, and it
reports the artifact paths back.

## Anti-patterns, all observed

- A space created with a research document in it and no `.pi/`, and no leader lane to ask: the
  exact gap this skill closes.
- Files written, gate never run: the space is not in `SPACES`, so nothing checked it.
- Lane launched with a bare `pil`, no `PI_MODE_CONFIRM_PROJECT`: the project half is dropped and
  the lane runs on the native prompt while looking healthy.
- Tab named after the launch: the lane is unnamed, `rooms_who` cannot reach it, and every DM to the
  expected name goes nowhere.
- `bd init` run from the wrong cwd: `.beads/` and `.beads.gate.lock` appear as untracked files and
  the "clean tree after setup" check has to be explained away.
