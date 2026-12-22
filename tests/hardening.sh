# v1.3 hardening scenarios. Sourced by selftest.sh (uses its $AC, $TMP, $HOME, $ROOT_DIR).
# Every scenario runs on the temporary HOME / state dir of selftest.sh; nothing real is touched.
mkrepo() { # mkrepo <dir> [seed] : git repo with one commit (seed makes the root hash unique)
  mkdir -p "$1"; git -C "$1" init -q; git -C "$1" config user.email test@example.com; git -C "$1" config user.name Test
  printf 'h-%s-%s\n' "${2:-$1}" "$RANDOM" > "$1/h.txt"; git -C "$1" add h.txt; git -C "$1" commit -qm init
}
hk() { # hk <repo> <harness> <event> <sid> [extra-jq-json]
  jq -nc --arg cwd "$1" --arg sid "$4" --arg ev "$3" --argjson x "${5:-{\}}" '{hook_event_name:$ev,cwd:$cwd,session_id:$sid}+$x' | "$AC" hook --harness "$2"
}
HPASS=()
hpass() { HPASS+=("$1"); }

# ---- P1.1 opt-in: no manifest => hook is a strict no-op ----
NOINIT="$TMP/noinit"; mkrepo "$NOINIT"
HSTATE_BEFORE="$(find "$AGENT_CONTEXT_STATE_DIR" -type f 2>/dev/null | sort | md5sum)"
test "$(hk "$NOINIT" claude SessionStart n1 '{"source":"startup"}')" = '{}'
test "$(hk "$NOINIT" claude UserPromptSubmit n1 '{"prompt":"secret-ish prompt NOINIT"}')" = '{}'
test "$(hk "$NOINIT" claude Stop n1 '{"last_assistant_message":"answer NOINIT"}')" = '{}'
test "$(find "$AGENT_CONTEXT_STATE_DIR" -type f 2>/dev/null | sort | md5sum)" = "$HSTATE_BEFORE"
assert_no_match -rq 'NOINIT' "$AGENT_CONTEXT_STATE_DIR"
test ! -e "$NOINIT/.ai"
# Negative control: after init the same repo gets a card and state.
"$AC" init --repo "$NOINIT" --project noinit-now >/dev/null
hk "$NOINIT" claude SessionStart n2 '{"source":"startup"}' | jq -e '.hookSpecificOutput.hookEventName=="SessionStart"' >/dev/null
hk "$NOINIT" claude UserPromptSubmit n2 '{"prompt":"now tracked INITED"}' >/dev/null
grep -rq 'now tracked INITED' "$AGENT_CONTEXT_STATE_DIR"
hpass 'opt-in: hook is a no-op without .ai/project-context.toml (no card, no state), active after init'

# ---- P1.2 identity = root commit hash (portable, worktree-safe, no absolute path in AGENTS.md) ----
IDR="$TMP/idrepo"; mkrepo "$IDR"
"$AC" init --repo "$IDR" --project idproj >/dev/null
ROOT_H="$(git -C "$IDR" rev-list --max-parents=0 HEAD)"
grep -q "^root_commits = \[\"$ROOT_H\"\]" "$IDR/.ai/project-context.toml"
assert_no_match -qF "$IDR" "$IDR/AGENTS.md"
assert_no_match -qF "$IDR" "$IDR/.ai/PROJECT.md"
grep -q 'root commit hash' "$IDR/AGENTS.md"
# re-init is idempotent: still exactly one root_commits line.
"$AC" init --repo "$IDR" --project idproj >/dev/null
test "$(grep -c '^root_commits' "$IDR/.ai/project-context.toml")" = 1
git -C "$IDR" add -A; git -C "$IDR" commit -qm "ctx"
# Worktree: different path, same identity -> hook active (card + state).
IDWT="$TMP/idrepo-wt"; git -C "$IDR" worktree add -q "$IDWT" -b wt-branch
hk "$IDWT" claude SessionStart wt1 '{"source":"startup"}' | jq -e '.hookSpecificOutput.additionalContext|contains("PROJECT RECOVERY CONTEXT")' >/dev/null
test "$(find "$AGENT_CONTEXT_STATE_DIR/repos" -name state.json -path '*wt1*' | wc -l)" = 1
# Clone at another path: also matches.
git clone -q "$IDR" "$TMP/idrepo-clone"
hk "$TMP/idrepo-clone" claude SessionStart cl1 '{"source":"startup"}' | jq -e '.hookSpecificOutput.hookEventName=="SessionStart"' >/dev/null
# Negative: the manifest copied into an unrelated repo (other root commit) -> strict no-op.
OTHER="$TMP/idother"; mkrepo "$OTHER"; printf 'zz\n' > "$OTHER/zz"; git -C "$OTHER" add zz; git -C "$OTHER" commit -qm two
mkdir -p "$OTHER/.ai"; cp "$IDR/.ai/project-context.toml" "$OTHER/.ai/"
test "$(hk "$OTHER" claude SessionStart ot1 '{"source":"startup"}')" = '{}'
test "$(hk "$OTHER" claude UserPromptSubmit ot1 '{"prompt":"MISMATCH-PROMPT"}')" = '{}'
assert_no_match -rq 'MISMATCH-PROMPT' "$AGENT_CONTEXT_STATE_DIR"
# Repo without any commit: name fallback. Same name works; copied manifest into a differently-named repo is a no-op.
NC="$TMP/nocommit"; mkdir -p "$NC"; git -C "$NC" init -q
"$AC" init --repo "$NC" --project nc >/dev/null
grep -q '^root_commits = \[\]' "$NC/.ai/project-context.toml"; grep -q '^repo_name = "nocommit"' "$NC/.ai/project-context.toml"
hk "$NC" claude SessionStart nc1 '{"source":"startup"}' | jq -e '.hookSpecificOutput.hookEventName=="SessionStart"' >/dev/null
NC2="$TMP/nocommit-other"; mkdir -p "$NC2/.ai"; git -C "$NC2" init -q; cp "$NC/.ai/project-context.toml" "$NC2/.ai/"
test "$(hk "$NC2" claude SessionStart nc2 '{"source":"startup"}')" = '{}'
# Legacy v1.2 manifest (no root_commits): accepted unverified, and re-init upgrades it in place.
LEG="$TMP/legacy"; mkrepo "$LEG"; mkdir -p "$LEG/.ai/state"
printf 'version = 1\nproject = "legacy"\nmax_context_chars = 8000\n\n[handoff]\npath = ".ai/state/HANDOFF.md"\nformat = "md"\n' > "$LEG/.ai/project-context.toml"
hk "$LEG" claude SessionStart lg1 '{"source":"startup"}' | jq -e '.hookSpecificOutput.hookEventName=="SessionStart"' >/dev/null
LEGOUT="$("$AC" doctor --repo "$LEG" || true)"; grep -q 'WARN Root commit identity' <<<"$LEGOUT"
"$AC" init --repo "$LEG" >/dev/null
grep -q '^root_commits = \["' "$LEG/.ai/project-context.toml"
LEGOUT="$("$AC" doctor --repo "$LEG" || true)"; grep -q 'PASS Root commit identity' <<<"$LEGOUT"
# Branch kinship: durable handoff excerpt shown on the same line of history, suppressed for foreign/diverged HEADs.
KR="$TMP/kin"; mkrepo "$KR"; "$AC" init --repo "$KR" --project kin >/dev/null
printf 'a\n' > "$KR/a"; git -C "$KR" add a; git -C "$KR" commit -qm second
PARENT="$(git -C "$KR" rev-parse HEAD~1)"
git -C "$KR" checkout -q -b side HEAD~1; printf 'd\n' > "$KR/d"; git -C "$KR" add d; git -C "$KR" commit -qm diverge; DIV="$(git -C "$KR" rev-parse HEAD)"; git -C "$KR" checkout -q -
FOREIGN="$(git -C "$OTHER" rev-parse HEAD)"
card() { printf '# Session Handoff\n\n- HEAD: `%s`\n\n## Objective\n\nobjective\n\n## Next action\n\nKINMARK next\n' "$1" > "$KR/.ai/state/HANDOFF.md"; hk "$KR" claude SessionStart "k$2" '{"source":"startup"}' | jq -r '.hookSpecificOutput.additionalContext'; }
card "$PARENT" 1 | grep -q 'KINMARK'
card "$(git -C "$KR" rev-parse HEAD)" 2 | grep -q 'KINMARK'
card "$DIV" 3 | assert_no_match -q 'KINMARK'
card "$DIV" 4 | grep -q 'not on this branch'
card "$FOREIGN" 5 | assert_no_match -q 'KINMARK'
hpass 'identity: root-commit hash in manifest, no absolute path in AGENTS.md/PROJECT.md, worktree+clone match, unrelated repo and renamed no-commit repo are no-ops, legacy manifest accepted + upgraded, branch-kinship gates the handoff excerpt'

# ---- P1.3 stale active session (>24h, one turn, score<2) is archived, not deleted ----
STR="$TMP/stale"; mkrepo "$STR"; "$AC" init --repo "$STR" --project stale >/dev/null
hk "$STR" claude SessionStart old1 '{"source":"startup"}' >/dev/null
hk "$STR" claude UserPromptSubmit old1 '{"prompt":"STALE-PROMPT-77 deploy it"}' >/dev/null
hk "$STR" claude Stop old1 '{"last_assistant_message":"STALE-WAIT-88 waiting for your ok"}' >/dev/null
# Empty session (SessionStart only) that is also stale: must still be dropped, not archived.
hk "$STR" claude SessionStart empty1 '{"source":"startup"}' >/dev/null
age_active() { python3 - "$AGENT_CONTEXT_STATE_DIR" "$1" <<'PY'
import json,sys,glob
for f in glob.glob(sys.argv[1]+'/repos/*/active/*'+sys.argv[2]+'/state.json'):
    s=json.load(open(f)); s['updated_epoch']-=3*86400; json.dump(s,open(f,'w'))
PY
}
age_active old1; age_active empty1
SC="$(hk "$STR" claude SessionStart new1 '{"source":"startup"}' | jq -r '.hookSpecificOutput.additionalContext')"
grep -q 'STALE-PROMPT-77' <<<"$SC"; grep -q 'STALE-WAIT-88' <<<"$SC"
test "$(grep -l 'empty1' "$AGENT_CONTEXT_STATE_DIR"/repos/*/archive/*/state.json 2>/dev/null | wc -l)" = 0
test "$(ls "$AGENT_CONTEXT_STATE_DIR"/repos/*/active | grep -c 'empty1')" = 0
hpass 'stale >24h one-turn session is archived (prompt + reply recoverable); empty stale session is dropped'

