#!/usr/bin/env bash
# Scale the shared build server to zero -- enforced by the host, not remembered.
#
# WHY THE HOST AND NOT THE BOX
#
# The box has no Fly credentials: it was created with `flyctl machine run` on a
# /bin/sleep entrypoint, so PID 1 carries no FLY_* environment and there is no
# machine token on the volume. It therefore cannot stop itself, and putting an
# API token on it to make that possible trades a billing problem for a standing
# credential on a shared box that any build could read.
#
# So the split is: the box answers "is anyone using me" from its own state
# (builder-idle --status, which knows about leases, processes AND CPU-time deltas),
# and this host -- where flyctl credentials already live -- applies the stop. The
# decision data comes from where the work is; the authority comes from where the
# credentials are.
#
# Because the box cannot sample itself, THIS script is the sampler, which is why
# the grace period is judged from the box's own `idleSeconds` counter: every poll
# advances it while the answer stays `idle` and any other answer resets it. A
# single idle sample must never stop the box -- the race between the check and the
# stop is what once killed a build five lanes were using. At the installed 5-minute
# cadence, `idleSeconds >= 900` means three consecutive idle polls.
#
# WHY NOT LOAD AVERAGE
#
# A futex-blocked test binary contributes load like an idle box, and an operator
# stop based on `load ~ 0.00` killed a machine five lanes were using. The box's
# verdict is lease + process + cumulative-CPU-delta, none of which can be fooled
# by a process that is merely asleep.
#
# WHY "UNREACHABLE" IS NOW AN ESCALATION AND NOT A SHRUG
#
# This machine is reachable only over its Fly 6PN address, carried by a WireGuard
# interface on this host that is not enabled at boot. When that interface is down,
# `flyctl` still reports `started` and every ssh fails. The previous version
# treated that as "leave it alone", which is how a single started box billed for
# about 52 hours across 622 polls (2026-10-27..2026-10-29) while it was unusable
# by anyone. The fail-open direction is right for a machine that is still booting
# and wrong for one that has been unusable for half an hour, so:
#
#   1. try to repair the transport (scripts/ensure-build-transport.sh),
#   2. try to repair the box (scripts/build-server.sh sync, which re-runs the
#      box's bootstrap and restores builder-state/builder-idle),
#   3. if it is still unusable after UNUSABLE_SECONDS, log at error priority and
#      stop it -- a machine nobody can reach is not doing anybody's build, because
#      every build path into this box is ssh.
#
# WHY A *REACHABLE* BOX IS ALSO AN ESCALATION (swarm-vhi)
#
# The same fail-open mistake, one layer in. Reachability was being read as
# evidence that the box was doing work, so `cpu-active` -- a verdict the box
# produces from a CPU-time delta it cannot verify -- was grouped with `building`
# and left running unconditionally. On 2026-11-02 the box answered `cpu-active`
# forever at load 0.06 with no compiler process and no lease, because the CPU
# delta it sampled was the cost of its own /data scan; it billed until a human
# parked it. Nothing in the old set of stop conditions could ever fire on a box
# that kept answering, and a verdict that cannot fail is not evidence.
#
# The corrected rule is the one that was always intended: REACHABILITY DECIDES
# WHETHER IT IS SAFE TO WAIT, NEVER WHETHER IT IS SAFE TO LEAVE RUNNING. So:
#
#   - the box names a live process (procs non-empty), or holds a lease
#     (leaseCount > 0)  -> direct evidence of a user; leave it alone forever;
#   - the box answers `idle` past IDLE_GRACE -> stop (as before);
#   - the box answers `wedged` -> stop (as before);
#   - the box is ssh-unreachable -> wait UNUSABLE_SECONDS, then stop (as before);
#   - the box is REACHABLE but the verdict proves nothing -- `cpu-active` or
#     `warmup` with no process, no lease, and no field to say either way -> wait
#     UNVERIFIED_SECONDS, then stop. Same treatment as unreachable, because the
#     billing outcome is the same and the box is equally unusable.
#
# Starting a build inside a grace window still wins: the first poll that sees a
# process or a lease clears the timer, and the window is minutes, not seconds.
#
# WHY THE STATE READ IS ALLOWED TO FAIL LOUDLY
#
# Every stop path starts with `State: started`. The read used to swallow flyctl's
# stderr with `2>/dev/null`, so a broken credential and a genuinely stopped
# machine were the same answer -- empty -- and the script reported "machine
# unknown; nothing to do" 3,098 times over 25 days (2026-11-11..2026-12-03) while
# its own stop authority was gone. A supervisor that cannot read the box must
# say so at err priority, not tidy the silence into a no-op: the box is still
# billing either way. One alert an hour, because the cause is a credential a
# script cannot mint and 288 identical lines a day is how a real alert gets
# scrolled past.
#
# HOW IT RUNS UNATTENDED
#
# A systemd --user timer (installed by `scripts/build-server.sh install-timer`)
# runs this every five minutes. That is the part that replaces "somebody has to
# remember": no lane has to stop the box, and no lane's failed build can skip
# teardown, because teardown is not in the build's process tree.
#
# USAGE
#   scripts/build-server-supervise.sh                  one pass; stop if it must
#   scripts/build-server-supervise.sh --what-would-it-do
#   scripts/build-server-supervise.sh --dry-run        (same thing)
#
# --dry-run / --what-would-it-do: reads the verdict, advances the local grace
# timers, logs the decision it would take, and touches nothing else. It does NOT
# repair the transport or sync the box: a "what would it do" that repairs is not
# a dry run. Say it, do not spend it.
#
# ENV: IDLE_GRACE (default 900s), UNUSABLE_SECONDS (default 1800s),
#      UNVERIFIED_SECONDS (default 1800s), STATE_BLIND_SECONDS (default 600s,
#      how long an unreadable machine state may persist before it is an alert),
#      STATE_ALERT_EVERY (default 3600s, alert throttle),
#      REMOTE_HOST, FLY_APP, FLY_MACHINE.

