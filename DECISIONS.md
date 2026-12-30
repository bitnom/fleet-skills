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

## 2026-12-08 — a dry run is a plan, not a partial create (swarm-t0h4)

- **Problem:** `space-create --dry-run` documented itself as "plan only; change nothing", but the
  flag was honoured only by the gate-editing steps. `step_directory`, `step_scaffold`,
  `step_workspace`, `step_tab` and `step_launch` still ran, so a cautious operator asking what a
  create would do got a half-built space, a herdr workspace, a renamed tab and a live lane.
  `destroy --dry-run` had the same shape: it closed workspaces, removed the mirror and could
  rmtree the space directory.
- **Change:** one `Space.dry` flag gates every writer. Each mutating step has a read-only planning
  branch that prints the exact paths, resolved template, workspace label/path, tab label and launch
  line it WOULD produce; `completed()` does not persist the state document in a dry run, so the
  ordering guard still works in memory while the state file stays untouched; `report_dry_run()`
  prints the summary and exits 0. `destroy --dry-run` reports "would close/remove" and performs
  none of it. `--dry-run` remains a flag on the whole tool, not a per-step mode.
- **Why this approach:** the plan is produced by the same resolution code the real run uses
  (`template_facts`, `scaffold_content`, `find_workspace`, `find_tab`), so the description cannot
  drift into a second implementation; writes are skipped where they would happen, so each step
  still reports what it planned instead of silently succeeding. Rejected: a snapshot-and-rollback
  wrapper (it would still create the herdr workspace and launch a lane, and a rollback can fail
  halfway), and documenting which steps are read-only (that IS the defect).
- **Tested:** new `DryRunTests` in `test/verify-space-create.py`, wired through the existing
  `gate python3 ./test/verify-space-create.py` line and `test/sets.tsv` row — 5 arms: absent
  target/state directory with zero mutating FakeHerdr calls and a plan naming every layer;
  byte+mtime equality on a dry re-run of an existing space; template refusals still refusing; a
  real run still creating (workspace create, tab rename, pane run; exit 3); destroy dry-run
  closing/removing nothing. The same class fails all 5 arms against the pre-change blob when
  `SPACE_CREATE_CLI` points at it, so the red is measured rather than asserted. Full
  `python3 test/verify-space-create.py` = 56 tests OK; `./test/run.sh gates` green.
- **If reverted:** `--dry-run` again creates the directory and scaffold, creates/renames the herdr
  workspace and tab, launches a lane and writes the state file while telling the operator it
  changed nothing; `destroy --dry-run` again closes a live workspace.

## 2026-12-08 — a workspace template is a DIRECTORY, and the CLI copies it (swarm-fhoe)

- **Problem:** a template was a markdown file that only NAMED what a space needed, and the CLI
  wrote a stub saying "chosen but NOT installed" — honest, but it left every space's config,
  scripts and seed files to be recreated by hand from prose. The operator's directive: a template
  becomes a subdirectory with a `README.md` inside, so a type can carry files, and the CLI copies
  the whole directory.
- **Change:** `workspace-templates/<type>/README.md` (the two existing types moved with `git mv`,
  100% similarity), and `space-create` resolves a template by SHAPE: a directory is copied into
  the space root preserving relative paths, never overwriting an existing differing file; a legacy
  `<type>.md` keeps the old name-and-stub behaviour. `templates_root()` derives from
  `home_base()`, so `$SPACE_CREATE_HOME` bounds the lookup; a template name must be one path
  component and the set's own index (`README`) is refused; `own_paths()` adds the payload to
  `foreign_dirty_entries`, or the second run refuses the first run's output.
- **Why this approach:** copy-what-is-there, not install-what-is-listed — the bytes are verifiable
  and the claim is checkable, while a listed skill is still an agent step. Rejected: making the
  directory shape auto-install the listed skills (a name is not an install, and that is the false
  success the stub existed to prevent); and inferring ownership with a marker file (it would have
  to be injected into template content, corrupting a JSON config), so never-clobber is
  unconditional and a differing file is kept and named.
- **Tested:** `test/verify-space-create.py` 51 cases green (8 new in `TemplateTests`); run against
  the pre-change CLI from `HEAD`, 7 fail — including the directory-copy case — so the arms are red
  for the right reason. The canonical types install their README byte-for-byte from a COPY of the
  repo's set inside a temp home, so no test reads live `~/.overlord`.
  `test/verify-mirror-live.sh` gained the `workspace-templates` population and reports
  `3 shipped/2 live-only` with rc=1 against an uninstalled machine.
