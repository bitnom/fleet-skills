---
name: herdr
description: "Control Herdr, a terminal multiplexer for coding agents. Use only when the user explicitly mentions Herdr or asks to use Herdr to inspect or control panes, tabs, workspaces, commands, or another agent. Do not use merely because a task could benefit from a background terminal, delegation, or parallel work. Requires HERDR_ENV=1."
---

# Herdr

This is the fleet-owned manual, derived from Herdr's stable skill. Fleet lanes
use only Pi: launch with `pil` in agent-issued commands (`pi` is the interactive
shell shim). Do not spawn another harness. CLI support for other agents is not
fleet spawn policy. This rule is role-neutral; use the mode/profile authorized
by the brief, never infer a role from an example.

Herdr organizes terminals into workspaces, tabs, and panes, recognizes coding agents running inside panes, and exposes the current session through the `herdr` CLI.

Before issuing any control command, verify that this agent is running inside a Herdr-managed pane:

```bash
test "${HERDR_ENV:-}" = 1
```

If the check fails, say that you are not running inside Herdr and stop. Do not inspect or control the focused Herdr session from outside Herdr.

When the check passes, the `herdr` binary in `PATH` talks to the current session. Use it to inspect neighboring work, create terminal layout, start agents and commands, read output, and wait for state changes.

## Learn the current CLI

The installed binary is the authority for command syntax. Start with:

```bash
herdr --help
```

Then print the relevant command group by running the group without a subcommand:

```bash
herdr agent
herdr pane
herdr workspace
herdr tab
herdr worktree
herdr terminal
herdr notification
herdr integration
herdr session
herdr machine
```

Do not run bare `herdr` for discovery; it launches or attaches the TUI. Do not probe a mutating nested command by omitting arguments. Commands such as `herdr workspace create` are valid with defaults and will execute.

Most control commands return JSON. Read identifiers and state from those responses instead of predicting them.

## Understand layout, panes, and agents

Choose the primitive that matches the job:

- Workspace, tab, and pane topology organize terminal locations.
- Pane commands control raw terminals, shells, tests, servers, input, and output.
- Agent commands control the recognized coding agent currently occupying a pane.

A pane exists whether or not it contains an agent. `agent start` requires an existing available shell pane and never creates, splits, or moves layout. Use pane commands for ordinary processes. Use agent commands when Herdr must validate agent identity or interpret `idle`, `working`, `blocked`, `done`, and `unknown` lifecycle states.

Agent commands accept either a unique live agent name or the pane ID currently hosting that agent. They do not accept terminal IDs or bare agent-kind labels. Names must match `[a-z][a-z0-9_-]{0,31}` and be unique among live agents. A name follows the current pane occupant and is cleared when that agent exits, is released, or is replaced. Suspending an agent with Ctrl+Z and running a non-agent command preserves its identity while the exact process remains alive. This does not preserve the original identity across another recognized agent taking over. A retained identity does not mean the agent is in the foreground; inspect the pane before sending input.

`idle` and `done` normally indicate the agent is ready for input; neither guarantees that an unfamiliar approval dialog was recognized or that a retained agent is in the foreground. The CLI/API uses the server's seen state to distinguish them; explicit focus commands mark the target seen, while reads do not. Each TUI client tracks viewed completions independently, so its Done badge can differ from the CLI or another client's badge. Antigravity and Grok can be idle while background tasks or subagents keep running, so a settled-state wait is not proof those jobs have finished. `blocked` means Herdr recognized an approval or question UI. `unknown` means an agent is present but Herdr cannot classify it confidently; it does not prove completion.

## Use IDs and caller context

Public IDs are opaque stable handles:

- workspace: `w1`
- tab: `w1:t1`
- pane: `w1:p1`

Closed tab and pane IDs are not reused. A pane moved into another workspace receives a new workspace-qualified pane ID. After `pane move`, continue with `.result.move_result.pane.pane_id` or the live agent name. The old value is reported as `.result.move_result.previous_pane_id`; only the moved process's inherited caller context keeps resolving that old ID, so do not use it as a general agent target.

Herdr injects the caller's context into each managed pane:

```bash
printf '%s\n' "$HERDR_WORKSPACE_ID" "$HERDR_TAB_ID" "$HERDR_PANE_ID"
```

Prefer `--current` when a pane command should target the calling pane. An omitted `pane split` target uses the calling pane when `HERDR_PANE_ID` is available, otherwise the focused pane. Other commands may use the UI-focused pane, which can belong to the user or another client.

Discover live state with:

```bash
herdr workspace list
herdr tab list --workspace "$HERDR_WORKSPACE_ID"
herdr pane current --current
herdr pane list --workspace "$HERDR_WORKSPACE_ID"
herdr agent list
```

Creation responses expose the IDs to use next. `workspace create` returns `.result.workspace`, `.result.tab`, and `.result.root_pane`. `tab create` returns `.result.tab` and `.result.root_pane`. `pane split` returns the new pane as `.result.pane`.

IDs and live agent names are scoped to one server. Two saved SSH machines can both have `w1:p1` or an agent named `reviewer`. Selecting a machine in the TUI does not retarget commands running in your pane: without `--machine`, they still use the inherited session and socket context.

To control a saved SSH machine, use the same global prefix for discovery and every later command:

```bash
herdr --machine <label-or-id> agent list
herdr --machine <label-or-id> pane list
herdr --machine <label-or-id> agent prompt <remote-agent-name> "Reply with your current status." --wait --timeout 120000
```

The selector must be an enabled saved profile ID or a unique, case-sensitive label, not an arbitrary SSH hostname. Commands use that profile's remote session without an open TUI. Do not combine `--machine` with `--session` or `--remote`. Discover IDs on that machine; inherited local IDs and `--current` do not identify remote panes.

Both installations must support machine API forwarding, and the remote server must already be running and API-compatible. Forwarding never installs, starts, or restarts a server and never falls back to Local. Local configuration, session management, installation commands, and interactive attachment are not forwarded. Remote worktree paths must be absolute, `~`, or start with `~/`; plugin link paths must be absolute. A connection failure does not prove a mutation was not applied: inspect remote state before retrying.

`herdr machine list` lists saved connection profiles, not a cross-machine pane inventory; add `--json` for scripts. Only add, remove, enable, or disable profiles when the user asks. Removing a profile disconnects the client but does not stop remote sessions. Interactive `machine add` discovers running remote sessions and may ask the user to pick one; non-interactive setup uses the remote default session unless `--remote-session` is explicitly supplied. Use `herdr machine status [<label-or-id>] --json` to diagnose a failing machine. `herdr machine reconnect` needs the user to complete SSH authentication in their terminal; do not run it for them. Setup asks before stopping an incompatible server and defaults to No; do not approve replacement without the user's consent. Experimental handoff is not part of `machine add`.

## Start and coordinate an agent

### Target verification before delegation

Never infer that a pane is the intended worker from its numeric ID, current
focus, cwd, or a stale agent name. Before prompting an existing pane, inspect
the live tab and pane topology and verify all of:

1. the target tab's label/role matches the requested worker (for example,
   `account-management-agent` rather than `account-management-orchestrator`),
2. the target pane ID belongs to that tab, and
3. the target pane's live agent state is idle/ready and its terminal title or
   session identity is consistent with the worker role.

Use the returned IDs from the same topology snapshot, preferably with an
explicit pane target:

```bash
herdr tab list --workspace "$HERDR_WORKSPACE_ID"
herdr pane list --workspace "$HERDR_WORKSPACE_ID"
herdr agent list
```

Do not prompt the caller's current pane unless the user explicitly asked for
that. If a tab is labeled `*-orchestrator`, treat every pane in it as the
orchestrator side, even if another pane appears idle. If the lane you were told
to prompt is absent or ambiguous, stop and ask which pane is meant rather than
sending instructions to a likely-but-unverified one.

Creating a lane is a separate decision, not a workaround for an unresolved name.
Whether to delegate at all is your mode's call: a leader that owns the work names
a new tab and starts the lane there, and never turns a pane in its own tab into a
worker. The rest of this section is that path.

### Spawn a code-changing worker in a worktree — the default

A worker that changes code or files in a repository starts in a worktree. Run
`herdr worktree create` first (see `## Worktree lanes`), then launch the lane in
the root pane it returns. This is the default, not something a brief has to
authorize: the standing policy in your own mode is what authorizes it, so a brief
that is silent on the matter does not forbid a worktree. The worktree gives the
lane its own branch and its own isolated tree, so its edits and commits cannot
land in another lane's checkout. Name the tab
before launch and check the name against reserved participants as specified in
`lane-identity`. Keep focus in the calling pane:

```bash
herdr worktree create --workspace "$HERDR_WORKSPACE_ID" --branch <branch> --label <unique-lane-name> [--base <ref>] --no-focus
```

Run it from the space's primary workspace. Read the child-workspace and root-pane
IDs from the creation response, not from example IDs. Verify the returned pane is
an available interactive shell with the shell itself in the foreground, not an
editor, command, or existing agent. Then launch the lane through the fleet
launcher with its role and profile explicit:

