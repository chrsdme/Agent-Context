#!/usr/bin/env bash
set -euo pipefail
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
TARGET="$BIN_DIR/agent-context"

HARNESS="both"
FORMAT="md"
DRY=0
UNINSTALL=0
PURGE=0
STATE_DIR="${AGENT_CONTEXT_STATE_DIR:-$HOME/.local/state/agent-context}"
TS="$(date +%Y%m%d-%H%M%S)"
for arg in "$@"; do
  case "$arg" in
    --claude) HARNESS="claude" ;;
    --codex) HARNESS="codex" ;;
    --both) HARNESS="both" ;;
    --freebuff) HARNESS="freebuff" ;;
    --yaml) FORMAT="yaml" ;;
    --md) FORMAT="md" ;;
    --dry-run) DRY=1 ;;
    --uninstall) UNINSTALL=1 ;;
    --purge-state) PURGE=1 ;;
    -h|--help)
      cat <<'USAGE'
Usage: install.sh [--claude|--codex|--both] [--md|--yaml] [--dry-run]
       install.sh --uninstall [--claude|--codex|--both] [--purge-state] [--dry-run]
       install.sh --freebuff [--uninstall] [--dry-run]

  --claude   install the Claude Code integration only (skill + hooks)
  --codex    install the Codex integration only (skill + hooks)
  --both     install both (default)
  --freebuff copy (or with --uninstall remove) ONLY the Freebuff skill, to
             ~/.agents/skills/handoff/SKILL.md. No hooks, no binary, no config:
             hooks.json and mcp.json are never read or written. The agent-context
             binary must already be installed from this version (--claude/--codex/--both).

  --md       new projects default to Markdown handoffs/checkpoints (default)
  --yaml     new projects default to YAML handoffs/checkpoints

  --dry-run  print what would be touched; change nothing
  --uninstall  remove the agent-context hooks (other tools' hooks stay), the skill
             file (only if unmodified) and the binary. Session state under
             ~/.local/state/agent-context is kept unless --purge-state is given.
             Rollback of a settings file: copy back its *.agent-context-backup-<ts>.

Every file that already exists and is about to be changed gets a timestamped backup first:
  ~/.local/bin/agent-context.backup-<ts>
  ~/.claude/skills/handoff/SKILL.md.backup-<ts>, ~/.codex/skills/handoff/SKILL.md.backup-<ts>
  ~/.claude/settings.json.agent-context-backup-<ts>, ~/.codex/hooks.json.agent-context-backup-<ts>

The format flag only sets the default used by `agent-context init` for
projects that don't already have a manifest; any already-initialized
project keeps whatever [handoff].format it already has.
USAGE
      exit 0
      ;;
    *)
      echo "Unknown option: $arg (see --help)" >&2
      exit 2
      ;;
  esac
done

want_claude() { [ "$HARNESS" = "claude" ] || [ "$HARNESS" = "both" ]; }
want_codex() { [ "$HARNESS" = "codex" ] || [ "$HARNESS" = "both" ]; }
HOOK_H="$HARNESS"; [ "$HARNESS" = "both" ] && HOOK_H="all"
FB_DIR="$HOME/.agents/skills/handoff"
FB_SRC="$SRC_DIR/skills/freebuff-handoff/SKILL.md"

install_skill() { # install_skill <src> <dest-dir>
  local dest="$2/SKILL.md"
  if [ -e "$dest" ] && ! cmp -s "$1" "$dest"; then
    cp -p "$dest" "${dest}.backup-${TS}"; echo "Backed up existing $dest to ${dest}.backup-${TS}"
  fi
  mkdir -p "$2"; install -m 0644 "$1" "$dest"
}
remove_skill() { # remove_skill <src> <dest-dir>: only if it is still our unmodified file
  local dest="$2/SKILL.md"
  [ -e "$dest" ] || return 0
  if cmp -s "$1" "$dest"; then rm -f "$dest"; rmdir "$2" 2>/dev/null || true; echo "Removed $dest"
  else echo "Left $dest in place (modified since install)"; fi
}

