# Changelog

## Unreleased — Freebuff adapter v0 (no hooks)

- Fix: the start card no longer asks for the workstream when a durable handoff exists but no
  predecessor session does; it says to continue from that file. Re-run `init` to update the `AGENTS.md` block.
- `--harness freebuff` for `handoff`, `recover` and `acknowledge`: writes `HANDOFF.freebuff.md` with a
  locally generated session id; no session state and no hooks. Refused without a matching manifest.
- New Freebuff `handoff` skill; `install.sh --freebuff [--uninstall] [--dry-run]` copies only that file.
- `doctor` shows a Freebuff section when the skill is installed.
- **Behaviour change:** `recover` without `--session` now prints the start card (it used to print one
  session in full; use `recover --session <id>` for that, including the local transcript path).
- Existing projects get `!.ai/state/HANDOFF.freebuff.md` in `.gitignore` at the next `init` or
  `handoff` (`commit = true`). Re-run `init` to update the `AGENTS.md` block.

## v1.3 — hardening

Fixes after the real-session test
- `recover --session` no longer shows the empty state a resume creates instead of the archived content.
- With an unfinished request, the card labels the earlier reply `Reply to the previous request`.
- A session that ended without `SessionEnd` (crash, power loss) was ignored by the card after 5 minutes,
  in favour of an older archived one. The card now picks the session that worked last, open or archived.
- `handoff` prints a `Missing:` line when `--waiting-on` / `--decisions` / `--deployed` were omitted and no
  earlier value exists; both `SKILL.md` files now give a command template with all five flags and an example.
- `--waiting-on` and `--deployed` can be repeated (as `--decisions`); the 3/2 line caps apply to the
  combined list.
- **One durable handoff per agent** (`HANDOFF.claude.md`, `HANDOFF.codex.md`) replaces the single
  promoted file: no blocking between sessions, no pending handoff, no promotion at `SessionEnd`;
  `--force-promote` is accepted and ignored. The card follows the newest file and keeps the other agent's
  open *Waiting on user* items visible. Re-run `agent-context init` in existing projects (`.gitignore`,
  `AGENTS.md`); the first `handoff` repairs `.gitignore` by itself.
- *Last request* on the start card skips `/handoff` / `$handoff`.
- The card no longer asks to run `acknowledge` (bookkeeping only; the command still works).
- `agent-context dump --on|--off`: flag file in state, for Codex, which does not pass
  `AGENT_CONTEXT_DUMP` to hooks; switches off after 24 h or 200 events.

Behaviour changes
- **Hook is opt-in.** Without `.ai/project-context.toml` the hook emits nothing and writes nothing.
- **Identity = root commit hash** (`root_commits` in the manifest, intersection match; name fallback for
  repos without commits). Checked once, when a session is created — no extra git call per event.
  Absolute paths removed from `AGENTS.md` and `.ai/PROJECT.md`; mismatch => the hook does nothing.
  A durable handoff whose HEAD is not on the current line of history (unknown object or diverged) is
  ignored by the start card.
- **Stale sessions are archived, not deleted** (>24 h, any recoverable session, same criterion as
  `archive_session`).
- **Handoff tracked by git by default** (`[handoff] commit = true`). `init` adds `.ai/state/*` and
  `!.ai/state/HANDOFF*.md` to `.gitignore`; `commit = false` also ignores the handoff files
  (`init --no-commit-handoff`). The hook never runs `git add/commit/push`. `doctor` warns on
  secret-shaped text in `HANDOFF.md` and on `commit = false` + tracked file (and `commit = true` + ignored).
- **Handoff fields**: `--waiting-on` (3 lines), `--decisions` (last 5, one line each), `--deployed`
  (2 lines); omitted => `nespecificat`. 
- **Claim checker** recognises `unittest`, `node --test`, `python -m pytest`, `bash|sh tests/*.sh`.
- **`CLAUDE.md`** gets the line `@AGENTS.md` (created if missing, appended if absent; idempotent; line
  endings and mode preserved).
- **State is private**: directories 0700, files 0600; a one-time sweep fixes archives from older versions.
- git calls run with `core.fsmonitor=false`; `doctor` warns when `tomllib` is unavailable;
  `BrokenPipe` (`recover --list | head`) is silent.
- **No machine-specific text in committed files**: `HANDOFF.md` (md and yaml) keeps repo *name*, branch,
  HEAD and session id; repo path, `$HOME`, `/home/<user>`, `/Users/<user>`, `/root` and the host name are
  replaced by `<repo>`, `~`, `<host>`; the "Full source session" transcript path is no longer written
  (it stays in local state and in `agent-context recover` output).
- **Opt-in payload dump**: `AGENT_CONTEXT_DUMP=1` records each hook event's raw payload (ms timestamp,
  event, agent) in `payload-dump.jsonl` in the state dir (0600, newest 200). `agent-context dump
  --show|--clear`. Fail-open, no git calls, nothing without the variable.
- **Event journal** (always on, content-free): `events.jsonl` (0600, last 300) with event, ms timestamp,
  agent and payload field *names*; `doctor` WARNs per agent/event when an expected field is missing.
  The raw dump now also auto-deletes after 24 h.
- **Start card as a map** (≈2,000 chars target, 8,000 hard cap): repo, branch, HEAD, *Save type*
  (`handoff scris de agent` / `salvare automata (fara Waiting/Decisions)` / `nicio salvare anterioara`),
  *Waiting on user* and *Next action* inline when specified, two status lines, paths to `HANDOFF.md` and the
  archive, `agent-context recover`. No handoff excerpt any more. The managed `AGENTS.md` blocks (loaded on
  every start through `@AGENTS.md`) went from ≈1,860 to ≈1,000 characters.
- `install.sh`: timestamped backup of overwritten skill files (hook configs and the binary already had
  one), `--dry-run`, `--uninstall [--purge-state]`; new `agent-context uninstall-hooks`.

- **Extended redaction** (state writes, `HANDOFF.md`/`PROJECT.md` generation, `doctor`): JSON
  `"token"`/`"api_key"`/`"password"` values, `sk-ant-`, `sk-`, `AIza`, Telegram bot tokens, `curl -u`,
  `sshpass -p`. `Authorization: Bearer` is now masked for short tokens too; a quote around a masked
  `KEY=VALUE` survives. Generated files are redacted as a whole, text is redacted before truncation, and
  `doctor` checks every committed file (`HANDOFF.md`, `PROJECT.md`, manifest, `AGENTS.md`, `CLAUDE.md`).

Deferred: native Windows, Romanian claim patterns.

## v1.2
Secret redaction on every checkpoint/handoff write; suggested-skills section; partial-failure journal
with self-healing; narrow claim-checker ("tests pass"/"committed"); acknowledge step; YAML format
option; `install.sh --claude/--codex/--both` and `--md/--yaml`.

## v1.1
Retains any session with a prompt, completed turn, material tool event, failure or promoted handoff;
fixed a one-turn `/clear` recovery loss; `recover --list` safe outside a repo; managed `AGENTS.md`
blocks preserve mode and line endings; Codex `SessionEnd`/`Interrupt` timeouts normalised to 3 s;
no-predecessor card forbids broad rediscovery.