# ---- P1.4 handoff is committed by default; .gitignore only hides local rolling state ----
GI="$TMP/gi"; mkrepo "$GI"; GIOUT="$("$AC" init --repo "$GI" --project gi)"
grep -q '^commit = true' "$GI/.ai/project-context.toml"
grep -qx '\.ai/state/\*' "$GI/.gitignore"
assert_no_match -q '^\.ai/state/HANDOFF.md' "$GI/.gitignore"
git -C "$GI" check-ignore -q .ai/state/HANDOFF.md && exit 1   # handoff must NOT be ignored
git -C "$GI" check-ignore -q .ai/state/scratch.tmp           # other state files are ignored
grep -q 'HANDOFF\*.md vor fi urmărite de git' <<<"$GIOUT"
git -C "$GI" add -A; git -C "$GI" ls-files | grep -qx '.ai/state/HANDOFF.md'
git -C "$GI" ls-files | grep -qx '.ai/project-context.toml'
# commit=false: HANDOFF.md ignored too.
GIF="$TMP/gif"; mkrepo "$GIF"; "$AC" init --repo "$GIF" --project gif --no-commit-handoff >/dev/null
grep -q '^commit = false' "$GIF/.ai/project-context.toml"
git -C "$GIF" check-ignore -q .ai/state/HANDOFF.md
# idempotent + CRLF preserved + existing entries kept
GIC="$TMP/gic"; mkrepo "$GIC"; printf 'node_modules/\r\n*.log\r\n' > "$GIC/.gitignore"
"$AC" init --repo "$GIC" --project gic >/dev/null; "$AC" init --repo "$GIC" --project gic >/dev/null
test "$(grep -c '^\.ai/state/\*' "$GIC/.gitignore")" = 1
test "$(grep -c 'agent-context' "$GIC/.gitignore")" = 1
grep -q 'node_modules/' "$GIC/.gitignore"
python3 - "$GIC/.gitignore" <<'PY'
import sys; b=open(sys.argv[1],'rb').read()
assert b.count(b'\n')==b.count(b'\r\n'), 'bare LF introduced into CRLF .gitignore'
PY
# switching to commit=false later appends the ignore line (outranks the earlier negation)
sed -i 's/^commit = true/commit = false/' "$GI/.ai/project-context.toml"; "$AC" init --repo "$GI" >/dev/null
git -C "$GI" check-ignore --no-index -q .ai/state/HANDOFF.md
# doctor: secret-shaped text WARNs, clean text does not; commit=false + tracked WARNs.
GD="$TMP/gd"; mkrepo "$GD"; "$AC" init --repo "$GD" --project gd >/dev/null
printf '# Session Handoff\n\n- note: db password=hunter2hunter2\n' > "$GD/.ai/state/HANDOFF.md"
D1="$("$AC" doctor --repo "$GD" || true)"; grep -q 'WARN .ai/state/HANDOFF.md contains secret-shaped text' <<<"$D1"
printf '# Session Handoff\n\n- HEAD: `0123456789abcdef0123456789abcdef01234567`\n- next: run tests\n' > "$GD/.ai/state/HANDOFF.md"
D2="$("$AC" doctor --repo "$GD" || true)"; assert_no_match -q 'secret-shaped' <<<"$D2"
git -C "$GD" add -f .ai/state/HANDOFF.md; sed -i 's/^commit = true/commit = false/' "$GD/.ai/project-context.toml"
D3="$("$AC" doctor --repo "$GD" || true)"; grep -q 'commit = false but .ai/state/HANDOFF.md is tracked' <<<"$D3"
hpass 'gitignore: default commit=true ignores only .ai/state/* (HANDOFF.md tracked); commit=false ignores it too; idempotent, CRLF kept; doctor WARNs on secret-shaped handoff and on commit=false+tracked'

# ---- P1.5 handoff: --waiting-on / --decisions / --deployed, capped; card shows Waiting + Next action on top ----
HF="$TMP/hf"; mkrepo "$HF"; "$AC" init --repo "$HF" --project hf >/dev/null
hk "$HF" claude SessionStart hf1 '{"source":"startup"}' >/dev/null
hk "$HF" claude UserPromptSubmit hf1 '{"prompt":"ship the thing"}' >/dev/null
hk "$HF" claude Stop hf1 '{"last_assistant_message":"Built it."}' >/dev/null
( cd "$HF" && CLAUDE_SESSION_ID=hf1 "$AC" handoff --harness claude --mode rotate --objective 'Ship thing' --next-action 'Run NEXTMARK' \
  --waiting-on $'W1 approve\nW2 key\nW3 dns\nW4-DROPPED' \
  --decisions $'D1-DROPPED\nD2\nD3' --decisions $'D4\nD5\nD6\nD7 token=abcdef''123456789' \
  --deployed $'DEP1 staging up\nDEP2 rollback: git revert abc\nDEP3-DROPPED' >/dev/null )
H="$HF/.ai/state/HANDOFF.claude.md"
grep -q '^## Waiting on user' "$H"; grep -q 'W3 dns' "$H"; assert_no_match -q 'W4-DROPPED' "$H"
test "$(grep -c '^- D[0-9]' "$H")" = 5; assert_no_match -q 'D1-DROPPED' "$H"; grep -q 'D7 token=\[REDACTED' "$H"; assert_no_match -q 'abcdef123456789' "$H"
grep -q 'DEP2 rollback' "$H"; assert_no_match -q 'DEP3-DROPPED' "$H"
hk "$HF" claude SessionEnd hf1 '{"reason":"clear"}' >/dev/null
HC="$(hk "$HF" claude SessionStart hf2 '{"source":"clear"}' | jq -r '.hookSpecificOutput.additionalContext')"
TOP="${HC%%Recovery status*}"
grep -q 'WAITING ON USER:' <<<"$TOP"; grep -q 'W1 approve' <<<"$TOP"; grep -q 'NEXT ACTION: Run NEXTMARK' <<<"$TOP"
assert_no_match -q 'D2' <<<"$TOP"; assert_no_match -q 'DEP1' <<<"$TOP"      # decisions/deployed are not promoted to the top
test "${#HC}" -le 8000
assert_no_match -q 'Durable handoff excerpt' <<<"$HC"                          # the card is a map: no excerpt of the handoff
# Flags omitted -> "nespecificat" in the file, no WAITING block, and empty sections are not paid for in the card.
HF2="$TMP/hf2"; mkrepo "$HF2"; "$AC" init --repo "$HF2" --project hf2 >/dev/null
hk "$HF2" claude SessionStart q1 '{"source":"startup"}' >/dev/null; hk "$HF2" claude UserPromptSubmit q1 '{"prompt":"p"}' >/dev/null
( cd "$HF2" && CLAUDE_SESSION_ID=q1 "$AC" handoff --harness claude --mode rotate --objective o --next-action 'Do NEXT2' >/dev/null )
test "$(grep -c '^- nespecificat' "$HF2/.ai/state/HANDOFF.claude.md")" = 3
hk "$HF2" claude SessionEnd q1 '{"reason":"clear"}' >/dev/null
HC2="$(hk "$HF2" claude SessionStart q2 '{"source":"clear"}' | jq -r '.hookSpecificOutput.additionalContext')"
assert_no_match -q 'WAITING ON USER' <<<"$HC2"; grep -q 'NEXT ACTION: Do NEXT2' <<<"$HC2"; assert_no_match -q 'nespecificat' <<<"$HC2"
# YAML format carries the same fields.
HF3="$TMP/hf3"; mkrepo "$HF3"; "$AC" init --repo "$HF3" --project hf3 --format yaml >/dev/null
hk "$HF3" codex SessionStart y1 '{"source":"startup"}' >/dev/null; hk "$HF3" codex UserPromptSubmit y1 '{"prompt":"p"}' >/dev/null
( cd "$HF3" && CODEX_THREAD_ID=y1 "$AC" handoff --harness codex --mode rotate --objective o --next-action 'Do NEXTY' --waiting-on 'WY1' --deployed 'DY1' >/dev/null )
grep -q '^waiting_on:' "$HF3/.ai/state/HANDOFF.codex.md"; grep -q '  - WY1' "$HF3/.ai/state/HANDOFF.codex.md"; grep -q '^deployed:' "$HF3/.ai/state/HANDOFF.codex.md"
hk "$HF3" codex SessionEnd y1 '{"reason":"clear"}' >/dev/null
hk "$HF3" codex SessionStart y2 '{"source":"clear"}' | jq -r '.hookSpecificOutput.additionalContext' | grep -q 'WAITING ON USER'
hpass 'handoff: --waiting-on (3) / --decisions (last 5) / --deployed (2) capped and redacted, "nespecificat" default; card shows only Waiting + Next action on top; YAML parity'
# SKILL.md files document the new flags (both harnesses).
for f in "$ROOT_DIR"/skills/*/SKILL.md; do grep -q -- '--waiting-on' "$f"; grep -q -- '--decisions' "$f"; grep -q -- '--deployed' "$f"; done

# ---- P1.6 claim checker recognises unittest / node --test / python -m pytest / bash tests/*.sh ----
CC="$TMP/cc"; mkrepo "$CC"; "$AC" init --repo "$CC" --project cc >/dev/null
claim_flagged() { # claim_flagged <tool-command> [is_error] -> prints 1 if "tests pass" was flagged
  local sid="c$RANDOM$RANDOM"
  hk "$CC" claude SessionStart "$sid" '{"source":"startup"}' >/dev/null
  if [ -n "$1" ]; then hk "$CC" claude PostToolUse "$sid" "$(jq -nc --arg c "$1" --argjson e "${2:-false}" '{tool_name:"Bash",tool_input:{command:$c},tool_response:{is_error:$e}}')" >/dev/null; fi
  hk "$CC" claude Stop "$sid" '{"last_assistant_message":"All tests pass now."}' >/dev/null
  if grep -q 'Claimed tests pass' "$AGENT_CONTEXT_STATE_DIR"/repos/*/active/claude-"$sid"/state.json; then echo 1; else echo 0; fi
}
for c in 'python3 -m unittest discover -s tests' 'node --test' 'python -m pytest -q' 'bash tests/selftest.sh' 'sh ./tests/smoke.sh'; do
  test "$(claim_flagged "$c")" = 0 || { echo "false flag for: $c"; exit 1; }
done
# Negatives: no test command at all, an unrelated command, and a recognised command that failed must still be flagged.
test "$(claim_flagged '')" = 1
test "$(claim_flagged 'ls tests/ && echo done')" = 1
test "$(claim_flagged 'python3 -m unittest' true)" = 1
hpass 'claim checker: unittest / node --test / python -m pytest / bash tests/*.sh recognised; missing or failed runs still flagged'