set -euo pipefail

REMOTE_HOST="${REMOTE_HOST:-fly-builder}"
FLY_APP="${FLY_APP:-open-surrealdb-ds-builder}"
FLY_MACHINE="${FLY_MACHINE:-87477e0cd01748}"
IDLE_GRACE="${IDLE_GRACE:-900}"
UNUSABLE_SECONDS="${UNUSABLE_SECONDS:-1800}"
# How long a reachable box may keep answering "something happened but I cannot
# name a process or a lease" before it is treated as an unverifiable box. Same
# size as UNUSABLE_SECONDS on purpose: both answers mean "I cannot tell whether
# anyone is using this", and the cost of being wrong is identical.
UNVERIFIED_SECONDS="${UNVERIFIED_SECONDS:-1800}"
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run|--what-would-it-do) DRY_RUN=1 ;;
    "") ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/starla-build-server"
UNUSABLE_FILE=$STATE_DIR/unusable-since
UNVERIFIED_FILE=$STATE_DIR/unverified-since
STATE_UNREADABLE_FILE=$STATE_DIR/state-unreadable-since
STATE_ALERT_FILE=$STATE_DIR/state-unreadable-alerted
# A single transient flyctl failure at a 5-minute cadence is not news; an hour of
# them is a supervisor with no stop path at all.
STATE_BLIND_SECONDS="${STATE_BLIND_SECONDS:-600}"
STATE_ALERT_EVERY="${STATE_ALERT_EVERY:-3600}"
mkdir -p "$STATE_DIR"

command -v flyctl >/dev/null || { echo "flyctl not on PATH" >&2; exit 2; }

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
# Escalations have to be findable: `journalctl --user -p err` is the query an
# operator will actually run, and a plain log line at default priority is not in it.
alert() {
  printf '%s ALERT %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2
  logger -t starla-build-server-supervise -p user.err -- "$*" 2>/dev/null || true
}

