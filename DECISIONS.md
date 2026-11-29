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