if [ "$HARNESS" = "freebuff" ]; then
  [ "$PURGE" = "0" ] || { echo "--purge-state does not apply to --freebuff" >&2; exit 2; }
  if [ "$UNINSTALL" = "1" ]; then
    if [ "$DRY" = "1" ]; then echo "Would remove (if unmodified): $FB_DIR/SKILL.md"; else remove_skill "$FB_SRC" "$FB_DIR"; fi
    exit 0
  fi
  if [ "$DRY" = "1" ]; then
    echo "DRY RUN — nothing will be changed. install.sh would:"
    if [ ! -e "$FB_DIR/SKILL.md" ]; then echo "  write   $FB_DIR/SKILL.md  (new file)"
    elif cmp -s "$FB_SRC" "$FB_DIR/SKILL.md"; then echo "  nothing: $FB_DIR/SKILL.md is already up to date"
    else echo "  write   $FB_DIR/SKILL.md  (existing file backed up to SKILL.md.backup-<ts>)"; fi
  else
    install_skill "$FB_SRC" "$FB_DIR"
    echo "Installed the Freebuff skill: $FB_DIR/SKILL.md (nothing else was changed)"
  fi
  "$TARGET" handoff --help 2>/dev/null | grep -q freebuff || echo "WARNING: $TARGET is missing or too old for --harness freebuff; the skill will not work until it is updated."
  exit 0
fi

if [ "$UNINSTALL" = "1" ]; then
  EXTRA=""; [ "$DRY" = "1" ] && EXTRA="--dry-run"
  PY="$TARGET"; [ -x "$PY" ] || PY="$SRC_DIR/bin/agent-context"
  "$PY" uninstall-hooks --harness "$HOOK_H" $EXTRA
  if [ "$DRY" = "1" ]; then
    echo "Would remove: $TARGET"; want_claude && echo "Would remove (if unmodified): $HOME/.claude/skills/handoff/SKILL.md"
    want_codex && echo "Would remove (if unmodified): $HOME/.codex/skills/handoff/SKILL.md"
    [ "$PURGE" = "1" ] && echo "Would delete state dir: $STATE_DIR" || echo "State kept: $STATE_DIR"
    exit 0
  fi
  want_claude && remove_skill "$SRC_DIR/skills/claude-handoff/SKILL.md" "$HOME/.claude/skills/handoff"
  want_codex && remove_skill "$SRC_DIR/skills/codex-handoff/SKILL.md" "$HOME/.codex/skills/handoff"
  if [ "$HARNESS" = "both" ] && [ -e "$TARGET" ]; then rm -f "$TARGET"; echo "Removed $TARGET"; fi
  if [ "$PURGE" = "1" ]; then rm -rf "$STATE_DIR"; echo "Deleted state dir $STATE_DIR"; else echo "State kept: $STATE_DIR"; fi
  echo "Uninstalled. Backups (*.backup-*, *.agent-context-backup-*) were left next to the files."
  exit 0
fi

if [ "$DRY" = "1" ]; then
  echo "DRY RUN — nothing will be changed. install.sh would:"
  echo "  write   $TARGET$([ -e "$TARGET" ] && echo "  (existing file backed up to ${TARGET}.backup-<ts>)")"
  want_claude && echo "  write   $HOME/.claude/skills/handoff/SKILL.md  (existing different file backed up first)"
  want_codex && echo "  write   $HOME/.codex/skills/handoff/SKILL.md  (existing different file backed up first)"
  echo "  write   $STATE_DIR/config.json  (default_format=$FORMAT)"
  python3 "$SRC_DIR/bin/agent-context" install-hooks --harness "$HOOK_H" --dry-run
  exit 0
fi

mkdir -p "$BIN_DIR"
if [ -e "$TARGET" ]; then
  cp -p "$TARGET" "${TARGET}.backup-${TS}"
  echo "Backed up existing agent-context to ${TARGET}.backup-${TS}"
fi
install -m 0755 "$SRC_DIR/bin/agent-context" "$TARGET"

want_claude && install_skill "$SRC_DIR/skills/claude-handoff/SKILL.md" "$HOME/.claude/skills/handoff"
want_codex && install_skill "$SRC_DIR/skills/codex-handoff/SKILL.md" "$HOME/.codex/skills/handoff"

"$TARGET" set-default-format --format "$FORMAT"

if [ "$HARNESS" = "both" ]; then
  "$TARGET" install-hooks --harness all
else
  "$TARGET" install-hooks --harness "$HARNESS"
fi

cat <<MSG

Installed agent-context.
  Harness installed: $HARNESS
  Default handoff/checkpoint format for newly-initialized projects: $FORMAT

IMPORTANT:
  1. In Codex, open /hooks and review/trust the new agent-context entries.
  2. Any other tool's existing hooks in these config files are left in place untouched.

Initialize a repository with:
  cd /path/to/repo
  agent-context init
  agent-context doctor
MSG