# ---- P1.7 CLAUDE.md imports AGENTS.md (@AGENTS.md), idempotent, bytes/mode preserved ----
CM="$TMP/cm"; mkrepo "$CM"; "$AC" init --repo "$CM" --project cm >/dev/null
test "$(cat "$CM/CLAUDE.md")" = '@AGENTS.md'
grep -q 'AGENT-CONTEXT-CONTINUITY' "$CM/AGENTS.md"
# Existing CLAUDE.md (LF) is not rewritten, only gets the import appended once.
CM2="$TMP/cm2"; mkrepo "$CM2"; printf '# My rules\n\nBe terse.\n' > "$CM2/CLAUDE.md"; chmod 640 "$CM2/CLAUDE.md"
"$AC" init --repo "$CM2" --project cm2 >/dev/null; "$AC" init --repo "$CM2" --project cm2 >/dev/null
grep -q '^# My rules' "$CM2/CLAUDE.md"; grep -q '^Be terse\.' "$CM2/CLAUDE.md"
test "$(grep -c '^@AGENTS.md$' "$CM2/CLAUDE.md")" = 1
test "$(stat -c %a "$CM2/CLAUDE.md")" = 640
# CRLF CLAUDE.md keeps CRLF; a CLAUDE.md that already imports AGENTS.md stays byte-identical.
CM3="$TMP/cm3"; mkrepo "$CM3"; printf 'one\r\ntwo\r\n' > "$CM3/CLAUDE.md"
"$AC" init --repo "$CM3" --project cm3 >/dev/null
python3 - "$CM3/CLAUDE.md" <<'PY'
import sys; b=open(sys.argv[1],'rb').read()
assert b.startswith(b'one\r\ntwo\r\n') and b.count(b'\n')==b.count(b'\r\n') and b.count(b'@AGENTS.md')==1, b
PY
CM4="$TMP/cm4"; mkrepo "$CM4"; printf 'x\n  @AGENTS.md  \ny\n' > "$CM4/CLAUDE.md"; CM4SUM="$(sha256sum < "$CM4/CLAUDE.md")"
"$AC" init --repo "$CM4" --project cm4 >/dev/null
test "$(sha256sum < "$CM4/CLAUDE.md")" = "$CM4SUM"
hpass 'CLAUDE.md: created as "@AGENTS.md"; existing file gets the import appended once (LF/CRLF/mode preserved); already-importing file untouched'

# ---- P1.8 state is private: directories 0700, files 0600 (also pre-existing 755/644 ones) ----
PS="$TMP/pstate"; mkdir -p "$PS/repos/legacyrepo/active"; chmod 755 "$PS" "$PS/repos" "$PS/repos/legacyrepo" "$PS/repos/legacyrepo/active"
printf '{"repos":{}}\n' > "$PS/registry.json"; chmod 644 "$PS/registry.json"
PR="$TMP/prepo"; mkrepo "$PR"; chmod 755 "$PR"
(
  export AGENT_CONTEXT_STATE_DIR="$PS"
  "$AC" init --repo "$PR" --project priv >/dev/null
  hk "$PR" claude SessionStart p1 '{"source":"startup"}' >/dev/null
  hk "$PR" claude UserPromptSubmit p1 '{"prompt":"private prompt"}' >/dev/null
  hk "$PR" claude Stop p1 '{"last_assistant_message":"r"}' >/dev/null
  ( cd "$PR" && CLAUDE_SESSION_ID=p1 "$AC" handoff --harness claude --objective o >/dev/null )
  "$AC" acknowledge --repo "$PR" --harness claude --session-id p1 --status accepted >/dev/null
  "$AC" set-default-format --format md >/dev/null
  hk "$PR" claude SessionEnd p1 '{"reason":"clear"}' >/dev/null
  hk "$PR" claude SessionStart p2 '{"source":"clear"}' >/dev/null
)
test -z "$(find "$PS" -type d ! -perm 700)" || { find "$PS" -type d ! -perm 700; exit 1; }
test -z "$(find "$PS" -type f ! -perm 600)" || { find "$PS" -type f ! -perm 600; exit 1; }
test "$(find "$PS" -type f | wc -l)" -ge 8      # the checks above actually saw files (registry, lock, state, handoff, ack, ...)
# Negative: files that belong to the project (not state) keep their normal modes.
test "$(stat -c %a "$PR/AGENTS.md")" = 644; test "$(stat -c %a "$PR/.ai/state/HANDOFF.md")" = 644
# Negative: a user-owned hook config keeps its own mode when install-hooks rewrites it.
PH="$TMP/phome"; mkdir -p "$PH/.claude"; printf '{}\n' > "$PH/.claude/settings.json"; chmod 640 "$PH/.claude/settings.json"
HOME="$PH" "$AC" install-hooks --harness claude >/dev/null
test "$(stat -c %a "$PH/.claude/settings.json")" = 640
hpass 'permissions: state dirs 0700 / files 0600 (incl. pre-existing 755/644), project files and user hook config keep their modes'

# ---- P3a: git calls disable core.fsmonitor (a repo-configured fsmonitor must not be spawned by the hook) ----
FM="$TMP/fm"; mkrepo "$FM"; "$AC" init --repo "$FM" --project fm >/dev/null
printf '#!/bin/sh\ntouch "%s/FSMONITOR-RAN"\nprintf "\\0"\n' "$TMP" > "$TMP/fsm.sh"; chmod +x "$TMP/fsm.sh"
git -C "$FM" config core.fsmonitor "$TMP/fsm.sh"
rm -f "$TMP/FSMONITOR-RAN"; git -C "$FM" status >/dev/null 2>&1
test -e "$TMP/FSMONITOR-RAN" || { echo "control failed: fsmonitor hook not triggered by plain git"; exit 1; }
rm -f "$TMP/FSMONITOR-RAN"
hk "$FM" claude SessionStart fm1 '{"source":"startup"}' >/dev/null; hk "$FM" claude Stop fm1 '{"last_assistant_message":"x"}' >/dev/null
test ! -e "$TMP/FSMONITOR-RAN"
hpass 'git calls run with core.fsmonitor=false (control: plain git does trigger the configured fsmonitor)'

# ---- P3b: doctor warns when tomllib is missing (Python < 3.11 silently ignores the manifest) ----
mkdir -p "$TMP/notoml"; printf 'raise ModuleNotFoundError("tomllib")\n' > "$TMP/notoml/tomllib.py"
NT="$(PYTHONPATH="$TMP/notoml" "$AC" doctor --repo "$FM" || true)"; grep -q 'WARN tomllib unavailable' <<<"$NT"
NT2="$("$AC" doctor --repo "$FM" || true)"; assert_no_match -q 'tomllib unavailable' <<<"$NT2"
hpass 'doctor warns when tomllib is unavailable (and only then)'

# ---- P3c: BrokenPipe on a closed reader is silent and exits 0 ----
python3 - "$AC" "$FM" <<'PY'
import os,subprocess,sys
r,w=os.pipe(); os.close(r)                      # reader gone before the tool writes
p=subprocess.run([sys.argv[1],'recover','--list'],stdout=w,stderr=subprocess.PIPE,cwd=sys.argv[2])
assert p.returncode==0, p.returncode
assert b'Traceback' not in p.stderr and b'BrokenPipe' not in p.stderr, p.stderr
PY
hpass 'recover --list into a closed pipe exits 0 without traceback'

# ---- install.sh: backups of everything it overwrites, --dry-run, --uninstall (rollback) on a temporary HOME ----
IH="$TMP/insthome2"; rm -rf "$IH"; mkdir -p "$IH"; IST="$IH/state"
inst() { HOME="$IH" AGENT_CONTEXT_STATE_DIR="$IST" bash "$ROOT_DIR/install.sh" "$@"; }
# dry-run on an empty HOME changes nothing, but lists the plan.
DRYOUT="$(inst --both --dry-run)"; test -z "$(find "$IH" -mindepth 1 | head -1)"
grep -q 'DRY RUN' <<<"$DRYOUT"; grep -q '.claude/settings.json' <<<"$DRYOUT"; grep -q '.codex/hooks.json' <<<"$DRYOUT"; grep -q 'SKILL.md' <<<"$DRYOUT"
# real install over pre-existing files: foreign hooks/skills/binary are backed up, foreign hooks survive.
mkdir -p "$IH/.claude/skills/handoff" "$IH/.codex" "$IH/.local/bin"
echo 'my own handoff skill' > "$IH/.claude/skills/handoff/SKILL.md"
echo 'old binary' > "$IH/.local/bin/agent-context"
echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/opt/foreign/stop.sh"}]}]},"theme":"dark"}' > "$IH/.claude/settings.json"
echo '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"/opt/foreign/codex-start.sh"}]}]}}' > "$IH/.codex/hooks.json"
inst --both >/dev/null
ls "$IH"/.local/bin/agent-context.backup-* >/dev/null
grep -q 'my own handoff skill' "$IH"/.claude/skills/handoff/SKILL.md.backup-*
ls "$IH"/.claude/settings.json.agent-context-backup-* "$IH"/.codex/hooks.json.agent-context-backup-* >/dev/null
jq -e '.theme=="dark"' "$IH/.claude/settings.json" >/dev/null
test "$(grep -c 'agent-context hook' "$IH/.claude/settings.json")" = 7        # 7 claude events
inst --both >/dev/null                                                          # idempotent: no duplicate handlers
test "$(grep -c 'agent-context hook' "$IH/.claude/settings.json")" = 7
test "$(ls "$IH"/.claude/skills/handoff/ | grep -c backup)" = 1                 # unchanged skill is not re-backed-up
# uninstall --dry-run changes nothing.
SUM_BEFORE="$(find "$IH" -type f -not -path '*/state/*' -exec sha256sum {} + | sort | sha256sum)"
inst --uninstall --dry-run >/dev/null
test "$(find "$IH" -type f -not -path '*/state/*' -exec sha256sum {} + | sort | sha256sum)" = "$SUM_BEFORE"
# a locally modified skill is left in place; the codex skill (unmodified) is removed.
echo 'edited by user' >> "$IH/.claude/skills/handoff/SKILL.md"
inst --uninstall >/dev/null
assert_no_match -q 'agent-context hook' "$IH/.claude/settings.json"; assert_no_match -q 'agent-context hook' "$IH/.codex/hooks.json"
grep -q '/opt/foreign/stop.sh' "$IH/.claude/settings.json"; grep -q '/opt/foreign/codex-start.sh' "$IH/.codex/hooks.json"
jq -e '.theme=="dark"' "$IH/.claude/settings.json" >/dev/null
test ! -e "$IH/.local/bin/agent-context"; test ! -e "$IH/.codex/skills/handoff/SKILL.md"
grep -q 'edited by user' "$IH/.claude/skills/handoff/SKILL.md"
test -d "$IST"                                                                   # session state kept by default
# --purge-state deletes it; --claude-only uninstall keeps the binary.
inst --both >/dev/null; inst --uninstall --claude >/dev/null; test -e "$IH/.local/bin/agent-context"
grep -q 'agent-context hook' "$IH/.codex/hooks.json"; assert_no_match -q 'agent-context hook' "$IH/.claude/settings.json"
inst --uninstall --purge-state >/dev/null; test ! -e "$IST"
hpass 'install.sh: backups before overwrite, idempotent, --dry-run is read-only, --uninstall removes only our hooks/skill/binary (foreign hooks and edited skill survive), --purge-state is explicit'

# ---- version + docs ----
"$AC" --version | grep -q '1\.3'
grep -q '^## v1.3' "$ROOT_DIR/CHANGELOG.md"; grep -q 'pushes\|goes to GitHub when you push' "$ROOT_DIR/README.md"; grep -q 'commit = false' "$ROOT_DIR/README.md"
hpass 'version 1.3; README/CHANGELOG state that the handoff reaches the remote on push and how to stop it'

