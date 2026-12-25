<div align="center">

![Agent Context](assets/git-profile/banner.svg)

[![Install](assets/git-profile/nav-1.svg)](#install) [![Commands](assets/git-profile/nav-2.svg)](#commands) [![Design](assets/git-profile/nav-3.svg)](#design)

</div>

# agent-context v1.3

English | [Română](README.ro.md)

Provider-neutral project continuity and recovery for Claude Code and Codex, plus manual handoff and
recovery for [Freebuff](#freebuff-no-hooks).

It keeps a small, bounded "what was I doing" record for each Git repository you work in, so a
new session (after `/clear`, a crash, a context-window rotation, or just opening a new terminal)
can pick up where the last one left off without re-reading the whole repo or guessing.

## Requirements

**The project you run this in must be a Git repository.** Rolling state is scoped by the exact
Git top-level directory (`git rev-parse --show-toplevel`), and the repository's identity is its
root commit hash (see Design) — that's how it tells one project apart from another and avoids
ever mixing up recovery state between them. Python >= 3.11 is expected (`tomllib`); on older
Pythons the manifest is silently ignored and `agent-context doctor` warns about it. If the
folder you're in doesn't have a `.git` directory yet, run:

```bash
git init
```

first, then `agent-context init`. Outside of any Git repository, most commands simply report
that there's nothing to do (see `agent-context recover --list`, which is explicitly safe to run
from anywhere).

## Design

- Identity is the repository's root commit hash (`git rev-list --max-parents=0 HEAD`), recorded
  in `.ai/project-context.toml` at `init` and verified by the hook when a session is created. It
  does not depend on any path, so it holds across machines, clones and `git worktree`s. A repo
  with no commits yet falls back to its directory name until the first commit. On a mismatch the
  hook does nothing.
- Opt-in: in a repository without `.ai/project-context.toml` the hook is a strict no-op (no card,
  no state written). Nothing is tracked until you run `agent-context init` there.
- One global router (`~/.local/bin/agent-context`); each project owns its own manifest and
  pointers under `.ai/` inside that project's repo.
- No daemon, no database, no LLM calls, no network access, no embeddings/RAG.
- Automatic rolling checkpoint: the prompt when you send it, material tool calls as they happen, the
  reply when the turn completes. A crash, `Ctrl+C` or power loss therefore keeps the last request; only
  the unfinished reply (and any handoff fields you had not written) are lost.
- The next session recovers the session that **worked last**, whether it was closed or not.
- Headless runs (`claude -p`, `codex exec`) go through the same hooks and count as sessions.
- Interruption / API-failure / pre-compact checkpointing where the harness exposes the event.
- `/clear` recovery through a SessionEnd -> SessionStart lineage handshake.
- Keeps the last 3 completed turn pairs per live session, and the last 5 material session
  archives per repository — everything else is pruned automatically.
- The full provider transcript is only ever referenced by path, never loaded automatically.
- Explicit, opt-in durable handoff: nothing is written there without an `agent-context handoff` call.
  Each agent has its own file, `HANDOFF.claude.md` / `HANDOFF.codex.md` / `HANDOFF.freebuff.md`, written at once, so agents
  never block or overwrite each other. The start card follows the newest one (by the date inside the
  file) and lists the other agent's open *Waiting on user* items until a session that started after
  them has handed off. With two windows of the same agent, the later write wins and is told which
  waiting items it replaced. A legacy `HANDOFF.md` is still read.
- Concurrent sessions in the same repo never share one rolling state file.

## Commands

```bash
agent-context init
agent-context doctor
agent-context doctor --all-projects
agent-context recover                  # the same card a new session gets
agent-context recover --list
agent-context recover --session <id>   # one session in full
agent-context handoff --harness claude|codex|freebuff --mode rotate --objective ... --next-action ... \
    [--waiting-on ...] [--decisions ...] [--deployed ...]     # the last three can be repeated
agent-context dump --on|--off|--show|--clear
agent-context init --no-commit-handoff
agent-context uninstall-hooks --harness all [--dry-run]
agent-context acknowledge --status accepted|rejected|needs-clarification
agent-context install-hooks --harness all
agent-context set-default-format --format md|yaml
```

Claude Code explicit handoff: `/handoff`

Codex explicit handoff: `$handoff`

Freebuff explicit handoff: `/handoff`

The handoff fields come from the agent, not from git or from a model inside `agent-context`. The
`handoff` skills give the agent a template with all five flags; if `--waiting-on`, `--decisions` or
`--deployed` are left out, the command prints a `Missing:` line so the agent can run it again.

## Upgrading

Pull, re-run `./install.sh`, then run `agent-context init` once in each initialized project (it updates
`.gitignore` and the managed `AGENTS.md` block). Restart open Claude Code / Codex sessions so they load
the new skill.

## Install

```bash
./install.sh [--claude|--codex|--both] [--md|--yaml]
```

- `--claude` / `--codex` / `--both` (default `--both`): which harness integration (skill file +
  hooks) to install. Restricting to one harness does not touch the other's skill directory or
  hook config at all.
- `--md` (default) / `--yaml`: the default `[handoff].format` written into
  `.ai/project-context.toml` by `agent-context init` for projects that don't already have a
  manifest. Already-initialized projects keep whatever format they were set up with; change a
  single project's format by hand-editing its manifest (`format = "yaml"`) or setting
  `AGENT_CONTEXT_FORMAT=yaml` in that project's environment.

`install.sh --dry-run` prints exactly what would be touched and changes nothing.

What `install.sh` touches (and nothing else): `~/.local/bin/agent-context`; the `handoff` skill file
under `~/.claude/skills/handoff/` and/or `~/.codex/skills/handoff/`; the hook entries in
`~/.claude/settings.json` and/or `~/.codex/hooks.json` (merged — other tools' hooks are kept);
`<state dir>/config.json` (default format). Every existing file that gets changed is first copied to a
timestamped backup next to it (`*.backup-<ts>`, `*.agent-context-backup-<ts>`).

Rollback / removal: `./install.sh --uninstall [--claude|--codex|--both] [--dry-run]` removes only the
agent-context hook handlers, the skill file (only if you have not edited it) and the binary; session
state under `~/.local/state/agent-context` is kept unless you add `--purge-state`. To restore a
settings file exactly, copy its `*.agent-context-backup-<ts>` back over it.

Codex non-managed hooks require review/trust through `/hooks` before they run.

## Freebuff (no hooks)

```bash
./install.sh --claude        # or --codex / --both: installs the agent-context binary from this version
./install.sh --freebuff      # copies only the skill to ~/.agents/skills/handoff/SKILL.md
```

`--freebuff` writes nothing else: `~/.agents/hooks.json` and the `mcp.json` files are never read or
written.

Then, in Freebuff Desktop, use **Install skill** and give it `~/.agents/skills/handoff/SKILL.md`: on
0.0.212 the skill did not appear in the list until this was done. Repeat it after updating the skill
(not checked whether Freebuff keeps its own copy).

It warns if the installed binary is too old for `--harness freebuff`. Remove it with
`./install.sh --freebuff --uninstall`.

**What works**

- `/handoff` writes `.ai/state/HANDOFF.freebuff.md` (session id generated locally). The project
  must already have been set up with `agent-context init`.
- `agent-context recover` prints the same card Claude Code and Codex get at session start, including
  their open *Waiting on user* items. The skill runs it once per chat; you can also ask the agent to.
- Claude Code and Codex see the Freebuff handoff on their start card. As between those two, a session
  that started after it and then hands off is considered to have seen it: include what is still open.

**What does not work**

- No automatic card at the start of a chat.
- No checkpoint or archive on `/clear`, a new chat or a crash: what you did not hand off is not saved.
- No event journal, so no claim check, no *Last request* / *Last reply* and nothing in `recover --list`.
- A second Freebuff handoff replaces the first one; it lists the waiting items it dropped.

**Why no hooks are installed.** Measured on Freebuff Desktop 0.0.212 (Linux): hooks are read from
`~/.agents/hooks.json`, which is global to all projects; only `PreToolUse` and `PostToolUse` run (no
session start/stop or prompt events); the payload has no `session_id` or `transcript_path`; and exit
code 2 in `PreToolUse` blocks the tool. That gives little to record, and one faulty hook would block
Freebuff everywhere.

**Skill name.** Freebuff also reads `~/.claude/skills`, where the Claude Code skill is called
`handoff` too. In the Codebuff SDK source `~/.agents/skills` wins over `~/.claude/skills`, and a
project skill wins over both; this was not checked in Freebuff Desktop. A correct run ends with
`HANDOFF.freebuff.md`.

## Project onboarding

```bash
cd /path/to/your-repo   # must already be (or become) a Git repository — see Requirements above
agent-context init
agent-context doctor
```

`init` is idempotent. It creates or safely augments, inside that repo only:

- `AGENTS.md` — a short identity guard (no absolute paths) plus a continuity block, appended
  without disturbing any existing content. This is what Codex reads.
- `CLAUDE.md` — Claude Code reads `CLAUDE.md`, not `AGENTS.md`, so `init` makes sure it contains the
  line `@AGENTS.md` (creating a minimal file if missing, appending the line if absent; existing
  content, line endings and file mode are preserved). Note that this loads `AGENTS.md` into
  Claude's context at every start; recovery by the hook works regardless of this line.
- `.ai/project-context.toml` — the project's manifest (format, root commit hash, pointers,
  retention, `[handoff] commit`).
- `.ai/PROJECT.md` — a one-page identity summary.
- `.ai/state/HANDOFF.claude.md`, `HANDOFF.codex.md` — the durable handoffs, written by explicit `handoff`
  calls (`HANDOFF.md` is the placeholder / legacy file).
- `.gitignore` — gets `.ai/state/*` (local files) and `!.ai/state/HANDOFF*.md` entries; see the next section.

The global harness integrations (hooks, skill files) are installed once, machine-wide, by
`install.sh`; they are not copied into every project.

## The handoff goes to GitHub when you push

By default (`[handoff] commit = true` in the manifest) the `.ai/state/HANDOFF*.md` files and
`.ai/project-context.toml` are **tracked by git**, so the handoff travels between machines with the
repository. `agent-context` itself never runs `git add`, `git commit` or `git push` — you commit
when you want. But once you commit and push, the handoff **is on the remote**.

- Do not put secrets in the handoff. Known secret shapes are redacted on write, and
  `agent-context doctor` warns if a `HANDOFF*.md` file still contains secret-shaped text, but that is a
  safety net, not a guarantee. Read it before you push.
- The handoff carries only portable identifiers (repository name, branch, HEAD hash, session id).
  Local paths, `$HOME` and the host name are stripped before writing, and the transcript path is
  kept only in local state (`agent-context recover --session <id>` prints it on your terminal). Free text you or the
  agent put in `--objective`/`--next-action`/`--note` is scrubbed the same way.
- **To stop it** (public or sensitive repositories): set `commit = false` under `[handoff]` in
  `.ai/project-context.toml` (or run `agent-context init --no-commit-handoff` on a new repo) and
  re-run `agent-context init`: the `HANDOFF*.md` files are added to `.gitignore`. If they were already committed,
  remove them from the index yourself (`git rm --cached '.ai/state/HANDOFF*.md'`) — `doctor` warns about
  that case — and rewrite history if it ever held something sensitive.
- Rolling per-turn state (prompts, replies, tool hints) is never in the repo: it lives under
  `~/.local/state/agent-context/` with private permissions (directories 0700, files 0600).

## Event journal (always on, no content)

For every hook event of an initialised project, `agent-context` appends one line to
`~/.local/state/agent-context/events.jsonl` (0600, newest 300 lines): event name, millisecond
timestamp, agent (`claude`/`codex`) and the **names** of the payload's top-level fields — never values.
No git calls; errors are ignored. `agent-context doctor` reads it and prints
`WARN <agent> <event>: payload lacks <field> …` when a field the code relies on (e.g. `prompt` for
`UserPromptSubmit`, `last_assistant_message` for `Stop`, `reason` for `SessionEnd`) is missing from
recent events — the early signal that an agent update changed its hook payload. Events from
repositories without `.ai/project-context.toml` are not journaled (the hook stays a strict no-op).

## Opt-in raw payload dump (debugging)

Off by default. To see exactly what Claude Code / Codex send to the hook (field names, event order at
`/clear`), start the agent with `AGENT_CONTEXT_DUMP=1` in its environment:

```bash
AGENT_CONTEXT_DUMP=1 claude        # or: AGENT_CONTEXT_DUMP=1 codex
agent-context dump --show          # one JSON object per line: ts (ms), event, agent, raw payload
agent-context dump --clear         # delete it
```

Codex does not pass the environment variable to its hooks. Use the flag instead (it works for both
agents): `agent-context dump --on`, then `agent-context dump --off`. The flag also switches itself
off after 24 h or 200 recorded events.

- Written to `~/.local/state/agent-context/payload-dump.jsonl` (0600), **never** inside the project,
  never committed. Only initialised projects are recorded. No extra git calls.
- Capped to the newest 200 events and **auto-deleted after 24 h** (older entries are dropped on the next
  event or `dump --show`; a stale file is removed even when the variable is no longer set).
  Payloads over ~100 KB are truncated.
- Any error while dumping is ignored (the hook never fails because of it).
- **Warning: the dump is raw.** It contains your prompts, the agent's replies and tool output, and
  is *not* redacted. Run `agent-context dump --clear` as soon as the test is over.

## Retention defaults

- 3 completed turn pairs per live session.
- 5 material session archives per repository.
- The start card is a *map*, not a copy of the handoff: repo, branch, HEAD, **save type** (`handoff scris de agent` /
  `salvare automata (fara Waiting/Decisions)` / `nicio salvare anterioara`), *Waiting on user*, *Also waiting
  on user* (the other agent) and *Next action* when specified, the last or unfinished request and the last
  reply (the `/handoff` command itself is skipped), the handoff and archive paths, and
  `agent-context recover`. Target ≈2,000 characters (it shrinks its own free-text parts to fit), hard cap
  8,000. The `@AGENTS.md` block it relies on is about 1,100 characters.
- Full transcript: path pointer only, never auto-loaded.

## Secret redaction

Applied in three places: every state write (prompts, assistant turns, tool-call hints, error text,
dirty-file lines, `--objective`/`--next-action`/`--note` and the other handoff fields), the
generation of the handoff files and `.ai/PROJECT.md`, and `agent-context doctor`, which prints a `WARN`
for each committed file (`HANDOFF*.md`, `.ai/PROJECT.md`, the manifest, `AGENTS.md`, `CLAUDE.md`)
that contains secret-shaped text. The value is replaced with a `[REDACTED:...]` marker. Recognised:

- JSON `"token"`, `"api_key"`, `"password"`, `"secret"`, `"authorization"` values (also `access_token` etc.)
- generic `KEY=VALUE` / `KEY: VALUE` credentials, `user:pass@host` URLs
- Anthropic `sk-ant-`, OpenAI-style `sk-`, Google `AIza`, Telegram bot tokens
- GitHub `ghp_`/`github_pat_`, AWS `AKIA`, Slack `xox*`, JWTs, PEM private-key blocks
- `Authorization: Bearer …`, cookie headers, `curl -u user:password`, `sshpass -p password`

Git hashes and session ids are not matched. This is a mechanical safety net based on known shapes:
a password written in plain prose, or an unknown token format, goes through. Do not paste secrets,
and read the handoff files before you push. The opt-in payload dump is *not* redacted.

## Suggested skills

Every handoff ends with a short "suggested skills for next session" section, inferred from
keywords in the objective/next-action/note (tests → run the suite first, PR/review →
`code-review`, deploy → verify in the running app, secrets/security → `security-review`,
charts → `dataviz`, hooks/settings → config tooling), falling back to an explicit "none
inferred" line rather than guessing something specific.

## Partial-failure recovery

Multi-step checkpoint writes (archiving a session, saving a handoff) record a small intent
journal before the first file changes and clear it after the last step completes. If the
process is interrupted mid-write, `agent-context doctor` reports the stale journal, and the
next `SessionStart` in that repository heals it automatically — resuming the remaining steps
so nothing is left individually-intact-but-collectively-inconsistent.

## Claim checking

A narrow, mechanical check — not a general prose verifier — for two specific, commonly
mechanically-checkable claims: "tests pass" and "committed". "Committed" is checked by
comparing the repo's HEAD at session start vs. now; "tests pass" is checked against this
session's own recorded tool-call log for a matching test-runner command (and its recorded
result, when the harness reports one). A mismatch is appended to the handoff under a
"Claim check" section instead of being silently trusted.

## Acknowledge step

`agent-context acknowledge --status accepted|rejected|needs-clarification` is optional bookkeeping:
it appends a line to a per-repo `acknowledgements.jsonl` and nothing reads it back. The start card
does not ask for it (in Codex it would need an approval, because the sandbox cannot write state).

## Fail-open by design

`agent-context` registers no `PreToolUse` hook on either harness, so it structurally cannot
block a tool call regardless of its own exit code. The `hook` subcommand's entrypoint also
catches any internal exception and always exits 0, so a bug in this tool never blocks normal
Claude Code or Codex operation.

## YAML format option

`[handoff] format = "yaml"` (or `AGENT_CONTEXT_FORMAT=yaml`, or `install.sh --yaml` to make it
the default for newly-initialized projects) switches checkpoint/handoff files to a flat,
hand-emitted YAML representation instead of Markdown. No YAML parser is added as a dependency —
the machine state stays JSON (a strict YAML subset); only the human-facing handoff/checkpoint
text is emitted as YAML.

Measured on six real handoffs (`tiktoken`, cl100k_base), YAML took **more** tokens than Markdown
(+4.6% to +9.9%), so Markdown stays the default.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

MIT — see `LICENSE`.