# No early-exit consumer on flyctl's output: `awk '...; exit'` closes the pipe
# while flyctl still writes, flyctl dies of SIGPIPE, and `set -o pipefail` turns
# that into a silent no-op. This exact bug made `park` do nothing at all once.
#
# Prints the state and returns 0 when flyctl ANSWERED, 1 when it could not. The
# return code is the whole point: `stopped` is a fact about the box, `unknown` is
# an outage of this supervisor, and collapsing the two is how 3,098 consecutive
# polls logged "machine unknown; nothing to do" (2026-11-11..2026-12-03) while no
# stop path could fire -- the box was blind, not idle. The previous version threw
# flyctl's stderr away with `2>/dev/null`, so it could not tell the difference.
state() {
  local out rc
  out=$(flyctl machine status "$FLY_MACHINE" -a "$FLY_APP" 2>"$STATE_DIR/state.err") && rc=0 || rc=$?
  if (( rc != 0 )); then
    # The reason has to live in a FILE: the one caller runs `state` in a command
    # substitution, so a variable it sets dies with the subshell.
    [[ -s "$STATE_DIR/state.err" ]] || printf 'flyctl machine status exited %s\n' "$rc" >"$STATE_DIR/state.err"
    return 1
  fi
  out=$(printf '%s\n' "$out" | awk -F': *' '/^State:/ {s=$2} END {print s}')
  if [[ -z "$out" ]]; then
    # flyctl exited 0 and still could not describe the machine: a wrong app, a
    # machine that was rebuilt away, or a response shape this script cannot read.
    printf 'flyctl machine status printed no State: line\n' >"$STATE_DIR/state.err"
    return 1
  fi
  printf '%s\n' "$out"
}

state_error() { head -1 "$STATE_DIR/state.err" 2>/dev/null || true; }

# Fly refuses ssh on 2222 for a while after a start, so any automation that starts
# the box and immediately dials it flakes. Every remote call goes through this.
box_up() {
  ssh -o ConnectTimeout=5 -o BatchMode=yes "$REMOTE_HOST" true 2>/dev/null
}

json_num() { printf '%s' "$1" | sed -n "s/.*\"$2\":\([0-9]*\).*/\1/p"; }
json_str() { printf '%s' "$1" | sed -n "s/.*\"$2\":\"\([^\"]*\)\".*/\1/p"; }
# "The field is not there" and "the field is empty" are different answers, and
# only one of them is evidence. Reading a missing `procs` key as "no processes"
# is how an inference turns into a fact.
json_has() { case "$1" in *"\"$2\":"*) return 0 ;; *) return 1 ;; esac; }

stop_now() {
  if [[ "$DRY_RUN" == 1 ]]; then
    log "dry-run: would stop ${FLY_MACHINE} ($1)"
    return 0
  fi
  log "stopping ${FLY_MACHINE} ($1)"
  local out rc s
  # Captured rather than piped: `flyctl ... | tail -2` under `pipefail` reports
  # tail's status, so a failed stop looks exactly like a successful one. The
  # `&& rc=0 || rc=$?` shape matters: a bare `out=$(failing)` aborts the script
  # under `set -e` before the already-stopped check below can run.
  out=$(flyctl machine stop "$FLY_MACHINE" -a "$FLY_APP" 2>&1) && rc=0 || rc=$?
  printf '%s\n' "$out" | tail -2
  rm -f "$UNUSABLE_FILE" "$UNVERIFIED_FILE"
  if (( rc != 0 )); then
    # A stop that loses a race against the machine stopping itself is the outcome
    # we wanted. It is not a failure, and reporting it as one leaves a oneshot
    # unit permanently failed -- which trains everyone to ignore the unit.
    s=$(state) || s=""
    if [[ "$s" != "started" ]]; then
      log "machine is ${s:-unknown}, not started; the stop had nothing left to do"
      return 0
    fi
    alert "flyctl machine stop failed (rc=${rc}) and the machine is still ${s:-unknown}; it is still billing"
    return 1
  fi
}

# Records the first moment <condition> became true and returns how long that has
# been true, so a boot in progress is told apart from a stuck box.
since_for() {
  local file="$1" since
  since=$(cat "$file" 2>/dev/null || echo "")
  if [[ -z "$since" ]]; then
    since=$(date -u +%s)
    printf '%s\n' "$since" >"$file"
  fi
  printf '%s\n' "$(( $(date -u +%s) - since ))"
}
unusable_for()   { since_for "$UNUSABLE_FILE"; }
unverified_for() { since_for "$UNVERIFIED_FILE"; }

# alert_throttled <message> — no more than once per STATE_ALERT_EVERY seconds.
# A condition that holds on every poll and cannot be fixed by the script (a
# credential, say) must not write 288 journal lines a day; an operator scrolling
# past it learns to scroll past it. One line an hour still says "this is still
# true", which is what a stuck condition needs.
alert_throttled() {
  local now last
  now=$(date -u +%s)
  last=$(cat "$STATE_ALERT_FILE" 2>/dev/null || echo 0)
  if (( now - last < STATE_ALERT_EVERY )); then return 0; fi
  printf '%s\n' "$now" >"$STATE_ALERT_FILE"
  alert "$1"
}