# ---- A: nothing machine-specific in the files that get committed (paths, $HOME, user, host) ----
PA="$TMP/pathrepo"; mkrepo "$PA"; "$AC" init --repo "$PA" --project pathproj >/dev/null
HOSTN="$(python3 -c 'import socket;print(socket.gethostname())')"
FAKEHOME=/home/tester-zz
hk "$PA" claude SessionStart pa1 "{\"source\":\"startup\",\"transcript_path\":\"$FAKEHOME/.claude/projects/x/pa1.jsonl\"}" >/dev/null
hk "$PA" claude UserPromptSubmit pa1 "{\"prompt\":\"look at $PA/src on $HOSTN\"}" >/dev/null
hk "$PA" claude PostToolUse pa1 "$(jq -nc --arg c "scp $PA/x.txt $HOME/y $FAKEHOME/z $HOSTN:/srv" '{tool_name:"Bash",tool_input:{command:$c}}')" >/dev/null
hk "$PA" claude PostToolUse pa1 "$(jq -nc --arg f "$PA/src/a.py" '{tool_name:"Edit",tool_input:{file_path:$f}}')" >/dev/null
hk "$PA" claude Stop pa1 '{"last_assistant_message":"done"}' >/dev/null
( cd "$PA" && CLAUDE_SESSION_ID=pa1 "$AC" handoff --harness claude --objective "work in $PA on $HOSTN" --next-action "cd $FAKEHOME/work && ls $HOME" --note "log in /root/x and $FAKEHOME/log" >/dev/null )
git -C "$PA" add -A; git -C "$PA" commit -qm ctx
no_local() { # no_local <repo> : committed files carry no /home/, repo path, $HOME, hostname
  local f
  for f in $(git -C "$1" ls-files | grep -v '^h\.txt$'); do   # h.txt is the fixture's own seed
    assert_no_match -qE '/home/|/Users/|/root\b' "$1/$f" || { echo "path in $f"; return 1; }
    assert_no_match -qF "$PA" "$1/$f" || { echo "repo path in $f"; return 1; }
    assert_no_match -qF "$HOME" "$1/$f" || { echo "HOME in $f"; return 1; }
    assert_no_match -qiF "$HOSTN" "$1/$f" || { echo "host in $f"; return 1; }
  done
}
no_local "$PA"
git -C "$PA" ls-files | grep -qx '.ai/state/HANDOFF.claude.md'
grep -q '^- Repository: `pathrepo`' "$PA/.ai/state/HANDOFF.claude.md"; grep -q '^- Branch:' "$PA/.ai/state/HANDOFF.claude.md"; grep -qE '^- HEAD: `[0-9a-f]{40}`' "$PA/.ai/state/HANDOFF.claude.md"; grep -q '^- Session: `pa1`' "$PA/.ai/state/HANDOFF.claude.md"
assert_no_match -q 'Full source session' "$PA/.ai/state/HANDOFF.claude.md"
# Negative control: the local state (not committed) does keep the transcript path, and `recover` still prints it locally.
grep -rqF "$FAKEHOME/.claude/projects/x/pa1.jsonl" "$AGENT_CONTEXT_STATE_DIR"
( cd "$PA" && "$AC" recover --session pa1 ) | grep -qF "$FAKEHOME/.claude/projects/x/pa1.jsonl"
# Negative control: the scrub is what removes them (raw text would match).
python3 - "$AC" "$PA" "$HOSTN" <<'PY'
import importlib.machinery,importlib.util,sys
ld=importlib.machinery.SourceFileLoader('acx',sys.argv[1]); sp=importlib.util.spec_from_loader('acx',ld); m=importlib.util.module_from_spec(sp); ld.exec_module(m)
raw=f"in {sys.argv[2]}/a and /home/bob/x on {sys.argv[3]}"; out=m.scrub_local(raw,sys.argv[2])
assert out!=raw and '/home/' not in out and sys.argv[2] not in out and sys.argv[3] not in out, out
assert m.scrub_local('plain text, no paths')=='plain text, no paths'
PY
# YAML handoff is scrubbed too.
PY2="$TMP/pathyaml"; mkrepo "$PY2"; "$AC" init --repo "$PY2" --project pyaml --format yaml >/dev/null
hk "$PY2" codex SessionStart py1 "{\"source\":\"startup\",\"transcript_path\":\"$FAKEHOME/t.jsonl\"}" >/dev/null
hk "$PY2" codex UserPromptSubmit py1 '{"prompt":"p"}' >/dev/null
( cd "$PY2" && CODEX_THREAD_ID=py1 "$AC" handoff --harness codex --objective "at $PY2 on $HOSTN" --next-action "n" >/dev/null )
grep -q '^repository: pathyaml' "$PY2/.ai/state/HANDOFF.codex.md"
assert_no_match -qE '/home/' "$PY2/.ai/state/HANDOFF.codex.md"; assert_no_match -qF "$PY2" "$PY2/.ai/state/HANDOFF.codex.md"; assert_no_match -qiF "$HOSTN" "$PY2/.ai/state/HANDOFF.codex.md"
hpass 'no local paths: committed files (HANDOFF.md md+yaml, PROJECT.md, manifest, AGENTS.md, CLAUDE.md, .gitignore) contain no /home/, repo path, $HOME or hostname; identifiers kept; local state and `recover` still carry the transcript path'

# ---- B: opt-in raw payload dump (AGENT_CONTEXT_DUMP=1), private, capped, fail-open ----
DR="$TMP/dumprepo"; mkrepo "$DR"; "$AC" init --repo "$DR" --project dumpproj >/dev/null
DS="$TMP/dumpstate"
dumprun() { AGENT_CONTEXT_STATE_DIR="$DS" "$@"; }
# Negative: variable unset or not "1" -> nothing is written anywhere.
dumprun hk "$DR" claude SessionStart d0 '{"source":"startup"}' >/dev/null
dumprun hk "$DR" claude UserPromptSubmit d0 '{"prompt":"DUMP-OFF-PROMPT"}' >/dev/null
AGENT_CONTEXT_DUMP=0 dumprun hk "$DR" claude UserPromptSubmit d0 '{"prompt":"DUMP-ZERO-PROMPT"}' >/dev/null
test ! -e "$DS/payload-dump.jsonl"
# Positive: with the variable, each event is recorded raw, with ms timestamp and event name, 0600, in state (not in the project).
export AGENT_CONTEXT_DUMP=1
dumprun hk "$DR" claude SessionStart d1 '{"source":"startup","transcript_path":"/x/y.jsonl"}' >/dev/null
dumprun hk "$DR" claude UserPromptSubmit d1 '{"prompt":"DUMP-ON-PROMPT","extra_unknown_field":{"a":1}}' >/dev/null
unset AGENT_CONTEXT_DUMP
test "$(wc -l < "$DS/payload-dump.jsonl")" = 2
test "$(stat -c %a "$DS/payload-dump.jsonl")" = 600; test "$(stat -c %a "$DS")" = 700
jq -e -s '.[0].event=="SessionStart" and .[0].agent=="claude" and .[0].payload.source=="startup" and .[1].event=="UserPromptSubmit" and .[1].payload.prompt=="DUMP-ON-PROMPT" and .[1].payload.extra_unknown_field.a==1 and (.[1].ts_ms>=.[0].ts_ms)' "$DS/payload-dump.jsonl" >/dev/null
grep -qE '"ts":"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}\.[0-9]{3}[+-][0-9]{2}:[0-9]{2}"' "$DS/payload-dump.jsonl"   # millisecond resolution
assert_no_match -rq 'DUMP-ON-PROMPT' "$DR/.ai" "$DR/AGENTS.md" "$DR/CLAUDE.md"
# Not even with the variable does an un-initialised repo get dumped (opt-in stays strict).
NDI="$TMP/dumpnoinit"; mkrepo "$NDI"; BEFORE="$(md5sum < "$DS/payload-dump.jsonl")"
AGENT_CONTEXT_DUMP=1 dumprun hk "$NDI" claude UserPromptSubmit z1 '{"prompt":"DUMP-NOINIT"}' >/dev/null
test "$(md5sum < "$DS/payload-dump.jsonl")" = "$BEFORE"
# show / clear
dumprun "$AC" dump --show 2>/dev/null | grep -q 'DUMP-ON-PROMPT'
dumprun "$AC" dump --show 2>&1 >/dev/null | grep -qi 'prompts'                 # warning on stderr
dumprun "$AC" dump --clear >/dev/null; test ! -e "$DS/payload-dump.jsonl"
test -z "$(dumprun "$AC" dump --show 2>/dev/null)"
assert_rc 2 dumprun "$AC" dump >/dev/null 2>&1                                    # one of --show/--clear is required
# Cap: only the newest 200 events survive rotation (driven in-process: 230 hook spawns would only be slow).
python3 - "$AC" "$DS" <<'PY'
import importlib.machinery,importlib.util,os,sys,json
os.environ['AGENT_CONTEXT_STATE_DIR']=sys.argv[2]+'-cap'; os.environ['AGENT_CONTEXT_DUMP']='1'
ld=importlib.machinery.SourceFileLoader('acx',sys.argv[1]); sp=importlib.util.spec_from_loader('acx',ld); m=importlib.util.module_from_spec(sp); ld.exec_module(m)
for i in range(230): m.dump_event('codex','Stop',{'n':i})
rows=[json.loads(l) for l in open(m.dump_path())]
assert len(rows)==200 and rows[0]['payload']['n']==30 and rows[-1]['payload']['n']==229, (len(rows),rows[0])
assert oct(os.stat(m.dump_path()).st_mode&0o777)=='0o600'
# oversize payload is truncated, not stored whole
m.dump_event('codex','Stop',{'big':'x'*500000}); last=json.loads(open(m.dump_path()).read().splitlines()[-1])
assert last['payload'].get('truncated') is True and os.path.getsize(m.dump_path())<400000
PY
# Fail-open: dump target is a directory (write impossible) -> hook still answers normally and still records state.
rm -rf "$DS-ff"; mkdir -p "$DS-ff/payload-dump.jsonl"
FF="$(AGENT_CONTEXT_DUMP=1 AGENT_CONTEXT_STATE_DIR="$DS-ff" hk "$DR" claude SessionStart ff1 '{"source":"startup"}')"
jq -e '.hookSpecificOutput.hookEventName=="SessionStart"' <<<"$FF" >/dev/null
AGENT_CONTEXT_DUMP=1 AGENT_CONTEXT_STATE_DIR="$DS-ff" hk "$DR" claude UserPromptSubmit ff1 '{"prompt":"FF-PROMPT"}' >/dev/null
grep -rq 'FF-PROMPT' "$DS-ff/repos"
hpass 'payload dump: off by default (unset/0 writes nothing), AGENT_CONTEXT_DUMP=1 writes raw payload + ms timestamp + event to a 0600 file in state (not in the project, not for un-initialised repos), 200-event cap, oversize truncated, show/clear, unwritable target does not break the hook'

