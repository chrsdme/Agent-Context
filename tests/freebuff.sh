# Freebuff adapter v0 (no hooks). Sourced by selftest.sh after hardening.sh (uses $AC, $TMP, mkrepo, hk, card_of, hpass).
no() { if "$@"; then echo "negative assertion failed: $*"; exit 1; fi; }  # a bare `! cmd` never trips set -e

# ---- G1: --harness freebuff, handoff file only, cards in both directions ----
FB="$TMP/fb1"; mkrepo "$FB"; "$AC" init --repo "$FB" --project fb1 >/dev/null
fbh() { "$AC" handoff --repo "$FB" --harness freebuff "$@"; }
fbc() { hk "$FB" claude SessionStart "$1" '{"source":"startup"}' | card_of; }
fbc fbc1 >/dev/null   # a Claude session that is already open before Freebuff hands off
CLAUDE_SESSION_ID=not-mine fbh --objective 'pick a colour' --next-action 'wait' --waiting-on 'choose colour FB-11' --decisions 'nespecificat' --deployed 'nespecificat' >"$TMP/fb1.out"
grep -q '^Handoff saved: .*HANDOFF\.freebuff\.md' "$TMP/fb1.out"; no grep -q 'Claim check' "$TMP/fb1.out"
F="$FB/.ai/state/HANDOFF.freebuff.md"
grep -q '^- choose colour FB-11' "$F"; grep -q '^- Harness: freebuff' "$F"; grep -q '^- Session: `fb-[0-9]\{8\}-[0-9]\{6\}-[0-9a-f]\{6\}`' "$F"
no grep -q 'not-mine' "$F"
test -z "$(find "$AGENT_CONTEXT_STATE_DIR/repos" -path '*active/freebuff-*')"
C="$(fbc fbc0)"; grep -q '^WAITING ON USER' <<<"$C"; grep -q '^- choose colour FB-11' <<<"$C"
grep -q 'HANDOFF\.freebuff\.md' <<<"$C"
# That older Claude session hands off later: Freebuff's item stays under ALSO.
sleep 0.05; "$AC" handoff --repo "$FB" --harness claude --session-id fbc1 --waiting-on 'CLAUDE-ITEM' >/dev/null
C="$(fbc fbc2)"; grep -q '^- CLAUDE-ITEM' <<<"$C"; grep -q '^- (freebuff) choose colour FB-11' <<<"$C"
# Freebuff hands off after that: it leads, and never hides Claude's open item (it received no start card).
sleep 0.05; fbh --waiting-on 'FB-12' >"$TMP/fb1.out"
grep -q '^Replaced the previous freebuff handoff. .*FB-11' "$TMP/fb1.out"; grep -q '^Missing: --decisions, --deployed' "$TMP/fb1.out"
C="$(fbc fbc3)"; grep -q '^- FB-12' <<<"$C"; grep -q '^- (claude) CLAUDE-ITEM' <<<"$C"; no grep -q 'FB-11' <<<"$C"
# Also when the predecessor itself had handed off (card must follow the newer Freebuff file).
sleep 0.05; "$AC" handoff --repo "$FB" --harness claude --session-id fbc3 --waiting-on 'CLAUDE-2' >/dev/null
sleep 0.05; fbh --waiting-on 'FB-13' >/dev/null
C="$(fbc fbc4)"; test "$(grep -A1 '^WAITING ON USER' <<<"$C" | tail -1)" = '- FB-13'; grep -q '^- (claude) CLAUDE-2' <<<"$C"
# Existing rule, unchanged: a Claude session started after the Freebuff handoff saw it on its card, so its handoff hides it.
sleep 1.1; fbc fbc5 >/dev/null; "$AC" handoff --repo "$FB" --harness claude --session-id fbc5 --waiting-on 'CLAUDE-3' >/dev/null
C="$(fbc fbc6)"; grep -q '^- CLAUDE-3' <<<"$C"; no grep -q 'FB-13' <<<"$C"
# YAML format is read back the same way.
FBY="$TMP/fb-yaml"; mkrepo "$FBY"; "$AC" init --repo "$FBY" --project fby --format yaml >/dev/null
"$AC" handoff --repo "$FBY" --harness freebuff --waiting-on 'YAML-ITEM' >/dev/null
grep -q '^harness: freebuff' "$FBY/.ai/state/HANDOFF.freebuff.md"
grep -q '^- YAML-ITEM' <<<"$(hk "$FBY" claude SessionStart y1 '{"source":"startup"}' | card_of)"
# Negative: not initialized / manifest of another repository => exit 4, nothing written.
NI="$TMP/fb-noinit"; mkrepo "$NI"; rc=0; "$AC" handoff --repo "$NI" --harness freebuff --waiting-on x >/dev/null 2>&1 || rc=$?
test "$rc" = 4; test ! -e "$NI/.ai"; test ! -e "$NI/.gitignore"
mkdir -p "$NI/.ai"; cp "$FB/.ai/project-context.toml" "$NI/.ai/"; rc=0; "$AC" handoff --repo "$NI" --harness freebuff --waiting-on x >/dev/null 2>&1 || rc=$?
test "$rc" = 4; test ! -e "$NI/.ai/state"
# Negative: hooked agents still need their session state; unknown harness and `hook --harness freebuff` are refused.
rc=0; "$AC" handoff --repo "$FBY" --harness codex >/dev/null 2>&1 || rc=$?; test "$rc" = 4
no "$AC" handoff --repo "$FB" --harness freebuf >/dev/null 2>&1
no "$AC" hook --harness freebuff </dev/null >/dev/null 2>&1
# acknowledge accepts it; doctor reports the skill only when installed.
"$AC" acknowledge --repo "$FB" --harness freebuff --status accepted >/dev/null
no grep -q 'Freebuff configuration' <<<"$("$AC" doctor --repo "$FB")"
hpass 'G1: --harness freebuff writes only HANDOFF.freebuff.md (generated id, no state); cards in both directions keep the other agent items; refused without a matching manifest'

