# Decisions — fleet-skills

Why each change to this component was made. Read this before changing the component;
append an entry after landing a change. A few lines per entry, not an essay.

## Template

- **Date:** YYYY-MM-DD
- **Problem:** what was wrong or what was needed
- **Change:** what was done
- **Why this approach:** why this way, and what was rejected
- **Tested:** what it was tested against, and what happened
- **If reverted:** what breaks

## Entries

## 2026-11-29 — herdr skill: worktree is the default spawn, `herdr tab create` the exception

- **Problem:** `## Start and coordinate an agent` presented `herdr tab create` first and
  described it as launching the pane and the agent, while the real worktree procedure sat
  ~100 lines later under `## Worktree lanes`. The conditional "do not create a workspace or
  worktree unless the brief authorizes it" made the correct path read as gated. A leader
  loaded the skill, read the first spawn procedure it found, and used tab create.
- **Change:** the spawn procedure now opens with `### Spawn a code-changing worker in a
  worktree — the default` (`herdr worktree create` first, link to `## Worktree lanes`,
  creation explicitly not gated on a brief), followed by a clearly marked `### EXCEPTION —
  herdr tab create only where a worktree cannot be used` that states the cost: no branch,
  no isolated tree, edits land in a checkout other lanes share.
- **Why this approach:** the file's shape is what a leader follows, so the default has to be
  the first procedure it reads; a warning attached to a tab-create-first procedure is what
  got skipped in practice. Rejected: keeping tab create first with a "prefer worktrees"
  note, and moving `## Worktree lanes` wholesale (it would duplicate the ID/topology notes
  the tab path still needs).
- **Tested:** read back at the new heading; `python3 test/verify-escalation-augmentation.py`
  and `test/verify-space-scaffold.sh` in the yellowstone tree (the one-line pointer added to
  `.pi/modes/leader.json` there is pinned by a new SITES entry in the former).
- **If reverted:** the skill again reads tab-create-first for spawns, and a leader again puts
  a code-changing worker in a shared checkout with no branch of its own.

## 2026-11-29 — herdr skill: monitor the lane you delegated to, never a blocking `agent wait`

- **Problem:** leaders stopped arming a monitor on the worker lane they delegated to, so a lane
  that finished — or stopped at a prompt instead of finishing — sat unnoticed until the leader
  happened to look. The mechanism existed (the `monitor` tool wraps blocking `herdr agent wait`)
  but no skill documented the delegation procedure: the skill named `agent wait` only for
  `--until blocked`, and the procedure lived in a verification note.
- **Change:** new `### Monitor the lane you delegated to — never block on herdr agent wait`
  subsection before `## Worktree lanes`: the blocking primitive, the exact wrapper call
  `monitor({ command: "herdr agent wait <lane>", description: "<lane> settled", persistent: true })`,
  the settled states that fire it (`idle`, `done`, `blocked`), the distinction from
  `agent prompt --wait` / `agent wait --until blocked`, and the note that a `blocked`
  notification is the lane's state, never the monitoring lane hanging.
- **Why this approach:** the skill already owns the `agent wait` semantics, so the procedure sits
  beside them while the global leader mode carries the one-line trigger. Rejected: a new skill for
  one call shape (one more file a leader must know to load), and putting the whole procedure in the
  mode file (a trigger, not a reference).
- **Tested:** armed the prescribed call from a lane session against a throwaway worker lane that was
  `working`; it returned in 9 ms, a second tool call ran immediately while it was armed, and the
  notification arrived when the lane settled to `done` ~93 s later. `bash test/run.sh gates`
  unchanged at 20/22 with the two known pre-existing failures.
- **If reverted:** the skill again documents only the blocking wait, and a leader has to infer the
  wrapper — the exact inference that failed.

## 2026-12-03 — herdr skill: one worker-creation flow for git worktrees and jj workspaces (swarm-1lq)

- **Problem:** two creation procedures, kept in agreement by hand. The herdr skill carried only
  `herdr worktree create`; the jj half lived in `docs/fleet-model/jj-workspace-rules.md`, which no
  other file referenced (measured: no referrer outside itself). Choosing wrong is silent: a
  `git worktree add` inside a colocated jj repo exits 0, `git worktree list` shows the tree, and
  `jj workspace list` never learns of it (`jj st` there: "There is no jj repo in \".\""). A leader
  who read only the skill did exactly that whenever a project turned out to be jj-backed.
- **Change:** one entry point, `worktree-lane` beside this skill, with every backend difference in
  `worktree-backends.json`: marker, detect probe, create/locate/surface/remove argv, flag mappings
  (`--branch` → git `--branch` / jj `-b`; `--base` → git `--base` / jj `--at`) and response
  pointers. The spawn argv is declared once at the top level and both plans render it
  byte-identically. Detection is marker-first with jj ordered ahead of git (colocated repos match
  both probes), and disagrees-with-the-marker is a refusal, not a fallback. The skill gained a
  subsection naming the command; the jj rules doc gained a pointer to where the two meet. Nothing
  was removed: the explicit `herdr worktree create` recipe and `jw` semantics remain written out.
- **Why this approach:** the creators cannot be merged — herdr's Rust worktree path is git-only
  (0 jj mentions; `git worktree add` at `src/apps/herdr/src/worktree.rs:239`) and jj-waltz owns
  `jw add`/`jw remove` because two creators race. Adding `--vcs jj` to herdr core would put a
  second creator beside the plugin's, which `jj-workspace-rules.md` forbids; a second bash copy of
  each procedure is the drift being fixed. Rejected: a per-repo config switch (markers are already
  authoritative), and making jj the default for any repo with jj installed (FT-33).
- **Tested:** `test/verify-worktree-backends.sh` (new, wired into `test/run.sh gates`) — hermetic
  shims for herdr/jw/jj, real git fixtures: git plan vs jj plan, identical spawn argv, refusal for
  `.jj` with jj unreachable, refusal for `--backend git` inside `.jj`, per-backend removal, and the
  executed create→locate→surface→spawn order. It fails before this change (no entry point) and
  passes after. Existing `test/verify-worktree-lane-instruction.sh` still passes.
- **If reverted:** the jj path again has no discoverable entry point from the skill, and a leader
  in a jj project again creates a git worktree that jj cannot see, with nothing reported.