# ---- C: always-on event journal (names only) + doctor payload-field WARN + dump auto-expiry ----
JR="$TMP/jrepo"; mkrepo "$JR"; "$AC" init --repo "$JR" --project jproj >/dev/null
JS="$TMP/jstate"; jrun() { AGENT_CONTEXT_STATE_DIR="$JS" "$@"; }
jrun hk "$JR" claude SessionStart j1 '{"source":"startup","transcript_path":"/t/JVAL-TRANSCRIPT.jsonl"}' >/dev/null
jrun hk "$JR" claude UserPromptSubmit j1 '{"prompt":"JVAL-PROMPT-SECRET-123","nested":{"inner_key":"JVAL-INNER"}}' >/dev/null
jrun hk "$JR" claude PostToolUse j1 '{"tool_name":"Bash","tool_input":{"command":"echo JVAL-CMD"},"tool_response":{"is_error":false}}' >/dev/null
jrun hk "$JR" claude Stop j1 '{"last_assistant_message":"JVAL-REPLY"}' >/dev/null
J="$JS/events.jsonl"
test "$(wc -l < "$J")" = 4; test "$(stat -c %a "$J")" = 600          # on by default (AGENT_CONTEXT_DUMP unset), private
jq -e -s '.[1].event=="UserPromptSubmit" and .[1].agent=="claude" and (.[1].ts_ms|type=="number") and (.[1].fields|index("prompt")!=null) and (.[1].fields|index("cwd")!=null) and (.[0].fields|index("source")!=null)' "$J" >/dev/null
grep -qE '"ts":"[0-9-]{10}T[0-9:]{8}\.[0-9]{3}' "$J"                 # ms timestamp
# Negative: no payload VALUE (nor nested key) ever reaches the journal.
assert_no_match -q 'JVAL' "$J"; assert_no_match -q 'inner_key' "$J"; assert_no_match -q "$JR" "$J"
# Not for un-initialised repos; unwritable journal does not break the hook.
JNI="$TMP/jnoinit"; mkrepo "$JNI"
jrun hk "$JNI" claude UserPromptSubmit nj1 '{"prompt":"x"}' >/dev/null; test "$(wc -l < "$J")" = 4
mkdir -p "$JS-ff/events.jsonl"
jq -e '.hookSpecificOutput.hookEventName=="SessionStart"' <<<"$(AGENT_CONTEXT_STATE_DIR="$JS-ff" hk "$JR" claude SessionStart jf1 '{"source":"startup"}')" >/dev/null
# Rotation at 300 lines.
python3 - "$AC" "$JS" <<'PY'
import importlib.machinery,importlib.util,os,sys,json
os.environ['AGENT_CONTEXT_STATE_DIR']=sys.argv[2]+'-rot'
ld=importlib.machinery.SourceFileLoader('acx',sys.argv[1]); sp=importlib.util.spec_from_loader('acx',ld); m=importlib.util.module_from_spec(sp); ld.exec_module(m)
for i in range(340): m.journal_event('codex','Stop',{'session_id':'s','cwd':'c','f%d'%i:1})
rows=[json.loads(l) for l in open(m.events_path())]
assert len(rows)==300 and 'f40' in rows[0]['fields'] and 'f339' in rows[-1]['fields'], (len(rows),rows[0])
PY
# doctor: complete payloads -> PASS, no payload WARN.
D_OK="$(jrun "$AC" doctor --repo "$JR" || true)"
grep -q 'PASS all expected payload fields present' <<<"$D_OK"; assert_no_match -q 'WARN .*payload lacks' <<<"$D_OK"
# doctor: a missing field is reported with agent, event and what depends on it.
jrun hk "$JR" codex SessionStart jm1 '{"source":"startup"}' >/dev/null
jrun hk "$JR" codex UserPromptSubmit jm1 '{"text":"no prompt field here"}' >/dev/null
jrun hk "$JR" codex Stop jm1 '{}' >/dev/null
D_BAD="$(jrun "$AC" doctor --repo "$JR" || true)"
grep -q 'WARN codex UserPromptSubmit: payload lacks prompt in 1 of 1' <<<"$D_BAD"
grep -q 'WARN codex Stop: payload lacks last_assistant_message' <<<"$D_BAD"
assert_no_match -q 'WARN claude' <<<"$D_BAD"; assert_no_match -q 'WARN codex SessionStart' <<<"$D_BAD"       # complete events stay clean
grep -q 'saving the unfinished request' <<<"$D_BAD"
# dump auto-expiry: (1) per-entry age with the dump on, (2) whole file older than 24 h with the dump off, (3) fresh file untouched.
XS="$TMP/xstate"; mkdir -p "$XS"; chmod 700 "$XS"
OLD=$(( ($(date +%s) - 90000) * 1000 )); NEW=$(( $(date +%s) * 1000 ))
printf '{"ts_ms":%s,"event":"Stop","agent":"claude","payload":{"m":"OLD-ENTRY"}}\n{"ts_ms":%s,"event":"Stop","agent":"claude","payload":{"m":"FRESH-ENTRY"}}\n' "$OLD" "$NEW" > "$XS/payload-dump.jsonl"; chmod 600 "$XS/payload-dump.jsonl"
AGENT_CONTEXT_DUMP=1 AGENT_CONTEXT_STATE_DIR="$XS" hk "$JR" claude UserPromptSubmit x1 '{"prompt":"p"}' >/dev/null
assert_no_match -q 'OLD-ENTRY' "$XS/payload-dump.jsonl"; grep -q 'FRESH-ENTRY' "$XS/payload-dump.jsonl"; grep -q '"event":"UserPromptSubmit"' "$XS/payload-dump.jsonl"
AGENT_CONTEXT_STATE_DIR="$XS" hk "$JR" claude UserPromptSubmit x1 '{"prompt":"p"}' >/dev/null   # dump off: fresh file stays
test -s "$XS/payload-dump.jsonl"
touch -d '2 days ago' "$XS/payload-dump.jsonl"
AGENT_CONTEXT_STATE_DIR="$XS" hk "$JR" claude UserPromptSubmit x1 '{"prompt":"p"}' >/dev/null   # dump off, file older than 24 h: deleted
test ! -e "$XS/payload-dump.jsonl"
printf '{"ts_ms":%s,"event":"Stop","agent":"claude","payload":{"m":"OLD-SHOW"}}\n' "$OLD" > "$XS/payload-dump.jsonl"
test -z "$(AGENT_CONTEXT_STATE_DIR="$XS" "$AC" dump --show 2>/dev/null)"                       # expired lines are not shown
hpass 'event journal: always on (names/timestamps/agent only, 0600, 300-line rotation, no values, fail-open, not for un-initialised repos); doctor WARNs with agent+event+field+reason when a field is missing and PASSes otherwise; dump auto-deletes after 24 h / per-entry'

# ---- D: the start card is a map (save type, Waiting/Next inline, status, pointers, recover) ~2000 chars; AGENTS.md block small ----
CD="$TMP/cardrepo"; mkrepo "$CD"; "$AC" init --repo "$CD" --project cardproj >/dev/null
card_of() { jq -r '.hookSpecificOutput.additionalContext'; }
# (1) handoff written by the agent, realistic content.
hk "$CD" claude SessionStart c1 '{"source":"startup"}' >/dev/null
hk "$CD" claude UserPromptSubmit c1 '{"prompt":"Please finish the invoice export: add the CSV writer, wire it to the /export route and make sure the totals match the PDF. Ask me before touching the billing tables."}' >/dev/null
hk "$CD" claude PostToolUse c1 '{"tool_name":"Edit","tool_input":{"file_path":"src/export/csv.py"},"tool_response":{"is_error":false}}' >/dev/null
hk "$CD" claude Stop c1 '{"last_assistant_message":"The CSV writer is in src/export/csv.py and the /export route returns it. Totals match the PDF for the three sample invoices I could find; I did not run the full suite yet because it needs the staging database. The remaining risk is rounding on multi-currency invoices, which I left as a TODO in the writer. I have not touched the billing tables, as requested."}' >/dev/null
( cd "$CD" && CLAUDE_SESSION_ID=c1 "$AC" handoff --harness claude --mode rotate --objective 'Invoice CSV export' --next-action 'Run the full suite against staging, then fix rounding for multi-currency invoices in src/export/csv.py' \
    --waiting-on $'OK to read the staging DB credentials from the vault\nDecision: round half-even or half-up for EUR/JPY?' --decisions 'CSV, not XLSX' --deployed 'nothing deployed' >/dev/null )