# ---- G2: the Freebuff skill keeps the same guard rails as the Claude/Codex ones ----
SK="$ROOT_DIR/skills/freebuff-handoff/SKILL.md"
test "$(head -1 "$SK")" = '---'; grep -qx 'name: handoff' "$SK"; grep -q '^description: .\{20,\}' "$SK"
for k in 'agent-context recover --harness freebuff' 'agent-context handoff --harness freebuff --mode rotate' '--objective' '--next-action' '--waiting-on' '--decisions' '--deployed' '`Missing:`' '`Handoff saved:`' 'Example. The user said:'; do grep -qF -- "$k" "$SK" || { echo "freebuff skill lacks: $k"; exit 1; }; done
no grep -qE -- '--harness (claude|codex)' "$SK"
# The worked example must be accepted by the CLI exactly as written, with no Missing line.
EX="$(sed -n 's/^ *Correct flags: `\(.*\)`$/\1/p' "$SK")"; test -n "$EX"
eval "\"\$AC\" handoff --repo \"\$FB\" --harness freebuff $EX" > "$TMP/fb2.out"; no grep -q '^Missing:' "$TMP/fb2.out"
grep -q '^- the server name' "$F"; grep -q '^- the budget' "$F"
hpass 'G2: Freebuff skill has the five flags, the worked example (accepted by the CLI) and the Missing: step, and never names another harness'

# ---- G3: install.sh --freebuff copies only the skill; hooks.json and mcp.json stay byte-identical ----
IH="$TMP/fbhome"; mkdir -p "$IH/.agents" "$IH/.freebuff" "$IH/.claude" "$IH/.codex"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"true"}]}]}}' > "$IH/.agents/hooks.json"
printf '{ "mcpServers": {} }\n' > "$IH/.agents/mcp.json"; cp "$IH/.agents/mcp.json" "$IH/.freebuff/mcp.json"
snapshot() { (cd "$IH" && find . -type f -exec md5sum {} + | sort -k2); }
inst() { HOME="$IH" AGENT_CONTEXT_STATE_DIR="$IH/state" bash "$ROOT_DIR/install.sh" "$@"; }
B="$(snapshot)"; inst --freebuff --dry-run > "$TMP/fb3.out"; test "$(snapshot)" = "$B"
grep -qF "write   $IH/.agents/skills/handoff/SKILL.md  (new file)" "$TMP/fb3.out"; grep -q '^WARNING: ' "$TMP/fb3.out"
inst --freebuff >/dev/null
cmp -s "$SK" "$IH/.agents/skills/handoff/SKILL.md"
test "$(snapshot | grep -v ' ./.agents/skills/handoff/SKILL.md$')" = "$B"   # the only new file, everything else byte-identical
A="$(snapshot)"; inst --freebuff >/dev/null; test "$(snapshot)" = "$A"     # idempotent: no backup
grep -q 'already up to date' <<<"$(inst --freebuff --dry-run)"
# A modified skill is backed up on install and left alone on uninstall.
echo 'mine' >> "$IH/.agents/skills/handoff/SKILL.md"
grep -q '^Left .* in place (modified since install)' <<<"$(inst --freebuff --uninstall)"; grep -qx mine "$IH/.agents/skills/handoff/SKILL.md"
inst --freebuff >/dev/null
test "$(find "$IH/.agents/skills/handoff" -name 'SKILL.md.backup-*' | wc -l)" = 1; grep -qx mine "$IH"/.agents/skills/handoff/SKILL.md.backup-*
rm "$IH"/.agents/skills/handoff/SKILL.md.backup-*
inst --freebuff --uninstall --dry-run >/dev/null; test -e "$IH/.agents/skills/handoff/SKILL.md"
inst --freebuff --uninstall >/dev/null; test ! -e "$IH/.agents/skills/handoff"; test "$(snapshot)" = "$B"
rc=0; inst --freebuff --uninstall --purge-state >/dev/null 2>&1 || rc=$?; test "$rc" = 2
# With a current binary there is no warning.
mkdir -p "$IH/.local/bin"; install -m 0755 "$AC" "$IH/.local/bin/agent-context"
no grep -q '^WARNING' <<<"$(inst --freebuff)"
hpass 'G3: install.sh --freebuff adds only the skill (dry-run, backup, idempotent, uninstall); hooks.json and mcp.json unchanged; warns about an old binary'