repair() {
  if [[ "$DRY_RUN" == 1 ]]; then
    log "dry-run: would repair (ensure-build-transport.sh, build-server.sh sync)"
    return 0
  fi
  # Best effort, and quiet: the point is to make the next verdict readable, not to
  # flood the journal with a failed repair every five minutes.
  "$ROOT/scripts/ensure-build-transport.sh" --quiet 2>/dev/null || true
  "$ROOT/scripts/build-server.sh" sync >/dev/null 2>&1 || true
}

# evidence <verdict-json> -> prints the evidence found, empty when there is none.
#
# Only two things here are direct evidence that somebody is using the box: a
# named build process, and a lease record. Everything else in the verdict is
# inference from a CPU delta or a churn scan, and inference is exactly what was
# wrong on 2026-11-02.
evidence() {
  local verdict="$1" procs leases
  if json_has "$verdict" procs; then
    procs=$(json_str "$verdict" procs)
    if [[ -n "$procs" ]]; then printf 'procs %s\n' "$procs"; return 0; fi
  fi
  if json_has "$verdict" leaseCount; then
    leases=$(json_num "$verdict" leaseCount)
    if [[ -n "$leases" ]] && (( leases > 0 )); then
      printf 'leaseCount %s\n' "$leases"; return 0
    fi
  fi
  return 0
}