hk "$CD" claude SessionEnd c1 '{"reason":"clear"}' >/dev/null
C1="$(hk "$CD" claude SessionStart c2 '{"source":"clear"}' | card_of)"
echo "CARD SIZE (handoff written by agent, realistic): ${#C1} chars (target 2000, hard cap 8000)"
test "${#C1}" -le 2000
grep -q '^Save type: handoff scris de agent$' <<<"$C1"; assert_no_match -q 'salvare automata' <<<"$C1"
TOP1="${C1%%Recovery status*}"
grep -q '^WAITING ON USER:' <<<"$TOP1"; grep -q 'staging DB credentials' <<<"$TOP1"; grep -q '^NEXT ACTION: Run the full suite' <<<"$TOP1"
for k in 'Repo: cardproj' 'Branch:' 'HEAD:' 'Recovery status: EXACT PREDECESSOR RECOVERED' 'Handoff: .ai/state/HANDOFF.claude.md [present]' 'Archive:' 'agent-context recover'; do grep -qF "$k" <<<"$C1" || { echo "card lacks: $k"; exit 1; }; done
grep -q 'Last request: Please finish the invoice export' <<<"$C1"; grep -q 'Last reply: The CSV writer' <<<"$C1"
assert_no_match -q 'Durable handoff excerpt' <<<"$C1"; assert_no_match -q 'Decisions' <<<"$C1"; assert_no_match -q 'CSV, not XLSX' <<<"$C1"; assert_no_match -q 'nothing deployed' <<<"$C1"   # decisions/deployed stay in the file
assert_no_match -qE '^## ' <<<"$C1"
# (2) automatic save only (no handoff command): type says so, no WAITING/NEXT blocks.
CA="$TMP/cardauto"; mkrepo "$CA"; "$AC" init --repo "$CA" --project cardauto >/dev/null
hk "$CA" claude SessionStart a1 '{"source":"startup"}' >/dev/null
hk "$CA" claude UserPromptSubmit a1 '{"prompt":"AUTO-REQUEST refactor the parser"}' >/dev/null
hk "$CA" claude Stop a1 '{"last_assistant_message":"AUTO-REPLY parser split in two modules"}' >/dev/null
hk "$CA" claude SessionEnd a1 '{"reason":"clear"}' >/dev/null
C2="$(hk "$CA" claude SessionStart a2 '{"source":"clear"}' | card_of)"
echo "CARD SIZE (automatic save, realistic): ${#C2} chars"
test "${#C2}" -le 2000
grep -q '^Save type: salvare automata (fara Waiting/Decisions)$' <<<"$C2"; assert_no_match -q 'handoff scris de agent' <<<"$C2"
assert_no_match -q 'WAITING ON USER' <<<"$C2"; assert_no_match -q 'NEXT ACTION' <<<"$C2"
grep -q 'AUTO-REQUEST' <<<"$C2"; grep -q 'AUTO-REPLY' <<<"$C2"
# (3) nothing saved before: third type, and the no-rediscovery rule is present.
CN="$TMP/cardnone"; mkrepo "$CN"; "$AC" init --repo "$CN" --project cardnone >/dev/null
C3="$(hk "$CN" claude SessionStart n1 '{"source":"startup"}' | card_of)"
grep -q '^Save type: nicio salvare anterioara$' <<<"$C3"; grep -q 'NO EXACT PREDECESSOR' <<<"$C3"; grep -q 'do NOT search legacy handovers' <<<"$C3"
# (4) auto-saved predecessor + durable handoff with fields: shown, but labelled as coming from the durable file, type stays "automatic".
printf '# Session Handoff\n\n- HEAD: `%s`\n\n## Waiting on user\n\n- DURABLE-WAIT approve release\n\n## Next action\n\nDURABLE-NEXT tag v2\n' "$(git -C "$CA" rev-parse HEAD)" > "$CA/.ai/state/HANDOFF.md"
hk "$CA" claude UserPromptSubmit a2 '{"prompt":"x"}' >/dev/null; hk "$CA" claude SessionEnd a2 '{"reason":"clear"}' >/dev/null
C4="$(hk "$CA" claude SessionStart a3 '{"source":"clear"}' | card_of)"
grep -q '^WAITING ON USER (din HANDOFF.md durabil):' <<<"$C4"; grep -q 'DURABLE-NEXT tag v2' <<<"$C4"; grep -q '^Save type: salvare automata' <<<"$C4"
# (5) stress: maximal Waiting/Next/prompt/reply and many pointers stay inside the target (soft) and the hard cap.
CS="$TMP/cardstress"; mkrepo "$CS"; "$AC" init --repo "$CS" --project cardstress >/dev/null
BIG="$(python3 -c 'print("word "*400)')"
hk "$CS" claude SessionStart s1 '{"source":"startup"}' >/dev/null
hk "$CS" claude UserPromptSubmit s1 "$(jq -nc --arg p "$BIG" '{prompt:$p}')" >/dev/null
hk "$CS" claude Stop s1 "$(jq -nc --arg p "$BIG" '{last_assistant_message:$p}')" >/dev/null
( cd "$CS" && CLAUDE_SESSION_ID=s1 "$AC" handoff --harness claude --objective o --next-action "$BIG" --waiting-on "$(printf '%s\n%s\n%s' "$BIG" "$BIG" "$BIG")" >/dev/null )
hk "$CS" claude SessionEnd s1 '{"reason":"clear"}' >/dev/null
C5="$(hk "$CS" claude SessionStart s2 '{"source":"clear"}' | card_of)"
echo "CARD SIZE (stress, maximal fields): ${#C5} chars"
test "${#C5}" -le 2000; grep -q '^WAITING ON USER' <<<"$C5"; grep -q '^NEXT ACTION' <<<"$C5"
# (6) the AGENTS.md block that @AGENTS.md loads on every start stays small.
AB="$TMP/agentsblock"; mkrepo "$AB"; "$AC" init --repo "$AB" --project ab >/dev/null
AGB="$(wc -c < "$AB/AGENTS.md")"; echo "AGENTS.md block loaded at every start (via @AGENTS.md): $AGB chars (limit 1500); CLAUDE.md: $(wc -c < "$AB/CLAUDE.md") chars"
test "$AGB" -le 1500
grep -q 'root commit hash' "$AB/AGENTS.md"; grep -q 'do NOT search legacy handovers' "$AB/AGENTS.md"
hpass "card as a map: 'Save type' is correct for agent handoff / automatic save / none; Waiting + Next inline only when specified; no handoff excerpt; realistic card ${#C1}/${#C2} chars (<= 2000), stress ${#C5}; AGENTS.md block ${AGB} chars (<= 1500)"

# ---- F7: extended redaction (all fixtures are fake and assembled at run time) ----
python3 - "$AC" <<'PY'
import sys, importlib.machinery, importlib.util
l=importlib.machinery.SourceFileLoader('ac',sys.argv[1]); m=importlib.util.module_from_spec(importlib.util.spec_from_loader('ac',l)); l.exec_module(m)
F='Fake0'; L='Fake0Fake1Fake2Fake3Fake4Fake5Fake6Fake7'
tg='123456789:'+'AA'+L[:33]
# (input, secret that must disappear)
POS=[
 ('{"token":"%sjsontok"}'%F, F+'jsontok'), ('{"api_key": "%sjsonkey"}'%F, F+'jsonkey'), ('{"password":"pw 1"}', 'pw 1'),
 ('{"access_token":"ab"}', '"ab"'), ('body=\\"password\\":\\"%sesc\\"'%F, F+'esc'),
 ('key sk-ant-api03-'+L, L), ('key sk-'+L, L), ('key sk-proj-'+L, L), ('key AIza'+L[:35], L[:35]),
 ('bot '+tg, tg), ('https://api.telegram.org/bot'+tg+'/getMe', tg),
 ('ghp_'+L, L), ('github_pat_'+L, L), ('AKIA'+'FAKE'*4, 'AKIA'+'FAKE'*4),
 ('Authorization: Bearer '+L, L), ('Authorization: Bearer short1', 'short1'), ('cur'+'l -H "Authorization: Bearer '+'ab12" x', 'ab12'),
 ('cur' 'l -u admin:%spw https://x'%F, F+'pw'), ('cur' 'l -sSu admin:%spw x'%F, F+'pw'), ('cur' 'l --user=admin:%spw x'%F, F+'pw'),
 ('cur' 'l -s "http://h/?a=1&b=2" -u "admin:pa ss word" -v', 'pa ss word'), ("cur" "l -uadmin:'%s pw' x"%F, F+' pw'),
 ('sshpass -p %spw ssh u@h'%F, F+'pw'), ("sshpass -p 'pa ss' ssh u@h", 'pa ss'), ('sshpass -v -p%spw scp a b'%F, F+'pw'),
 ('password="%squoted"'%F, F+'quoted'),
]
for text,secret in POS:
    out=m.redact_text(text)
    assert secret not in out and 'REDACTED' in out, ('not masked',text,out)
    assert m.redact_text(out)==out, ('not stable (doctor would keep warning)',out,m.redact_text(out))
assert m.redact_text('note: "password=%squoted"'%F).endswith('[REDACTED:CRED]"')     # surrounding quote survives
NEG=[
 'HEAD 356ddff5a1b2c3d4e5f60718293a4b5c6d7e8f90', '- HEAD: `0123456789abcdef0123456789abcdef01234567`',
 '1234567890:0123456789abcdef0123456789abcdef01234567', 'sha256:'+'a1'*32,
 'Session: `9b9159fe-cf55-462c-92bb-1b2d6bf9e486`', 'claude --resume session_01AqN1Kp4DKWGEsHYq5Remma',
 'the token bucket and password reset flow are done', '{"max_tokens":"4096","tokenizer":"cl100k"}',
 'see task-runner-configuration-for-ci and sk-'+'spinner-chase-dot-animation', 'meeting at 12:30, ratio 100000:1',
 'curl -u admin https://example.com', 'curl https://example.com:8080/a@b', 'curl -s x | docker run -u 1000:1000 img',
 'sshpass -f ~/.pw ssh -p 2222 u@h', 'docker run -u 1000:1000 img', 'ssh -p 22 host',
]
for text in NEG: assert m.redact_text(text)==text, ('false positive',text,m.redact_text(text))
PY
# A secret passed in --note reaches HANDOFF.md masked (md and yaml), and doctor stays quiet afterwards.
FK='Fake0Fake1Fake2Fake3Fake4Fake5'
for FMT in md yaml; do
  RD="$TMP/redact-$FMT"; mkrepo "$RD"; "$AC" init --repo "$RD" --project "red-$FMT" --format "$FMT" >/dev/null
  hk "$RD" claude SessionStart r1 '{"source":"startup"}' >/dev/null
  ( cd "$RD" && CLAUDE_SESSION_ID=r1 "$AC" handoff --harness claude --objective o --next-action n \
      --note "deploy: sshpass -p ${FK}ssh ssh u@h; curl -u a:${FK}curl x; key sk-ant-api03-${FK}; {\"token\":\"${FK}json\"}; password=${FK}kv" >/dev/null )
  assert_no_match -q "$FK" "$RD/.ai/state/HANDOFF.claude.md"
  grep -q 'REDACTED:ANTHROPIC_KEY' "$RD/.ai/state/HANDOFF.claude.md"
  D="$("$AC" doctor --repo "$RD" || true)"; assert_no_match -q 'secret-shaped' <<<"$D"
done
# doctor warns about each committed file that holds a secret, without printing the secret.
for f in .ai/state/HANDOFF.md .ai/PROJECT.md AGENTS.md CLAUDE.md; do printf '\nkey sk-ant-api03-%s\n' "$FK" >> "$RD/$f"; done
D="$("$AC" doctor --repo "$RD" || true)"
for f in .ai/state/HANDOFF.md .ai/PROJECT.md AGENTS.md CLAUDE.md; do grep -qF "WARN $f contains secret-shaped text" <<<"$D"; done
assert_no_match -qF "$FK" <<<"$D"
hpass 'extended redaction: every new pattern masked and stable, no false positives on git hashes / session ids / plain text; --note secret reaches HANDOFF.md masked (md+yaml); doctor WARNs per committed file without echoing the secret'

# ---- F1: repeated --waiting-on / --deployed are combined, limits apply to the combined list ----
F1="$TMP/f1"; mkrepo "$F1"; "$AC" init --repo "$F1" --project f1 >/dev/null
hk "$F1" claude SessionStart f1a '{"source":"startup"}' >/dev/null
hk "$F1" claude UserPromptSubmit f1a '{"prompt":"f1 work"}' >/dev/null
( cd "$F1" && CLAUDE_SESSION_ID=f1a "$AC" handoff --harness claude --objective o --next-action n --waiting-on WAIT-ONE --waiting-on WAIT-TWO --deployed DEP-ONE --deployed DEP-TWO >/dev/null )
for k in WAIT-ONE WAIT-TWO DEP-ONE DEP-TWO; do grep -qx -- "- $k" "$F1/.ai/state/HANDOFF.claude.md"; done
hk "$F1" claude SessionEnd f1a '{"reason":"clear"}' >/dev/null
F1C="$(hk "$F1" claude SessionStart f1b '{"source":"clear"}' | card_of)"
grep -qx -- '- WAIT-ONE' <<<"$F1C"; grep -qx -- '- WAIT-TWO' <<<"$F1C"
# Negative: the caps count the combined list (flags and newlines together).
( cd "$F1" && CLAUDE_SESSION_ID=f1b "$AC" handoff --harness claude --objective o --next-action n --waiting-on "$(printf 'W1\nW2')" --waiting-on W3 --waiting-on W4-OVER --deployed D1 --deployed D2 --deployed D3-OVER >/dev/null )
grep -qx -- '- W3' "$F1/.ai/state/HANDOFF.claude.md"; grep -qx -- '- D2' "$F1/.ai/state/HANDOFF.claude.md"
assert_no_match -q 'W4-OVER\|D3-OVER' "$F1/.ai/state/HANDOFF.claude.md"
hpass 'F1: repeated --waiting-on/--deployed all reach HANDOFF.md and the card; 3/2 line caps apply to the combined list'