# ---- G4: `recover` prints the SessionStart card; Freebuff sees a Claude handoff through it ----
RC="$TMP/fb-rec"; mkrepo "$RC"; "$AC" init --repo "$RC" --project fbrec >/dev/null
"$AC" handoff --repo "$RC" --harness freebuff --waiting-on 'choose colour FB-11' >/dev/null
# Freebuff only, no hook ever ran: items are there, and recover writes nothing.
B="$(find "$AGENT_CONTEXT_STATE_DIR" "$RC" -type f -exec md5sum {} + | sort -k2)"
R="$("$AC" recover --repo "$RC" --harness freebuff)"
grep -q '^PROJECT RECOVERY CONTEXT' <<<"$R"; grep -q '^- choose colour FB-11' <<<"$R"
test "$(find "$AGENT_CONTEXT_STATE_DIR" "$RC" -type f -exec md5sum {} + | sort -k2)" = "$B"
test "$("$AC" recover --repo "$RC")" = "$R"
# Reverse direction: a newer Claude handoff leads the card Freebuff reads.
hk "$RC" claude SessionStart r1 '{"source":"startup"}' >/dev/null; hk "$RC" claude UserPromptSubmit r1 '{"prompt":"claude work"}' >/dev/null
sleep 0.05; "$AC" handoff --repo "$RC" --harness claude --session-id r1 --waiting-on 'CLAUDE-NEW' >/dev/null
R="$("$AC" recover --repo "$RC" --harness freebuff)"; grep -q '^- CLAUDE-NEW' <<<"$R"; no grep -q 'FB-11' <<<"$(grep '^WAITING' -A1 <<<"$R")"
# Same text as the card a new Claude session gets (apart from the session counters, which its own start changes).
C="$(hk "$RC" claude SessionStart r2 '{"source":"startup"}' | card_of)"
R="$(CLAUDE_SESSION_ID=r2 "$AC" recover --repo "$RC")"; test "$R" = "$C"
test "${#R}" -le 8000
# --session still prints that session in full; an uninitialized repo gets no card.
grep -q '^# Session Handoff' <<<"$("$AC" recover --repo "$RC" --session r1)"
no grep -q 'PROJECT RECOVERY CONTEXT' <<<"$("$AC" recover --repo "$TMP/fb-noinit")"
hpass 'G4: recover prints the SessionStart card (same text), works without any hook, writes nothing; --session keeps the full view'

# ---- G5: HANDOFF.freebuff.md follows the same .gitignore rules as the other two ----
FILES='.ai/state/HANDOFF.claude.md .ai/state/HANDOFF.codex.md .ai/state/HANDOFF.freebuff.md'
ig() { git -C "$1" check-ignore --no-index -q "$2"; }
GC="$TMP/fb-gi-commit"; mkrepo "$GC"; "$AC" init --repo "$GC" --project gc >/dev/null
GN="$TMP/fb-gi-local"; mkrepo "$GN"; "$AC" init --repo "$GN" --project gn --no-commit-handoff >/dev/null
for f in $FILES; do no ig "$GC" "$f"; ig "$GN" "$f"; done
# A project initialized before Freebuff support: no doctor noise, and the first Freebuff handoff adds the negation.
sed -i '/HANDOFF\.freebuff\.md/d' "$GC/.gitignore"; ig "$GC" .ai/state/HANDOFF.freebuff.md
no grep -q 'WARN commit = true' <<<"$("$AC" doctor --repo "$GC")"
"$AC" handoff --repo "$GC" --harness freebuff --waiting-on x >/dev/null
for f in $FILES; do no ig "$GC" "$f"; done
sed -i '/HANDOFF\.freebuff\.md/d' "$GC/.gitignore"
grep -q 'WARN commit = true but .ai/state/HANDOFF.freebuff.md is ignored' <<<"$("$AC" doctor --repo "$GC")"
"$AC" handoff --repo "$GN" --harness freebuff --waiting-on x >/dev/null; for f in $FILES; do ig "$GN" "$f"; done
hpass 'G5: check-ignore on the three handoff files in both modes; old .gitignore is completed by the first Freebuff handoff'