```bash
herdr pane run <returned-pane-id> "env PI_MODE=<leader|worker> PI_PROFILE=<same-role> PI_MODE_CONFIRM_PROJECT=1 pil"
```

### One entry point for both backends — `worktree-lane`

A git worktree and a jj workspace are two different objects with two different
creators, but they are one flow. Drive both with the one command:

```bash
worktree-lane --name <unique-lane-name> [--branch <branch>] [--base <ref>] --role worker
```

`worktree-lane` is installed on PATH at `~/.local/bin/worktree-lane` (leader installs it after landing). Before that entry exists — or on any host without it — use the full canonical path as fallback: `~/.agents/skills/herdr/worktree-lane --name <unique-lane-name> --role worker`. Both resolve to the canonical `src/skills/fleet-skills/herdr/worktree-lane` in the yellowstone tree. `spawn-lane` in worktree mode refuses rc 2 in a JJ checkout (dry-run included) and names this command; `--no-worktree` stays a plain tab.

It reads the checkout's own markers, taking jj first so a colocated repo is never
mistaken for plain git, refuses when the marker names a backend it would not use
(a git worktree in a jj checkout succeeds and is invisible to `jj workspace list`),
creates through that backend's own creator, and then runs the same spawn for both:
`herdr pane run <pane> "env PI_MODE=… PI_PROFILE=… PI_MODE_CONFIRM_PROJECT=1 pil"`.
`--plan` prints the resolved plan as JSON and changes nothing — use it when you
want to see what would run before it runs.

What differs between the backends is **data**, in `worktree-backends.json` beside
the script: the marker, the detect probe, the create/locate/surface/remove argv,
the flag mappings and the response pointers. Adding a backend means adding a table
entry, not a branch in the script. The divergences with their evidence are in
`docs/fleet-model/worktree-backends.md`; the jj ownership split (jj-waltz creates
and removes, OliverGilan opens existing and inspects) is in
`docs/fleet-model/jj-workspace-rules.md`.

The explicit git recipe above remains the command the flow runs, and stays written
out because a leader debugging a create needs to read the exact command.

### EXCEPTION — `herdr tab create` only where a worktree cannot be used

`herdr tab create` is the exception, for a worker that must run somewhere Git
does not track and that cannot be made into a worktree — a scratch directory, a
machine-local config tree, a directory outside any repository. It is the
exception because the lane then has no branch and no isolated tree of its own:
its edits land in a checkout other lanes share, so they cannot be attributed to a
branch, reviewed as a diff against a base, or discarded by removing a worktree.
Never choose it for a directory Git tracks, and do not create a workspace tab as
a shortcut when a worktree would do. Load the `delegation` skill before any
spawn; a worker tab here needs its justification recorded in the brief, on the
bead, and via `spawn-lane --parent-tab-justification`. The naming, focus, and launch rules above
apply unchanged; only the creation command differs:

```bash
herdr tab create --workspace "$HERDR_WORKSPACE_ID" --label <unique-lane-name> --cwd "$PWD" --no-focus
```

A bare `pil` is not a role launch: it restores the pane's default profile, which
is often `leader`, so a worker started that way runs the leader contract. Take
both values from the brief, always as the same role. `PI_MODE_CONFIRM_PROJECT=1`
records that the project half was accepted; omit it and a cwd carrying a
`.pi/modes` file composes nothing, so the lane silently falls back to the native
prompt and loses its role contract. Do not execute `pil` in the caller's own
agent shell. `pane run` acknowledges queued input, not a ready lane: verify
topology, Pi identity, registration and idle/readiness before submitting the
brief. Never prompt a working lane.

For CLI syntax only, `herdr agent start <name> --kind pi --pane <available-pane-id>
-- <pi-args...>` selects the canonical Pi executable; it is not a substitute for
`pil` and its fleet identity/profile setup. `agent start` defaults to a 30-second
startup timeout and can return `agent_not_ready` while preserving the name for
inspection. The installed kind list describes product support, not permission
to launch other harnesses in this fleet.

Submit work through the agent surface:

```bash
herdr agent prompt reviewer "Review the current diff and report only actionable findings." --wait --timeout 120000
```