# ---- F2: one handoff file per agent; no blocking, newest wins, the other agent's open items stay visible ----
F2="$TMP/f2"; mkrepo "$F2"; "$AC" init --repo "$F2" --project f2 >/dev/null
f2h() { # f2h <harness> <sid> <objective> <waiting> [yaml]
  ( cd "$F2" && AGENT_CONTEXT_FORMAT="${5:-md}" "$AC" handoff --harness "$1" --session-id "$2" --objective "$3" --next-action "NEXT-$3" --waiting-on "$4" )
}
f2start() { hk "$F2" "$1" SessionStart "$2" '{"source":"startup"}' | card_of; }
f2work() { for i in 1 2; do hk "$F2" "$1" UserPromptSubmit "$2" '{"prompt":"work"}' >/dev/null; hk "$F2" "$1" Stop "$2" '{"last_assistant_message":"ok"}' >/dev/null; done; }
f2end() { hk "$F2" "$1" SessionEnd "$2" '{"reason":"other"}' >/dev/null; }
H2="$F2/.ai/state"
f2start claude f2a >/dev/null; f2work claude f2a; f2start codex f2b >/dev/null; f2work codex f2b
# both agents active: each writes its own file at once, nothing is blocked or overwritten.
grep -q '^Handoff saved: .*HANDOFF.codex.md' <<<"$(f2h codex f2b F2-CODEX WAIT-CODEX)"
grep -q '^Handoff saved: .*HANDOFF.claude.md' <<<"$(f2h claude f2a F2-CLAUDE WAIT-CLAUDE)"
grep -q F2-CODEX "$H2/HANDOFF.codex.md"; grep -q F2-CLAUDE "$H2/HANDOFF.claude.md"
assert_no_match -q F2-CODEX "$H2/HANDOFF.claude.md"; grep -q 'bootstrap placeholder' "$H2/HANDOFF.md"
assert_rc 1 git -C "$F2" check-ignore -q .ai/state/HANDOFF.claude.md
f2end claude f2a; f2end codex f2b
# newest by the date inside the file wins, even when the older file has the newer mtime.
touch "$H2/HANDOFF.codex.md"
C="$(f2start claude f2c)"
grep -qF 'Handoff: .ai/state/HANDOFF.claude.md [present]' <<<"$C"
grep -q -- '- WAIT-CLAUDE' <<<"$C"; grep -q -- '- (codex) WAIT-CODEX' <<<"$C"
# once a session that started after the codex file writes its own handoff, the old item is gone.
f2end claude f2c; sleep 1.1; f2start claude f2d >/dev/null; f2work claude f2d
f2h claude f2d F2-LATER WAIT-LATER >/dev/null; f2end claude f2d
assert_no_match -q 'WAIT-CODEX' <<<"$(f2start claude f2e)"
f2end claude f2e
# two windows of one agent: the later write is told which unseen items it replaces; a sequential one is not.
f2start claude f2x >/dev/null; f2work claude f2x; f2start claude f2y >/dev/null; f2work claude f2y
sleep 1.1; assert_no_match -q '^Replaced' <<<"$(f2h claude f2x F2-X WAIT-X)"
grep -q '^Replaced .*WAIT-X' <<<"$(f2h claude f2y F2-Y WAIT-Y)"
assert_no_match -q '^Replaced' <<<"$(f2h claude f2y F2-Y2 WAIT-Y2)"
# YAML files are ordered and read the same way.
sleep 1.1; f2start codex f2z >/dev/null; f2work codex f2z; f2h codex f2z F2-YAML WAIT-YAML yaml >/dev/null
C="$(f2start claude f2w)"; grep -qF 'Handoff: .ai/state/HANDOFF.codex.md' <<<"$C"; grep -q 'WAIT-YAML' <<<"$C"
# a project initialised before this change (only HANDOFF.md un-ignored) is repaired by the first handoff.
sed -i '/HANDOFF\.\(claude\|codex\)/d' "$F2/.gitignore"
grep -q 'WARN commit = true but .ai/state/HANDOFF.claude.md is ignored' <<<"$("$AC" doctor --repo "$F2" || true)"
f2h claude f2w F2-FIX WAIT-FIX >/dev/null
assert_rc 1 git -C "$F2" check-ignore -q .ai/state/HANDOFF.claude.md
hpass 'F2: one handoff file per agent, no blocking; newest by content wins; other agent open items shown until superseded; same-agent replace is reported; .gitignore self-repairs'

# ---- F2b: session start and handoff inside the same second, both orders, plus states saved at whole seconds ----
SS="$TMP/samesecond"; mkrepo "$SS"; "$AC" init --repo "$SS" --project samesecond >/dev/null
AGENT_CONTEXT_STATE_DIR="$TMP/samesecond-state" python3 "$ROOT_DIR/tests/same_second.py" "$AC" "$SS"
hpass 'F2b: no false "Replaced" when a handoff precedes the session start within one second; a later one still warns; whole-second states handled'

# ---- F3: "Last request" skips the handoff command itself (/handoff and $handoff) ----
F3="$TMP/f3"; mkrepo "$F3"; "$AC" init --repo "$F3" --project f3 >/dev/null
f3card() { # f3card <harness> <sid> <handoff-prompt> [finish: stop|nostop] [repeats]
  hk "$F3" "$1" SessionStart "$2" '{"source":"startup"}' >/dev/null
  hk "$F3" "$1" UserPromptSubmit "$2" "{\"prompt\":\"REAL-$2 add export\"}" >/dev/null
  hk "$F3" "$1" Stop "$2" '{"last_assistant_message":"done"}' >/dev/null
  for i in $(seq "${5:-1}"); do
    hk "$F3" "$1" UserPromptSubmit "$2" "$(jq -nc --arg p "$3" '{prompt:$p}')" >/dev/null
    [ "${4:-stop}" = stop ] && hk "$F3" "$1" Stop "$2" '{"last_assistant_message":"handoff written"}' >/dev/null
  done
  hk "$F3" "$1" SessionEnd "$2" '{"reason":"clear"}' >/dev/null
  hk "$F3" "$1" SessionStart "$2-next" '{"source":"clear"}' | card_of
  hk "$F3" "$1" SessionEnd "$2-next" '{"reason":"other"}' >/dev/null
}
export TMUX_PANE='%f3'
grep -q '^Last request: REAL-s1' <<<"$(f3card claude s1 '/handoff')"
grep -q '^Last request: REAL-s2' <<<"$(f3card codex s2 '$handoff')"
grep -q '^Last request: REAL-s3' <<<"$(f3card codex s3 '[$handoff](/x/SKILL.md) scurt' nostop)"
grep -q '^Last request: REAL-s4' <<<"$(f3card claude s4 '/handoff' stop 4)"   # real request older than the kept turns
grep -q '^Last request: /handoffs are slow' <<<"$(f3card claude s5 '/handoffs are slow')"   # negative: not the command
grep -q '^Unfinished request: fix the handoff bug' <<<"$(f3card claude s6 'fix the handoff bug' nostop)"
unset TMUX_PANE
hpass 'F3: Last request skips /handoff and $handoff (also unfinished or repeated); ordinary prompts mentioning handoff are kept'

# ---- F4: the card no longer asks for acknowledge; the command itself still works ----
assert_no_match -q 'acknowledge' <<<"$C1$C2$C3"
grep -q '^Recover: agent-context recover' <<<"$C1"
grep -q 'Acknowledged handoff: status=accepted' <<<"$("$AC" acknowledge --repo "$CN" --harness codex --session-id n1 --status accepted)"
hpass 'F4: card has no acknowledge line; agent-context acknowledge still records'

# ---- F5: dump --on/--off flag works without the environment variable; limits remove the flag ----
unset AGENT_CONTEXT_DUMP
F5="$TMP/f5"; mkrepo "$F5"; "$AC" init --repo "$F5" --project f5 >/dev/null
FLAG="$AGENT_CONTEXT_STATE_DIR/dump.on"; DUMPF="$AGENT_CONTEXT_STATE_DIR/payload-dump.jsonl"
"$AC" dump --clear >/dev/null
hk "$F5" codex SessionStart f5a '{"source":"startup"}' >/dev/null
test ! -e "$DUMPF"                                            # negative: no flag, no variable
"$AC" dump --on >/dev/null; test "$(stat -c %a "$FLAG")" = 600
hk "$F5" codex SessionEnd f5a '{"reason":"F5-REASON"}' >/dev/null
grep -q 'F5-REASON' <<<"$("$AC" dump --show 2>/dev/null)"
"$AC" dump --off >/dev/null; test ! -e "$FLAG"
hk "$F5" codex SessionStart f5b '{"source":"F5-AFTER-OFF"}' >/dev/null
assert_no_match -q 'F5-AFTER-OFF' "$DUMPF"; grep -q 'F5-REASON' "$DUMPF"   # --off keeps what was recorded
# 24 h: an expired flag is removed and nothing more is recorded.
"$AC" dump --clear >/dev/null; python3 -c 'import time;print(int((time.time()-90000)*1000))' > "$FLAG"
hk "$F5" codex SessionStart f5c '{"source":"startup"}' >/dev/null
test ! -e "$FLAG"; test ! -e "$DUMPF"
# 200 events since --on: flag removed; older events from before --on do not count.
python3 -c 'import json,time;t=int(time.time()*1000)-60000;[print(json.dumps({"ts_ms":t})) for _ in range(200)]' > "$DUMPF"
"$AC" dump --on >/dev/null
hk "$F5" codex UserPromptSubmit f5c '{"prompt":"one"}' >/dev/null; test -e "$FLAG"
python3 -c 'import json,time;t=int(time.time()*1000);[print(json.dumps({"ts_ms":t})) for _ in range(199)]' > "$DUMPF"
hk "$F5" codex UserPromptSubmit f5c '{"prompt":"two"}' >/dev/null
test ! -e "$FLAG"; test "$(wc -l < "$DUMPF")" = 200
"$AC" dump --clear >/dev/null
hpass 'F5: dump --on records without the variable, --off stops, flag removed after 24 h or 200 events'

