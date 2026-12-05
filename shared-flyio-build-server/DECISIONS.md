# Decisions — src/skills/fleet-skills/shared-flyio-build-server

This skill had no `DECISIONS.md` before 2026-12-04: the box-side tools here
(`builder-idle.sh`, `builder-state.sh`, `provision-debian.sh`) were reasoned about in
`SKILL.md` prose and in the bead that produced them, and the host-side supervisor
lived in the starla tree where nothing in this repo could see it. Entries start here.

## 2026-12-04 — a reachable box that proves nothing is an escalation (swarm-vhi)

**Problem.** `build-server-supervise.sh` stopped on `idle`, `wedged`,
`ssh-unusable` and `no-usable-verdict`, and on nothing else. A box that stayed
*reachable* and answered `cpu-active` matched none of them, because reachability
was being read as evidence that the box was in use. Measured on the real box
2026-11-02: `cpu-active` at load 0.06, no compiler, no lease, for about a month of
billing, because the CPU delta it sampled was the cost of its own `/data` scan
(318,390 entries). `cpu-active` and `warmup` were in the same `case` arm as
`leased`/`building`/`churning`, under a comment that said "real activity", with a
bare `return 0`.

**Change.** Three parts, all in this tree so the pair cannot drift unseen:

1. `build-server-supervise.sh` — the versioned home of the supervisor, now in this
   skill (a host-side stop script already lived here: the retired
   `fly-builder-idle-stop`). The `leased|building|churning` arm keeps its
   unconditional leave-alone; `cpu-active|warmup` is split out and must now produce
   *evidence* — a named process, or `leaseCount > 0`. Evidence clears the clock.
   No evidence starts a timer, and at `UNVERIFIED_SECONDS` (default 1800s, the same
   size as `UNUSABLE_SECONDS` because the cost of being wrong is identical) the box
   is logged at `user.err` and stopped. The rule the branch now expresses:
   **reachability decides whether it is safe to wait, never whether it is safe to
   leave running.**
2. `builder-idle.sh --status` — report `leaseCount` alongside `procs`. Without it
   the supervisor's lease guard would be dead code against every real box, since
   `--status` is the only thing the host reads. It fails to `null`, never `0`, when
   leases cannot be read: zero is the claim "nobody holds a lease" and a box that
   cannot answer has not earned it.