- **If reverted:** the two types go back to markdown lists, the CLI back to stubbing the template
  layer, and a template edited here and never installed goes back to being invisible.

## 2026-12-05 — space creation is a program, not 167 lines of prose (swarm-8poi)

- **Problem:** `workspace-setup` was a hand-executed checklist whose own failure modes are all
  silent, and all of them are ORDER failures: the lane name comes from the herdr tab label at
  spawn, so a tab renamed after the launch gives an unnamed lane that runs and looks healthy;
  scaffold files written after the launch give a lane with no contract; `herdr workspace create
  --cwd <absent>` neither creates the directory nor errors and the pane falls back to `$HOME`
  (measured 2026-12-05: `--cwd /tmp/sc-nonexistent-154198` → root pane `cwd: /home/bitnom`, the
  directory still absent); `bd init` from the wrong cwd writes nothing and leaves an untracked
  `.beads/`. The gate carries the space list twice (bash `SPACES` array and python `SPACES`
  list) and updating one is the documented way the step half-works — silently, in both
  directions.
- **Change:** `space-create`, a single stdlib-only python3 CLI living in the skill directory
  (the `ticky` pattern: install to `~/.local/bin`, no subrepo), with `create`/`repair`/`check`/
  `status`/`destroy`. Ten ordered steps, each reading its own precondition from live state:
  directory created and git-initialised before herdr is asked for a pane; the pane's cwd read
  from its PROCESS not the workspace record, with the stray workspace closed on a mismatch; the
  tab renamed and the live label re-read before any launch; the launch then re-reading the label
  again and verifying the footer from PANE CONTENT plus the lane resolved by name; both gate
  lists written or neither, refusing to write when the rewrite would leave them disagreeing;
  the gate's `ok` line for this space required, because a space absent from the lists is not
  checked. Idempotent: an existing workspace, tab, live lane, beads join and filled file are all
  reused, and a foreign-dirty tree is refused while the tool's own five untracked files are not
  (so a repair is not blocked by the first run). Judgement is stubbed with a `TODO(space-create)`
  marker and the run exits 3, naming two kinds of stub: the space's own AGENTS.md/mode tailoring,
  and template installation — which the CLI names and never claims, because
  `workspace-templates/*.md` are LISTS and installing them is a separate agent step.