`agent prompt` honors the pane's live bracketed-paste mode and sends text followed by encoded Enter as one ordered submission. It reports successful submission only after both have been written; that alone does not prove the agent started a turn. Product-support note (not fleet spawn guidance): for Codex on Windows, Herdr sends a paste boundary before Enter so submission does not depend on prompt size. It rejects an agent already waiting at an approval or question dialog with `agent_blocked` before sending any input. Inspect the blocked UI and ask the user before answering it. For normal agent work, `--wait` is enough: it waits for the first settled `idle`, `done`, or `blocked` state. Do not repeat those defaults with `--until`.
The prompt text must precede prompt options. Use the form `herdr agent prompt <target> <text> --wait --timeout <ms>`; placing `--wait` before `<text>` makes the prompt text parse as an unknown option. Agent names are only valid when unique among live agents. If `agent list` shows duplicate names, target the exact live `pane_id` (for example `w1:pK`) or rename one agent before sending work.

With `--wait`, a prompt sent from a non-working state must produce observed `working` or `blocked` activity. After submission, Herdr waits up to five seconds for that activity; unrelated `idle`, `done`, or session changes do not satisfy this gate. It returns `agent_prompt_stalled` if no activity is observed, or `timeout` if the caller's timeout expires first. The caller timeout includes submission time. Without a timeout, the settled-state wait is indefinite after activity is observed. This wait tracks lifecycle state, not an individual turn; if the agent is already working, completion of the active turn may satisfy it.

Use `--until` only for a state-specific workflow, such as waiting for an already-running agent to request input:

```bash
herdr agent wait reviewer --until blocked --timeout 120000
```

Without `--until`, standalone `agent wait` uses the same settled-state defaults as `agent prompt --wait`.

Use logical keys for interactive agent UI controls:

```bash
herdr agent send-keys reviewer esc
herdr agent send-keys reviewer ctrl+c
```

Herdr validates all keys before writing any bytes. Read the result through the resolved agent:

```bash
herdr agent get reviewer
herdr agent read reviewer --source recent-unwrapped --lines 120
```

If a wait fails or returns `blocked`, inspect `agent get` and `agent read` before deciding what input to send. A timeout or stalled response does not prove the prompt was never delivered; do not blindly submit it again. Use the pane surface only when raw terminal control is intentional.

**Prompt-once discipline:** never re-send a mutating brief on an empty or ambiguous prompt result without readback verification: an empty return, a stalled wait, or a refused prompt is not delivery evidence in either direction. Verify first — by a session marker only that brief carries, a pane read showing the result, or the spawn summary's explicit `prompted` field (`spawn-lane --json` always carries it when a prompt was requested; helper failure returns 1 with `prompted: false` and non-JSON output saying the prompt was NOT delivered). Only re-send after readback proves the first send did not land.

### Monitor the lane you delegated to — never block on `herdr agent wait`

`herdr agent wait <lane>` is blocking: it holds the calling turn until the lane settles. Run it
directly from a delegation and the leader hangs instead of delegating again. Arm the wrapper
instead — the wait runs in the background and wakes the leader:

```
monitor({ command: "herdr agent wait <lane>", description: "<lane> settled", persistent: true })
```

One notification arrives when the wait returns — the lane settled into `idle`, `done` or
`blocked` — so a worker that finishes, or one that stops at a prompt instead of finishing, is
noticed without the leader blocking and without polling. Arming it is part of delegating, not an
afterthought.

Keep the two waits distinct: `agent prompt --wait` and `agent wait --until blocked` are for a
lane you are about to interact with and want an answer from now; the monitor is for a lane
working on its own. `blocked` in that notification is Herdr's recognized approval/question
state (see the lifecycle note above) — it never means the monitoring lane is blocked. Stop the
monitor with `jobs action='kill'` once the report is verified and the tab closed; a
`persistent` monitor otherwise stays armed for the session.

## Worktree lanes — the fleet spawn for code-changing workers

Every worker that changes code or files in a repository starts in a worktree.
Run `herdr worktree create` first — it creates the Git worktree and the
workspace — and start the lane in it. This is the default, not the exception.
Never start a lane and then ask it to make its own worktree, and never create
the worktree yourself with `git worktree add` — that is herdr's job. Never
start a worker in a plain herdr tab and prompt it there — except where the
worker must run in a location not tracked by Git and that cannot be made into
a worktree, in which case spawn it through herdr in a named tab as before. A
checkout created from inside a running lane is not associated with this space,
so it does not appear under it in the sidebar and the lane sits outside the
space's topology.

```bash
herdr worktree create --workspace "$HERDR_WORKSPACE_ID" --branch <branch> --label <lane-name> [--base <ref>]
```