# ---- F1b: omitted fields are reported; explicit nespecificat is silent and keeps earlier values ----
FM="$TMP/fm"; mkrepo "$FM"; "$AC" init --repo "$FM" --project fm >/dev/null
hk "$FM" claude SessionStart m1 '{"source":"startup"}' >/dev/null
hk "$FM" claude UserPromptSubmit m1 '{"prompt":"fm work"}' >/dev/null
fmh() { ( cd "$FM" && CLAUDE_SESSION_ID=m1 "$AC" handoff --harness claude --objective o --next-action n "$@" ); }
grep -q '^Missing: --waiting-on, --decisions, --deployed\.' <<<"$(fmh)"
assert_no_match -q '^Missing:' <<<"$(fmh --waiting-on nespecificat --decisions nespecificat --deployed nespecificat)"
assert_no_match -q '^Missing:' <<<"$(fmh --waiting-on KEEP-WAIT --decisions KEEP-DEC --deployed KEEP-DEP)"
assert_no_match -q '^Missing:' <<<"$(fmh --waiting-on nespecificat)"
for k in KEEP-WAIT KEEP-DEC KEEP-DEP; do grep -qx -- "- $k" "$FM/.ai/state/HANDOFF.claude.md"; done
for f in "$ROOT_DIR"/skills/*/SKILL.md; do for fl in objective next-action waiting-on decisions deployed; do grep -qF -- "--$fl '...'" "$f"; done; done
hpass 'F1b: Missing line for omitted fields only; nespecificat keeps earlier values; both skills carry the full template'

# ---- F8: a session that died without SessionEnd (crash, power loss) is still the predecessor ----
F8="$TMP/f8"; mkrepo "$F8"; "$AC" init --repo "$F8" --project f8 >/dev/null
f8() { hk "$F8" claude "$@"; }
f8set() { python3 - "$AGENT_CONTEXT_STATE_DIR" "$1" "$2" <<'PY'
import json,sys,glob,time
for f in glob.glob(sys.argv[1]+'/repos/*/*/*'+sys.argv[2]+'/state.json'):
    s=json.load(open(f)); t=int(time.time())-int(sys.argv[3]); s['updated_epoch']=s['activity_epoch']=t; json.dump(s,open(f,'w'))
PY
}
f8card() { f8 SessionStart "$1" '{"source":"startup"}' | card_of; }
f8 SessionStart f8old '{"source":"startup"}' >/dev/null; f8 UserPromptSubmit f8old '{"prompt":"F8-OLD-CLOSED"}' >/dev/null
f8 Stop f8old '{"last_assistant_message":"ok"}' >/dev/null; f8 SessionEnd f8old '{"reason":"other"}' >/dev/null; f8set f8old 7200
f8 SessionStart f8dead '{"source":"startup"}' >/dev/null; f8 UserPromptSubmit f8dead '{"prompt":"F8-BEFORE-POWER-LOSS"}' >/dev/null; f8set f8dead 3600
f8 SessionStart f8empty '{"source":"startup"}' >/dev/null    # newer but empty: never a predecessor
grep -q '^Unfinished request: F8-BEFORE-POWER-LOSS' <<<"$(f8card f8next)"
# negative: closing an idle older window later does not make it the newest work.
f8 SessionStart f8idle '{"source":"startup"}' >/dev/null; f8 UserPromptSubmit f8idle '{"prompt":"F8-IDLE-WINDOW"}' >/dev/null; f8set f8idle 5000
f8 SessionEnd f8idle '{"reason":"other"}' >/dev/null
C="$(f8card f8later)"; grep -q 'F8-BEFORE-POWER-LOSS' <<<"$C"; assert_no_match -q 'F8-IDLE-WINDOW' <<<"$C"
hpass 'F8: after a crash the dead session (prompt kept) is the predecessor, hours later too; empty and merely-closed idle sessions do not take its place'

# ---- F9: recover shows the content of a resumed session; a reply is not attributed to an unfinished request ----
F9="$TMP/f9"; mkrepo "$F9"; "$AC" init --repo "$F9" --project f9 >/dev/null
f9() { hk "$F9" claude "$@"; }
f9 SessionStart f9a '{"source":"startup"}' >/dev/null; f9 UserPromptSubmit f9a '{"prompt":"first"}' >/dev/null
f9 Stop f9a '{"last_assistant_message":"F9-OLD-REPLY"}' >/dev/null; f9 UserPromptSubmit f9a '{"prompt":"F9-UNFINISHED"}' >/dev/null
f9 SessionEnd f9a '{"reason":"prompt_input_exit"}' >/dev/null
C="$(f9 SessionStart f9b '{"source":"startup"}' | card_of)"
grep -q '^Unfinished request: F9-UNFINISHED' <<<"$C"; grep -q '^Reply to the previous request: F9-OLD-REPLY' <<<"$C"; assert_no_match -q '^Last reply:' <<<"$C"
f9 SessionEnd f9b '{"reason":"other"}' >/dev/null
f9 SessionStart f9a '{"source":"resume"}' >/dev/null    # empty state with the same id
grep -q '^Unfinished request (no reply saved): F9-UNFINISHED' <<<"$("$AC" recover --repo "$F9" --session f9a)"
# negative: without an unfinished request the label stays "Last reply".
f9 UserPromptSubmit f9a '{"prompt":"next"}' >/dev/null; f9 Stop f9a '{"last_assistant_message":"F9-DONE"}' >/dev/null
f9 SessionEnd f9a '{"reason":"clear"}' >/dev/null
C="$(f9 SessionStart f9c '{"source":"startup"}' | card_of)"; grep -q '^Last reply: F9-DONE' <<<"$C"; assert_no_match -q '^Reply to the previous' <<<"$C"
hpass 'F9: recover --session skips the empty resumed state; card labels the earlier reply when a request is unfinished'

# ---- R1: a durable handoff without a predecessor session: the card uses it and does not ask for the workstream ----
R1="$TMP/r1"; mkrepo "$R1"; "$AC" init --repo "$R1" --project r1 >/dev/null
r1card() { AGENT_CONTEXT_STATE_DIR="$TMP/r1-state-$1" hk "$R1" claude SessionStart "$1" '{"source":"startup"}' | card_of; }
# negative: neither a handoff nor a predecessor: the request stays.
C="$(r1card r1none)"; grep -q '^No predecessor: .*ask for the workstream' <<<"$C"
# positive: HANDOFF.claude.md exists, the session state is gone (other machine, purged state).
AGENT_CONTEXT_STATE_DIR="$TMP/r1-state-old" hk "$R1" claude SessionStart r1old '{"source":"startup"}' >/dev/null
AGENT_CONTEXT_STATE_DIR="$TMP/r1-state-old" "$AC" handoff --repo "$R1" --harness claude --session-id r1old --objective 'R1-OBJ' --next-action 'R1-NEXT' --waiting-on 'R1-WAIT' >/dev/null
C="$(r1card r1new)"
grep -q '^NEXT ACTION: R1-NEXT' <<<"$C"; grep -q 'R1-WAIT' <<<"$C"; grep -q '^Handoff: .ai/state/HANDOFF.claude.md \[present\]' <<<"$C"
if grep -qi 'workstream' <<<"$C"; then echo 'R1: card with a durable handoff still asks for the workstream'; exit 1; fi
grep -q '^No predecessor session: continue from .ai/state/HANDOFF.claude.md' <<<"$C"
# negative: a handoff from an unrelated history is ignored, so the request stays.
printf '# Session Handoff\n\n- HEAD: `%s`\n\n## Next action\n\nR1-FOREIGN\n' 0123456789abcdef0123456789abcdef01234567 > "$R1/.ai/state/HANDOFF.claude.md"
C="$(r1card r1foreign)"; grep -q 'ask for the workstream' <<<"$C"
# the managed AGENTS.md block says the same as the card.
grep -q 'names no durable handoff' "$R1/AGENTS.md"
hpass 'R1: with a durable handoff and no predecessor the card continues from it; without one it still asks for the workstream'

# ---- D1: delegated child leaves no trace; `event` records a delegation without content ----
DG="$TMP/delegrepo"; mkrepo "$DG"; "$AC" init --repo "$DG" --project deleg >/dev/null
dg_parent() { hk "$DG" claude SessionStart par '{"source":"startup"}' >/dev/null; hk "$DG" claude UserPromptSubmit par '{"prompt":"PARENT-TASK"}' >/dev/null; hk "$DG" claude Stop par '{"last_assistant_message":"ok"}' >/dev/null; }
dg_child() { hk "$DG" claude SessionStart kid '{"source":"startup"}'; hk "$DG" claude UserPromptSubmit kid '{"prompt":"CHILD-TASK"}'; hk "$DG" claude Stop kid '{"last_assistant_message":"ok"}'; hk "$DG" claude SessionEnd kid '{"reason":"clear"}'; }
dg_parent
SNAP="$(find "$AGENT_CONTEXT_STATE_DIR" -type f -exec md5sum {} + | sort)"
test "$(AGENT_DELEGATE_DEPTH=1 dg_child | sort -u)" = '{}'
test "$(find "$AGENT_CONTEXT_STATE_DIR" -type f -exec md5sum {} + | sort)" = "$SNAP"
grep -q '^Last request: PARENT-TASK' <<<"$(hk "$DG" claude SessionStart next1 '{"source":"startup"}' | jq -r '.hookSpecificOutput.additionalContext')"
( cd "$DG" && AGENT_DELEGATE_DEPTH=1 assert_rc 4 "$AC" handoff --harness claude --session-id par --objective o --next-action n 2>/dev/null )
test ! -e "$DG/.ai/state/HANDOFF.claude.md"
# Negative control: without the variable the same child does take over the card.
# sleep 1: the predecessor is the session with the latest activity, kept in whole seconds (activity_epoch). If the parent
# and the child work within the same second they tie and the parent wins, so this check failed intermittently.
sleep 1
AGENT_DELEGATE_DEPTH=0 dg_child >/dev/null
grep -q '^Last request: CHILD-TASK' <<<"$(hk "$DG" claude SessionStart next2 '{"source":"startup"}' | jq -r '.hookSpecificOutput.additionalContext')"
"$AC" event --repo "$DG" --type delegation --id d-1 --target codex --mode read-only --duration 7 --exit-code 0
DGF="$(find "$AGENT_CONTEXT_STATE_DIR/repos" -name delegations.jsonl)"
jq -e '.id=="d-1" and .target=="codex" and .mode=="read-only" and .duration_s==7 and .exit_code==0 and (keys|length)==7' "$DGF" >/dev/null
test "$(stat -c %a "$DGF")" = 600
# Not opted in: no-op. Delegated child: no-op.
DGN="$TMP/delegnoinit"; mkrepo "$DGN"; "$AC" event --repo "$DGN" --type delegation --id d-2 --target claude --mode write --duration 1 --exit-code 6
AGENT_DELEGATE_DEPTH=1 "$AC" event --repo "$DG" --type delegation --id d-3 --target claude --mode write --duration 1 --exit-code 0
test "$(cat "$DGF" | wc -l)" = 1; test "$(find "$AGENT_CONTEXT_STATE_DIR/repos" -name delegations.jsonl | wc -l)" = 1
hpass 'D1: hooks and handoff of a delegated child (AGENT_DELEGATE_DEPTH) leave the parent card and state untouched; `event` stores ids and numbers only, opt-in'