- **Why this approach:** the ordering had to be enforced by code, not by a comment asking a
  reader to be careful — every failure above produces a healthy-looking lane, so a checklist
  cannot catch them and a reviewer cannot see them. Rejected: a bash script (the JSON parsing,
  the state file and the two-list gate editing are all string surgery that bash makes
  error-prone, and the repo's own gates are moving to python); a wrapper that shells out to the
  prose steps (it would have to trust the same order); automating template installation (that is
  the false success the stub exists to prevent); and putting the state inside the space (a fresh
  clone would inherit a lie, and `.pi/` is mirrored — it lives in
  `~/.local/state/space-create/`).
- **Tested:** `test/verify-space-create.py` (new, wired into `test/run.sh gates`), 34 cases, all
  hermetic — a `FakeHerdr` subclass under the real client, temp dirs, and a COPY of the gate
  script whose real sha is asserted unchanged. It covers the four required properties (tab named
  before launch with the ordering guard isolated from the live re-read; re-run repairs and never
  clobbers a filled file; dirty tree refused; stub scan exits 3 then 0), the two addendum traps
  (absent directory created and git-initialised; `$HOME` fallback refused with the workspace
  closed again), both gate lists plus half-updated-gate repair, destroy removing a worktree before
  closing the workspace, and positive controls (invalid name, a rename herdr did not apply, a
  footer that never appears, a non-shell foreground, a gate that exits 0 without naming the
  space). Twelve mutations of the CLI — one guard deleted at a time — were each measured to turn
  a named case red; the first pass left four surviving mutations, which were test gaps and were
  closed. The live end-to-end run on a throwaway space is recorded on the bead.
- **Found while running it end to end, and fixed in the same change:** (i) `os.replace` in the
  atomic write swapped the inode and left `test/verify-space-scaffold.sh` at `mode 100644`, i.e.
  registering a space quietly un-executabled a script the gates run directly — the rewrite now
  carries the original mode over, pinned by a case that asserts `+x` survives. (ii) A footer read
  is a point-in-time fact: on 2026-12-05 a live throwaway's leader read `mode:leader ... profile:
  leader` and 9s later the pane was held by `rez keeper` with the lane `state=sleeping, reason
  "idle 3600s (default)"` — idleness measured from a session file a just-started lane had not
  written. The launch now re-reads the footer after `--stability-seconds` (default 15, chosen to
  cover that measured 9s) and fails when it has gone, naming the keeper and `rez wake <lane>`;
  and a pane held by the lane's OWN keeper is read as "asleep", not as a foreign command, so a
  repair never types a second launch into the keeper. (iii) A re-run that omitted `--template`
  defaulted to `none` and regenerated `AGENTS.md` around a different template, silently
  downgrading the recorded choice; omitting the flag now keeps it.
- **If reverted:** space creation returns to prose whose failure mode is a lane that looks
  healthy, and the `$HOME`-fallback class comes back with no error anywhere.

## 2026-12-04 — the scheduling pair: agent-cron (lane prompt) and script-timer (plain timer)

- **Problem:** `agents-cron` ran every task as an isolated `pi --print`: a bare pi with no
  worker mode and no profile, i.e. native mode (the swarm-4d6q/swarm-vcr9 failure class). The
  measured cost was no situational awareness, silent failure (`subrouter-flash-daily-refresh`
  errored twice unnoticed while carrying a stale banned-rule prompt) and no steward owning the
  outcome in context. The only scheduling skill documented that mechanism.
- **Change:** the skill is replaced by a PAIR, and both state the same choice in the same
  words — steward judgement -> agent-cron; deterministic -> script-timer; a headless agent
  session is not an option. `agent-cron` documents `lane-cron add` (one generated
  `lane-cron-<name>.{service,timer}` pair per task, enabled through systemctl), the guards and
  their costs (a working lane queues; on a GOAL lane that queue PAUSES THE GOAL), one catch-up
  for missed slots, hibernation via `rez wake`, the two-layer dedupe, the `runs.jsonl`
  history, and the prompt-writing rules (short; name the worker to spawn; say what to report
  and to whom; carry a dedupe guard; include an exit clause). `script-timer` documents
  `fleet-task add` — a plain systemd timer running the script directly — and its three
  required answers: where output goes, how a non-zero exit becomes visible, and how a human or
  agent learns it has been failing. `prompt-watch` is named as the exemplar of the
  deterministic class and explicitly must NOT be moved onto a prompt.
- **Why this approach:** the old skill's advice ("always pass --model, --thinking, --tools")
  was the workaround for a bare session; the pair removes the bare session instead. Splitting
  the skill follows the measured rule that a scheduler is chosen by whether judgement is
  needed, and one generalized skill would have taught "use a prompt" for five-minute scripts,
  which is strictly worse than the timer that already exists. The old skill is deleted rather
  than kept beside the new ones: two answers to "how do I schedule this" is how the wrong one
  survives.
- **Tested:** `test/verify-lane-cron.py` (new, wired into `test/run.sh gates`), 25 tests: the
  guards (blocked / draft / withheld / working-queues / dedupe / missed-slot / hibernation /
  wake failure / one-shot / history / status / prompt drift / missing prompt file), the unit
  pair's generated contents, the composed-prompt envelope, and the deterministic half's
  failure path — each guard ALSO run against a mutated copy of the tool with that guard removed
  and required to fail. Mutation text is asserted to apply, so moving a guard cannot silently
  turn the proof into a no-op.
- **If reverted:** the fleet returns to a scheduling skill that documents native-mode headless
  runs, the migration lane loses the decision the operator asked it to inherit, and the
  deterministic class loses its failure-visibility contract — the exact silence this bead was
  filed for.
- **CORRECTION 2026-12-04 (leader, same day):** the first landing of this entry deleted
  `agents-cron/SKILL.md` from the tree and removed `~/.agents/skills/agents-cron` live. That
  was wrong on sequencing, not on shape: agents-cron still runs real tasks (prompt-watch every
  5 minutes, `herdr-pi-update-check` daily), and removing the documentation of a running
  mechanism before the replacement is verified is the "removal before verified migration"
  failure swarm-wyln exists to prevent. Removal is item 4 and is gated on item 3. The file is
  restored byte-identical (`48139523ef0f…`, 5036 B); the live symlink is the leader's. The
  new pair stands beside it. What still holds from the paragraph above is that ONE answer should
  reach a lane at a time — so the old skill is kept with its status written down (this entry,
  and the README note) rather than left to compete silently.

## 2026-12-04 — agents-cron removed: every task migrated or retired first (swarm-wyln items 3-4)

- **Problem:** the replacement pair (items 1-2) had landed, but `agents-cron` was still the only
  thing actually scheduling, so both mechanisms ran at once. `~/.agents/cron/tasks.json` held four
  tasks, every one an isolated `pi --print`: two live (`prompt-watch` every 5 minutes,
  `herdr-pi-update-check` daily) and two dead FT-35 one-offs from 2026-11-23. The skill said the
  old mechanism was retained until migration; nothing recorded what had actually been migrated.
- **Change — the disposition of every task in the registry, with the evidence it fired:**

  | task | disposition | mechanism / owner | first-fire evidence |
  |---|---|---|---|
  | `prompt-watch` (every 5 min) | **migrated to fleet-task** | `fleet-task-prompt-watch.timer`, `OnUnitActiveSec=300s`, owner lane `overlord`, runs `/home/bitnom/.overlord/tools/prompt-watch.py tick` and nothing else | fired 17:47:05, 17:52:10, 17:57:11 local on the migration day; run records `20261204T224705Z`, `225210Z`, `225711Z` written by the tool; `fleet-task status` green |
  | `herdr-pi-update-check` (daily 08:00) | **migrated to lane-cron** | `lc-5a6bba2f`, lane `yellowstone-leader`, `OnCalendar=*-*-* 08:00:00`, prompt file `~/Documents/Fleet/prompts/herdr-pi-update-check.md` | `lane-cron runs` = `delivered`, journal "status was done", and the lane went `done` -> `working` on the delivered prompt |
  | subrouter provider refresh | **migrated elsewhere — do not recreate** | the Overlord's own `overlord-provider-refresh.{service,timer}` -> `provider-refresh-wake.sh` -> `prompt-deliver.sh`, 6-hourly into lane `overlord` (swarm-n6d1) | already live and firing on the migration day |
  | `ft35-release-watch` (one-shot 2026-11-23T17:00Z) | **retired** — ran once, errored, the slot is in the past and FT-35 publication is long settled; there is no recurring work in it | — | n/a (record kept in `tasks.json` with `retiredReason`) |
  | `ft35-pin-install-audit` (one-shot 17:30Z same day) | **retired** — the same FT-35 audit, superseded by the daily update check above | — | n/a |

  `subrouter-flash-daily-refresh` — named in the bead as the banned-rule prompt — was already
  absent from the registry, so there was nothing to migrate and nothing to rot. The registry file
  is kept at `~/.agents/cron/tasks.json` with every row disabled and carrying
  `migratedTo`/`retiredReason`; a byte copy of the pre-migration file is at
  `~/.agents/cron/tasks.json.pre-wyln-migration-20261204T224529Z.bak` (sha256 `893aa1d3…`).

- **Removal order** (only after both migrations were observed firing): stop and disable
  `agents-cron.timer` -> delete `agents-cron.{service,timer}` and the `rez-prep.conf` drop-in ->
  `daemon-reload` -> remove the live `~/.agents/skills/agents-cron` symlink -> remove the package
  and its version pin from `~/.pi/agent/settings.json` and the tree copy -> remove the skill row
  from the `leader` profile -> delete the skill directory and the tree drop-in -> add the four
  destinations to `test/retired-paths.txt`. Units are deleted after disabling and never left
  enabled against a removed script.
- **Why this approach:** the mechanism is chosen per task, not per registry. `prompt-watch` is
  deterministic and stays a timer — waking an agent every five minutes to run a script is strictly
  worse. The update check needs judgement, but its old owner space (self-improvement) has no live
  lane; `yellowstone-leader` already owns pi/herdr version skew across the swarm, so the schedule
  moved there, with the prompt rewritten for that rule (the leader reviews and briefs a worker; it
  does not apply the change itself). Its per-task model pin (`subrouter-gpt/gpt-6.1-sol`) was
  dropped deliberately: a lane prompt runs in the lane's own model and profile, which is the
  point. The retired one-offs keep their history in the registry instead of vanishing.
- **The exit-code defect this migration exposed.** `prompt-watch` returns non-zero as its NORMAL
  state: `1` meant BOTH "an action failed" and "a backlog remains and will be retried" until
  2026-12-04. Wired straight to `OnFailure`, the backlog case alerts every five minutes forever;
  mapped to success, the failure case is silenced — and the first migrated fire had 23 actions
  marked not-ok (16 deferred refusals, 7 genuine failures). The Overlord split it at the source (new `4` = outstanding work, nothing failed;
  `1` = at least one action failed) and the unit maps `case $rc in 3|4) exit 0;; *) exit $rc;;`.
  Both directions were measured on copies of live state, not inferred: backlog-only tick -> `4` ->
  unit 0 with no alert; forced failing action -> `1` -> unit `Result=exit-code ExecMainStatus=1`;
  and the whole `OnFailure` -> record -> guarded-delivery chain was observed with a throwaway task
  whose alert actually arrived in the lane that owned it. `script-timer`'s checklist gained the
  rule so the next install does not repeat it. **Coupling to keep in view:** the exit-4 split and
  the deferred-refusal exclusion are live in `~/.overlord/tools/prompt-watch.py`; at the time of
  writing the exit-4 hunk was committed at HEAD `018d8e110` and the deferred exclusion was still
  the Overlord's uncommitted change. Neither is in this branch. A fresh install of this unit
  against a tree-built tool that lacks only the exit-4 hunk would silence real action failures, and
  one that lacks only the deferred exclusion would count 16 correct refusals as failures and
  over-alert — the direction depends on which hunk is missing, so land the two together.
- **Alert cadence, and why the unit will not shout every five minutes.** A live record in the
  migration window carried 23 actions marked not-ok, 16 of them deferred refusals (15 lanes asleep
  under `rez`, 1 working) and 7 genuine failures — six of which are the FT-40 "delivered but the
  session does not agree" class that needs the durable-write path opened, one a `wake_reapprove`
  timeout. Mapping those to `OnFailure` unchanged alerts the owning lane every five minutes for days
  while nothing about the condition changes, which is how an alert becomes noise. The unit's
  wrapper (`home/.overlord/tools/prompt-watch-timer.sh`, installed byte-identical) therefore
  rate-limits ONLY `1`, and it rate-limits on a **signature, not a clock**: the sorted set of
  actions that are `ok=false` AND `deferred=false`, as `lane|action|reason-prefix`, read from the
  tool's own record. An identical set inside the hour stays quiet; a set that changed in EITHER
  direction alerts immediately (the measured set went 7 -> 9 members in five minutes, so an
  hour-long silence on a new failure would be real); `2`, `124`, `127` and any unexpected code
  still fail and alert on every run. Nine directions measured with a stub tool and fixture
  records: identical -> 0, gains -> 1, loses -> 1, enlarged repeated -> 0, 4 -> 0, 3 -> 0,
  2 -> 2, 124 -> 124, window elapsed with the same set -> 1. One trap the live fire caught: dash
  ABORTS the whole shell with status 2 on a bad arithmetic operand, so a single stray byte in the
  stamp file turned a suppression into a unit failure (`Illegal number: /usr/bin/zsh`). The script
  now validates the stamp and treats anything non-numeric as "no previous alert" rather than
  trusting it; the write that produced that byte was not reproduced and is treated as a transition
  artifact (the old inline wrapper was swapped while a run was in flight).
- **Signature rules, after three rounds of measurement.** The comparison is against the UNION of
  `lane|action` pairs ever seen failing inside the window, not against the previous snapshot: a
  per-run set cannot express "standing" when a lane crosses `deferred<->failed` as it sleeps, wakes
  or takes a turn — measured by the Overlord as 9,6,7,9,7,7,5,8 in eight consecutive runs with no
  trend, and every one of the eight members of the newest set had already failed inside the same
  hour. So: a pair never seen in this window alerts at once (and the line names it); a known pair
  returning after being deferred, or a member dropping out, stays quiet; the union resets when the
  window closes, giving one heartbeat alert on purpose, so a failure that disappears and returns a
  month later cannot be silent forever. Members carry the record's `action` field, not `kind` — the
  record has no `kind`, and a lane alone cannot tell a `reapprove` from a `wake_reapprove`. An
  `exit 1` with no failed action in the record is an UNEXPLAINED mechanism failure: alert every run
  and store nothing. A record is read only when `phase="done"`, because plan and act are written
  into the same file and a mid-run read reports `actions=0`. Measured after the change: fresh window
  -> 1, identical -> 0, drop -> 0, RETURN of a dropped pair -> 0 (the case the snapshot rule got
  wrong), churn 3->2->3->3 -> one alert for the genuinely new pair then quiet, new pair -> 1 naming
  it, same lane new action type -> 1, window elapsed -> 1 heartbeat with the union reset, old pair
  after the reset -> 1, deferred-only -> 1 every run storing nothing, rc 4/3 -> 0, rc 2 -> 2,
  rc 124 -> 124, unreadable stamp not fatal. The heartbeat's "oldest in window" age saturates at
  the window by construction, and the line says so ("first seen 49m ago (saturates at the 60m
  window)"): it answers "is anything still failing, and how recently did it first appear in this
  window", not "how long has this been broken". A true duration would need a persistent first-seen
  stamp per pair — exactly the stored state the rolling window removed — and presence, not duration,
  is the heartbeat's job.
- **Also corrected while using the pair:** `script-timer` told the reader to run
  `prompt-watch.py run` — the subcommand is `tick`, so a verbatim install would have failed every
  five minutes; and `--print` was described as writing nothing, while it does write the task
  record (`~/.local/state/fleet-tasks/<name>/task.json`), so a following `add` needs `--replace`.
  Both are doc fixes in the skill; the `--print` side effect is left in the tool and recorded here
  as a follow-up rather than changed in this bead.
- **Tested:** `prompt-watch`: three live fires plus the direction proofs above; 
  `herdr-pi-update-check`: `lane-cron fire --dry-run`, then a real `systemctl --user start` of the
  unit, with delivery observed in the lane; `lane-cron status` and `fleet-task status` both green
  afterwards; `bash test/run.sh gates` on the branch.
- **If reverted:** restoring the units would enable a scheduler whose dispatcher has been removed
  (units pointing at a missing script — the silent nightly failure this bead exists to prevent),
  and restoring `agents-cron` wholesale would put two mechanisms on the same tasks again. Keeping
  the pair but dropping the exit-code mapping returns either the five-minute alert storm or the
  silence; dropping `test/retired-paths.txt` lets a mirror relink a skill directory that no longer
  exists.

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


## 2026-12-13 — new `delegation` skill: the delegation procedure in one place (swarm-8fiiq)

- **Problem:** there was no delegation skill. The spawn procedure lived inline in the global leader mode, the executor-claim and brief-readback rules lived in beads/rooms/prompt-watch surfaces, and the non-git tab exception was loose and unrecorded.
- **Change:** new skill at `src/skills/fleet-skills/delegation/SKILL.md` (house frontmatter): load before any delegation; tree created through herdr before the lane exists (`spawn-lane --role worker` default, JJ via `worktree-lane`); explicit role/profile launch; brief read back from the lane's own session; executor self-claims (`BEADS_ACTOR=<lane> bd update <id> --claim`) and heartbeats, leader lands and closes; the one narrow parent-tab exception with recorded justification. Manifest row in `skills/skills.tsv`, README row, one pointer line in the herdr skill's exception section, and a `delegation` entry in the leader profile's skills list is a live-install step for the leader (profile files are live-only).
- **Why this approach:** the modes carry the mandatory-load pointer; the skill carries the detail, so neither surface duplicates the other. Rejected: expanding the mode text further (25 KB already; a second copy to reconcile).
- **Tested:** `test/verify-delegation-guard.py` A-skill arm (frontmatter + procedure needles, mutation-proved) green in the worktree; `test/verify-worktree-lane-instruction.sh` still green. Symlink into `~/.agents/skills/` and the profile entry are leader live-install steps, not done from the worktree.
- **If reverted:** delegation procedure scatters back into mode prose, and the leader-mode pointer dangles at a missing skill (the guard fails, naming it).
## 2026-12-13 — space-create writes mode prompts to sibling .md files (swarm-dx0st MODEMD-20261213)

- **Problem:** `space-create` generated `.pi/modes/{leader,worker}.json` with the stub prompt inline (`systemPrompt`, six keys). The fleet decision (2026-12-12) is that JSON must not carry `systemPrompt`; prompts live in the sibling `.md` pi-modes reads. A generator still writing inline would seed every new space in the old shape.
- **Change:** `mode_json` now writes the five-key JSON (`schemaVersion`, `key`, `label`, `description`, `promptStrategy`); the stub prompt is emitted as `.pi/modes/{leader,worker}.md` by `scaffold_content`, and both `.md` files joined `SCAFFOLD_FILES` (the stub scanner, mirror actions and report cover them, so an unfilled `.md` stub still blocks). `MODE_KEYS` is the five-key tuple; the stub text itself now names the five-key shape. Existing spaces are untouched — only new scaffolds change shape.
- **Why:** one storage rule everywhere; the loader reads the sibling, so generated spaces load with no migration step. Rejected: writing both shapes (the loader refuses a prompt in both places).
- **Tested:** `test/verify-space-create.py` 56 tests OK after updating its mode-shape assertions (five keys, no `systemPrompt` key, stub marker in the `.md`).
- **If reverted:** new spaces again seed inline prompts; pi-modes still loads them (legacy inline is valid), but the fleet-wide no-inline rule is broken at the source. Note: this change rides the fleet-skills subrepo — it needs the usual push-master/pull-pin sequence to publish.

## 2026-12-14 — design-closure successor + worker self-arm (swarm-9g52c SUCCESSORARM-20261214)

- **Problem:** swarm-xx8nz closed design-only with its implementation tranche named only as a prose seam in a comment — no successor bead id existed at close (successor swarm-6hwdt was created ~51 min later by the operator). "Follow-up lives in prose" survived by luck, not mechanism. The deployment close rules (home/AGENTS.md, beads steps 4/5, tomvisible fixture) say nothing about successor creation at design-only closure, and nothing obliges a followup-discovering worker to create the followup bead before reporting DONE.
- **Change:** R1 design-only/verify-only closure creates its successor bead before closing and cites the successor id (close comment + reason, resolving via `bd show` before the close lands); a prose seam is not a successor; blocked successors are created and deferred with the trigger named; genuine no-successor needs an explicit no-successor statement with why. R2 worker self-arm: discovering worker creates the followup bead itself before its DONE report (labeled, Deployment line, assignee = deploy-owning leader), cites the id, still never closes the parent or installs/pushes beyond brief. R3 leader close gate resolves the successor id at the object before closing; close reason cites successor id OR deployed+live-verified evidence OR explicit no-successor why. Encoded on home/AGENTS.md deployment bullet, beads skill steps 4/5, delegation worker-report step; pinned by test/verify-successor-selfarm.py (G1/G2 guidance arms + C1-C6 discrimination matrix + degenerate checkers).
- **Why this approach:** the three always-loaded guidance surfaces the leader/worker already read at close/report time — the same placement precedent as the tomvisible guard. Rejected: prose-only seam (the xx8nz failure itself); leader-only creation (the discovering worker holds the context and the leader may never re-derive it — hence self-arm, with the leader gate as backstop); a new checker tool on the close path (a wire the shim's classified-verb seam does not have, and a second mechanism to keep honest — the fixture's stub model proves the rule discriminates without claiming a production checker exists).
- **Tested:** fixture RED first on trunk texts (6 labelled G1/G2 failures; run before any guidance edit, then GREEN rc=0 after: 15 ok arms incl. C1-C6 + both degenerate checkers caught). Neighbours verify-tomvisible-closure-guard.py, verify-delegation-guard.py, verify-local-exclusion-preflight.py green; `bash -n test/run.sh` clean. Global leader/worker mode close/report sentences + parity re-pin are leader-owned landing steps, not in this change.
- **If reverted:** design-only closures again leave follow-ups as comment prose with no id at the object; the next xx8nz survives only if someone remembers to chase the seam, and the fixture (de-wired with it) no longer fails when the guidance drops the rule.

## 2026-12-30 — the staffing bundle names the serving canary (swarm-ljhke)

- **Problem:** swarm-hms8l made the serving canary a REQUIRED element of the staffing bundle, so a bundle built from this skill's element list is now refused with "the bundle names no serving canary". This skill is the document a leader reads BEFORE building a bundle, so leaving it stale costs a round trip on every kick-off. The element exists because the Dec 29, 2026 13:23-19:23 EST audit (P12) found a lane staffed onto a route that answered HTTP 503 on every prompt, and a route that TIMED OUT on inference while its health endpoint read 200 — a health 200 is not a serving route.
- **Change:** the bundle section names the serving canary among the elements the bundle carries, and a new "The serving canary" section states what the block holds (the `chronicle` the result is recorded in, and the `queue.command` argv list with `{retry_at}` and `{route}` substituted), the five verdict classes (`serving`, `unavailable`, `timeout`, `error`, `unmeasurable`, with `unmeasurable` never read as `serving`), what happens to a route that is not serving (queued with a stretched successor, the launch refused before anything is created, the result written to the chronicle), the cross-check of a named route against the route the launch will use, and that a dry run reports the refusal and queues nothing.
- **Why this approach:** the guidance and the tool have to say the same thing, because the preflight refuses an incomplete bundle and the operator reads the refusal against this skill. Naming the element here is what makes the refusal actionable on the first try rather than the second.
- **Tested:** `python3 test/verify-launch-shape-preflight.py` is green against the changed skill - the eight launch-shape arms and their mutation arms all discriminate. `bash test/verify-subrepo-roundtrip.sh` reports 21/21 subrepos reproducing from a fresh clone with every pull a no-op, and `src/skills/fleet-skills` reads `master 5d0de86b`, the published upstream commit.
- **If reverted:** the skill names an element list the preflight no longer accepts, so every kick-off built from it is refused until someone reads the refusal and adds the block by hand — the guidance and the tool disagree, which is the state this entry closes.

## 2026-12-30 — the launch-shape preflight has a ninth answer: the provider route must be serving (swarm-g6170)

- **Problem:** the serving canary is enforced by the spawn path (swarm-hms8l) and the bundle section of this skill names the element (swarm-ljhke), but the launch-shape preflight was still the EIGHT checks it had always been — and the launch-shape record is the BRIEF's view of a kick-off, the eight answers a leader writes into the brief. So the canary was enforced by the tool and absent from the brief: the leader's own checklist did not ask the question the gate now refuses on. The Dec 29, 2026 audit (P12) found the gap because nobody checked BEFORE staffing, and the brief is where a check becomes a habit.
- **Change:** the brief step now asks nine checks and the record carries a ninth key, `provider route serving`: the route the lane will run on is checked before the spawn (the serving canary, which sends a real inference request, because a health endpoint reading 200 is not a serving route), and a route that is not serving is not staffed into — the work is queued with a stretched successor instead. The fleet core (`home/AGENTS.md`, which installs to the operator's `$HOME/AGENTS.md`) carries the ninth check beside the other eight, and the control `test/verify-launch-shape-preflight.py` prices it: a needle group, a value rule that requires a POSITIVE serving verdict and a way of checking it, a record line, and a seam arm for the negated answer ("the provider route was not serving").
- **Why this approach:** the guidance and the tool have to ask the same question, because the gate refuses a launch the brief promised nothing about. The negation rule matters here: "the route is not serving" is the failure the check exists to catch, so an answer that says so is the absence of an answer, not one.
- **Tested:** `python3 test/verify-launch-shape-preflight.py` is green against the changed surfaces, and the mutation arms now cover the ninth check on both the core and the skill. Against the PRE-change core and skill (the `LAUNCHSHAPE_CORE`/`LAUNCHSHAPE_SKILL` overrides) the same control FAILS and names the missing ninth check, so the new arm is not vacuous. `bash test/verify-subrepo-roundtrip.sh` reports 21/21 subrepos reproducing with every pull a no-op.
- **If reverted:** the brief goes back to eight answers while the gate refuses a ninth, so every kick-off brief is short one line the gate needs and the leader discovers the difference at the refusal rather than in the checklist.

## 2026-12-30 — the bundle section shows the STANDARD queue command (swarm-7u0pp)

- **Problem:** swarm-nmrdo landed the shared stretched-successor re-arm, so a bundle's `queue.command` should NAME that tool rather than carry a hand-written lane-cron invocation — but this section described the block without showing the command, and the preflight's template showed a placeholder. A placeholder is exactly how a bundle ends up re-queueing the work nowhere: the command runs, exits 0 or fails, and the gate's refusal says "the queue command exited 1" without saying which successor was never re-armed.
- **Change:** the section now shows the standard command — `kickoff-queue.py --cron-id <this bundle's successor.cron_id> --at {retry_at}` — and says what it does (finds the successor, refuses one it cannot find by naming it, re-arms it as a one shot at the stretched time, keeping the successor's id, name, lane and prompt). It also says what the preflight now refuses: a queue command whose `--cron-id` is not this bundle's own successor, because re-arming somebody else's follow-up leaves this bead's work queued nowhere.
- **Why this approach:** the guidance a leader reads before building a bundle should carry the command that works, not a shape to imitate. The preflight's refusal is the enforcement, and it can only enforce a standard form if the guidance shows one.
- **Tested:** `python3 home/.overlord/test/test-kickoff-preflight.py` reports 51 checks, 0 failures, with three new arms: the template's queue command IS the shared re-arm tool, it names the template's own successor, and a bundle whose queue command re-arms ANOTHER successor is REFUSED with both ids named. `bash test/verify-subrepo-roundtrip.sh` reports 21/21 subrepos reproducing with every pull a no-op.
- **If reverted:** the guidance shows a placeholder again and a bundle that copies it re-queues the work nowhere, which is the shape this change closes.