Run it from the space's primary workspace: `--workspace` is required (it is
mutually exclusive with `--cwd`), and that workspace's cwd must be inside the
repository or the command fails `not_git_worktree`. It returns the child
workspace; its root shell pane is where the lane starts. For a checkout that
already exists, `herdr worktree open --workspace "$HERDR_WORKSPACE_ID" --path
<checkout>` links it — inspect the returned pane first and never start an
agent in an occupied one.

Set the tab label before starting, because the lane's name derives from it. In
the returned root pane, launch the worker with the role and profile
explicitly — do not run bare `pil`, because that restores the pane's default
(often leader) profile:

```bash
herdr pane run <returned-pane-id> env PI_MODE=worker PI_PROFILE=worker PI_MODE_CONFIRM_PROJECT=1 pil
```

The worktree is a different project root, so an unconfirmed project mode drops
the space half of the contract. Remove the checkout with `herdr worktree
remove --workspace <worktree-workspace-id>` when done.

**A bare `pi` is not a lane launch either.** `pi` starts with no role env and
exits, and rez then records and hibernates the lane it was watching: the pane
looks spawned, the lane does nothing. Measured 2026-12-03 by two agents
independently — one lane was hibernating within a minute of a bare-`pi` start
(`source: rez`), and one spawned through `spawn-lane` sat asleep with
`queued=0` and zero assistant messages, so the brief never arrived. Launch
through `pil`/`spawn-lane` **and then read the pane** before believing the lane
has work: `first prompt submitted` is the launcher accepting a request, not the
lane running a turn. A lane with no assistant message and `queued=0` is not
working — wake it (`rez wake <lane>`) and deliver the brief with
`herdr agent prompt <pane> "$(cat brief)"`, since a rooms DM does not start a
turn for a lane whose turn has ended.

## Run an ordinary command in another pane

Create a sibling pane with the same geometry rule, preserve the caller's working directory, and keep user focus unchanged:

```bash
herdr pane split --current --direction right --cwd "$PWD" --no-focus
```

Read the new pane ID from `.result.pane.pane_id`, then run and inspect the command:

```bash
herdr pane run <returned-pane-id> "just test"
herdr pane wait-output <returned-pane-id> --match "test result" --timeout 120000
herdr pane read <returned-pane-id> --source recent-unwrapped --lines 120
```

`pane run` queues command text and Enter together; success acknowledges admission, not command execution. On macOS, `pane run` and `agent start` reject a command that exceeds the terminal's current canonical line-input limit before queuing it. Wait for the interactive shell prompt before retrying. The check covers this submission, not an earlier incomplete line or a later terminal-mode change. `pane wait-output` searches the selected snapshot immediately, so output that already exists can match. Use `--match <text>` for a literal substring or `--regex <pattern>` for a Rust regular expression. Omitting `--timeout` allows an indefinite wait.

Use the read source that matches the task:

- `visible`: the currently rendered viewport.
- `recent`: recent rendered output, including soft wraps.
- `recent-unwrapped`: recent output with soft wraps joined; prefer it for logs and transcripts.
- `detection`: the plain-text bottom-buffer snapshot used for agent detection.

Use `--format ansi` when colors and terminal styling are evidence. Otherwise use text.

`--lines` asks Herdr for more rows from the pane's available screen and host scrollback. Alternate-screen rows do not enter ordinary host scrollback. For supported idle agents, Herdr can collect application-owned history and restore the viewport afterward, but not every application or response can be recovered this way.

If a larger recent read still does not reveal the completed response, ask the agent to write it as Markdown in a temporary directory and reply only with the file path, then read that file on the same machine. Use this only as a fallback; do not request file output in the initial prompt.

## Safety and coordination rules

- Use `--no-focus` for background work unless the user asked to switch context.
- Use `--current`, an explicit pane ID, or a unique agent name. Do not rely on another client's focused pane.
- Parse IDs from JSON responses. Do not derive them from sidebar order or examples.
- Do not close workspaces, tabs, panes, or sessions you did not create unless the user explicitly asked. Ordinary CLI/API closes do not inherit the TUI's last-pane confirmation. `workspace close --group` closes the primary workspace and its linked worktree workspaces; never add it merely to bypass `workspace_group_close_required`.
- Use `--trust-repository` only after the user has verified the repository. It grants per-request Git trust; it is not a routine retry for a failed worktree command.
- Client and server versions can differ after an update. Check `herdr status` before relying on new server features. A missing method is not permission to stop or upgrade a server.
- Never run `herdr server stop` from an active session unless the user explicitly intends to stop the server and its pane processes.
- Never kill the main Herdr process. Use named test sessions for experiments that need an isolated server.
- CLI server errors are JSON on stderr with exit status 1. CLI syntax errors exit with status 2.