3. `stop_now` — captures `flyctl machine stop` output instead of piping it through
   `tail`, so a failed stop is distinguishable from a successful one (under
   `pipefail` the pipe reported `tail`'s status). A stop refused because the machine
   already stopped is a no-op, not a unit failure: that race is the outcome we
   wanted, and a permanently failed oneshot unit trains people to ignore the unit.

**Also.** `--what-would-it-do` is accepted as an alias of `--dry-run`, and the
dry-run path no longer runs `ensure-build-transport.sh` or `build-server.sh sync`:
a what-would-it-do that repairs a live tunnel is not a dry run.

**Why not the alternatives.** Fixing only `builder-idle.sh` (the one-CPU-sample
change) removes the common cause but leaves the supervisor still trusting a verdict
that cannot fail — the same shape recurs the next time the box starts answering
something unexpected. Stopping on *any* non-idle reachable answer was rejected: it
would kill live builds, which is the five-lane incident this supervisor exists to
prevent. Reading CPU/load on the host instead was rejected for the reason in
`SKILL.md`: a futex-blocked test binary contributes load like an idle box.

**Tested against.** `test/verify-build-server-supervise.sh` (stubbed flyctl/ssh/
logger/date, a sandbox `$ROOT`, a fake clock): the reachable `cpu-active`-with-no
-evidence box is left alone inside the grace and stopped after it; a named process
or a held lease is left alone after a simulated day; unreachable still stops after
`UNUSABLE_SECONDS`; an already-stopped box exits 0 without a stop; a stop refused
as already-stopped exits 0; `--what-would-it-do` neither stops nor repairs. Run
against the pre-fix script from `apps/starla` HEAD: 4 failures, all on the defect.
The `builder` container suite covers the `--status` fields (13 checks).

**If reverted.** The supervisor returns to "reachable means in use", and any box
that answers `cpu-active` or `warmup` with no process and no lease bills until a
human notices — the 52-hour shape and the ~30-day shape are the same bug at
different speeds.

## 2026-12-04 — an unreadable machine state is an outage, not a no-op

**Problem.** `state()` ran `flyctl machine status` with `2>/dev/null || true` and
printed nothing when flyctl failed. `main()` then compared that empty string to
`started` and logged `machine unknown; nothing to do`. Live on this machine:
flyctl had been failing with "no access token available" since 2026-11-11, and the
timer logged that line **3,098 times** by 2026-12-03 — 25 days in which no stop
path could possibly fire, presented as a tidy no-op. The failure is invisible in
`journalctl` unless you already know the box's real state.

**Change.** `state()` returns a status: 0 with a state when flyctl answered, 1 when
it could not (non-zero exit, or no `State:` line). The reason goes to a file,
because the only caller reads `state` in a command substitution. `main()` treats a
failed read as its own condition: it logs the reason, and past
`STATE_BLIND_SECONDS` (600s) alerts at `user.err` with the remedy, throttled to
`STATE_ALERT_EVERY` (3600s). It does **not** try to stop the box: every stop needs
the same credential that just failed, so the only honest action is to say so.

**Why the throttle.** The condition is not self-healing and the script cannot fix
it, so alerting every poll would write 288 identical err-priority lines a day —
the shape that teaches people to filter a unit out. One line an hour still reports
that the condition persists.

**Why not "assume started and try to stop anyway".** A stop on a blind read is a
guess with the same credential that just failed; it would fail too, and it would
turn a diagnosable credential problem into an unexplained red unit.

**Tested against.** `test/verify-build-server-supervise.sh` case I: a failing
`machine status` produces no stop, exits 0, says it cannot read the machine, names
`flyctl auth whoami` once past the blind window, and does not repeat the alert on
the next poll.

**If reverted.** The supervisor returns to reporting blind as idle — the failure
mode with the highest measured cost here, because nothing else in the fleet watches
this box's stop authority.

**Known gap.** The starla copies (`apps/starla/scripts`, installed at
`apps/starla-staging/scripts`) are separate files, not a build step. The gate holds
them byte-identical rather than generating one from the other, because the systemd
unit executes a path outside this repo; making this skill the only copy means
changing `build-server.sh install-timer` to install from `$SKILL_DIR`, which is a
larger change and has not been done.
## 2026-12-04 — the unreadable credential hid a billing block (swarm-thtz)

**Problem.** Two entries above treat "flyctl cannot read `~/.fly/config.yml`" as a
credential outage whose remedy is an operator login. That reading stopped one step
short and it cost a day: ask `ub_grm86w` asked the operator for a fly.io token, and
a lane in `herdr-thtz` was told "the access_token already in `~/.fly/config.yml` is
rejected". It is not rejected. `flyctl` 0.4.112 simply does not load it, and once
the same token is exported as `FLY_API_TOKEN` every query works — which is how the
*actual* reason the builder is down became visible: `machine start` fails with
`your account has overdue invoices` and `flyctl apps list` marks all nine apps in
`apothic-ai-hq` `suspended`.

**Change.** A dated paragraph in `SKILL.md` under the supervisor's blind-credential
text: the exact two commands that export the stored token, the machine-line they
return, the overdue-invoice refusal quoted verbatim with its Request ID, and the
org-wide `suspended` state — plus the instruction to export before diagnosing,
because the wrong diagnosis is what gets escalated.

**Why this approach.** The skill is where a lane reads the remedy, so the remedy has
to carry the next step. Nothing was changed in code: the supervisor's behaviour is
right (it cannot pay an invoice), and the export is a two-line command rather than a
new tool, because a tool that needs the operator's credential to work is the thing
that failed. Rewriting `flyctl auth login` into the docs was rejected — it refuses
without a TTY and is the path that produced "unauthenticated" as the recorded cause.

**Tested against.** The commands were run from a lane worktree on 2026-12-04: the
token export returns `1 machines have been retrieved` with `STATE=stopped`, and the
start returns the overdue-invoice error quoted above. Nothing was started, and no
build was run.

**If reverted.** The next lane reads "operator must sign in", files or amends an ask
for a credential that already exists, and the fleet stays without a builder while the
real blocker is an invoice. That has now happened twice for the same box.