main() {
  local s verdict idle_for
  # A state this script cannot read is not a box that is not started. Every stop
  # path below begins with `started`, so blindness disables all of them silently:
  # measured 2026-12-03, flyctl had no usable access token and the supervisor had
  # been logging "machine unknown; nothing to do" every 5 minutes since
  # 2026-11-11. It must say so, at err priority, not report a tidy nothing.
  if ! s=$(state); then
    local blind why
    blind=$(since_for "$STATE_UNREADABLE_FILE")
    why=$(state_error)
    log "cannot read machine state (${why:-no reason given}); no stop path can fire while this is true"
    if (( blind >= STATE_BLIND_SECONDS )); then
      alert_throttled "cannot read the state of machine ${FLY_MACHINE} in ${FLY_APP} for ${blind}s (${why:-no reason given}); this supervisor is blind and will not stop anything. Fix the credential -- 'flyctl auth whoami' from the account that runs the timer -- or point FLY_APP/FLY_MACHINE at a machine that exists"
    fi
    return 0
  fi
  rm -f "$STATE_UNREADABLE_FILE" "$STATE_ALERT_FILE"

  if [[ "$s" != "started" ]]; then
    rm -f "$UNUSABLE_FILE" "$UNVERIFIED_FILE"
    log "machine ${s:-unknown}; nothing to do"
    return 0
  fi

  if ! box_up; then
    # Distinguish "the transport is gone" from "the box is not answering": the
    # helper brings the tunnel up when it can and says which case it is.
    local why
    if [[ "$DRY_RUN" == 1 ]]; then
      log "dry-run: box unreachable; would run ensure-build-transport.sh to learn why"
    else
      why=$("$ROOT/scripts/ensure-build-transport.sh" 2>&1) || true
      [[ -n "$why" ]] && log "transport: ${why#ensure-build-transport: }"
    fi

    if ! box_up; then
      local waited
      waited=$(unusable_for)
      if (( waited >= UNUSABLE_SECONDS )); then
        alert "machine started but ssh-unreachable for ${waited}s (>= ${UNUSABLE_SECONDS}s); every build path into this box is ssh, so it is doing nobody's work -- stopping it to end the leak"
        stop_now "unusable for ${waited}s"
        return 0
      fi
      log "machine started but ssh-unreachable for ${waited}s/${UNUSABLE_SECONDS}s; leaving it alone for now"
      return 0
    fi
  fi

  verdict=$(ssh -o BatchMode=yes "$REMOTE_HOST" \
    "IDLE_GRACE=$IDLE_GRACE builder-idle --status" 2>/dev/null || echo '{"verdict":"unknown"}')
  log "verdict: $verdict"

  case "$(json_str "$verdict" verdict)" in
    idle)
      rm -f "$UNUSABLE_FILE" "$UNVERIFIED_FILE"
      idle_for=$(json_num "$verdict" idleSeconds)
      idle_for=${idle_for:-0}
      if (( idle_for < IDLE_GRACE )); then
        log "idle ${idle_for}s/${IDLE_GRACE}s -- not stopping yet"
        return 0
      fi
      stop_now "idle ${idle_for}s"
      ;;
    wedged)
      # Alive processes that have burned no CPU, touched no file under the build roots
      # and had no attached client for the whole WEDGE_GRACE window. Nothing can
      # progress, so there is no build here to protect: this is the state dxdb measured
      # on this box at 0.00 load for 20-38 minutes with seven lanes queued behind it.
      # Stopping is the only thing that lets anything move, and nothing on /data is lost
      # by a stop. The processes are named in the alert and in builder-idle's log, so
      # the stop can be explained afterwards.
      rm -f "$UNUSABLE_FILE" "$UNVERIFIED_FILE"
      alert "no progress for ${WEDGE_GRACE:-1800}s: $(json_str "$verdict" procs) alive with zero CPU and no churn; stopping, because a wedged build cannot finish"
      stop_now "wedged: $(json_str "$verdict" procs)"
      ;;
    leased|building|churning)
      # A lease is held, or a compiler is named. Both are direct evidence of a
      # user, and neither needs a timer: the moment they stop, some other verdict
      # arrives and the clocks below start again.
      rm -f "$UNUSABLE_FILE" "$UNVERIFIED_FILE"
      return 0
      ;;
    cpu-active|warmup)
      # THIS is the branch swarm-vhi lived in (it used to be `return 0` under the
      # comment "real activity"): a reachable box, a verdict built from a CPU
      # delta, and no way for it to ever fail. Reachability is not evidence.
      rm -f "$UNUSABLE_FILE"
      local found unproven
      found=$(evidence "$verdict")
      if [[ -n "$found" ]]; then
        rm -f "$UNVERIFIED_FILE"
        log "verdict $(json_str "$verdict" verdict), but ${found} -- somebody is using it; leaving it alone"
        return 0
      fi
      unproven=$(unverified_for)
      if (( unproven >= UNVERIFIED_SECONDS )); then
        alert "machine reachable and answering '$(json_str "$verdict" verdict)' for ${unproven}s (>= ${UNVERIFIED_SECONDS}s) with no process and no lease record; the verdict proves nothing, so it is not evidence that this box is in use -- stopping it to end the leak"
        stop_now "unverifiable for ${unproven}s ($(json_str "$verdict" verdict), no procs, no lease)"
        return 0
      fi
      log "verdict $(json_str "$verdict" verdict) proves nothing yet (${unproven}s/${UNVERIFIED_SECONDS}s, no procs, no lease); waiting, not because it is in use but because a build may be about to take a lease"
      return 0
      ;;
    *)
      # `unknown` (nothing answered) or `no-lease-tool` (a restart dropped
      # builder-state/builder-idle, which also means builds are running unleased).
      # Both are box-health failures, not idleness: repair them, and only escalate
      # if the repair does not take.
      rm -f "$UNUSABLE_FILE" "$UNVERIFIED_FILE"
      log "verdict unusable ($(json_str "$verdict" verdict)); attempting repair"
      repair
      verdict=$(ssh -o BatchMode=yes "$REMOTE_HOST" "builder-idle --status" 2>/dev/null || echo '{"verdict":"unknown"}')
      log "verdict after repair: $verdict"
      case "$(json_str "$verdict" verdict)" in
        leased|building|churning|cpu-active|warmup|idle|wedged)
          # A repair that produced a readable verdict has done its job; idleness is
          # judged on the next poll, when idleSeconds reflects consecutive samples.
          log "repair produced a readable verdict; leaving the stop decision to the next poll"
          ;;
        *)
          local waited
          waited=$(unusable_for)
          if (( waited >= UNUSABLE_SECONDS )); then
            alert "machine started but has produced no usable idle verdict for ${waited}s; stopping it rather than billing an unverifiable box"
            stop_now "no usable verdict for ${waited}s"
          else
            log "still no usable verdict (${waited}s/${UNUSABLE_SECONDS}s)"
          fi
          ;;
      esac
      ;;
  esac
}

main
