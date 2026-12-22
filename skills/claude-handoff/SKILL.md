---
name: handoff
description: Create a durable project handoff before /clear, /new, rotation, or a stage boundary.
disable-model-invocation: true
---

Create a concise durable handoff for the current repository.

1. Re-read the conversation and answer these five questions. Use only what was actually said or done.
   - objective: what is being worked on?
   - next-action: what is the very next step?
   - waiting-on: what must the user answer, confirm, choose or give you? (also when the user said "you are waiting for X from me")
   - decisions: what was decided?
   - deployed: what is live, and how to roll it back?
2. Run this command once, with **all five flags**. Never drop a flag: if the answer to a question is "nothing was said", pass `nespecificat`.

   ```
   agent-context handoff --harness claude --mode rotate \
     --objective '...' \
     --next-action '...' \
     --waiting-on '...' \
     --decisions '...' \
     --deployed '...'
   ```

   Two or more items: repeat the flag, one item each (kept: waiting-on 3, decisions 5, deployed 2). Put each value in single quotes and leave out apostrophes inside it. Optional extra: `--note '...'`.

   Example. The user said: "You are waiting for two things from me: the server name and the budget. We chose SQLite."
   Correct flags: `--waiting-on 'the server name' --waiting-on 'the budget' --decisions 'use SQLite' --deployed 'nespecificat'`

   If the output has a line starting with `Missing:`, check the conversation again and re-run the command with those flags.
3. Do not fabricate validation, commits, or completion claims. Any credential-shaped text in these values is redacted automatically before it is written; do not rely on this to justify pasting secrets in the first place.
4. Report that the handoff was saved to `.ai/state/HANDOFF.claude.md`. If the tool printed "Claim check flagged", surface those flags to the user rather than silently dropping them — they mean a claim in this handoff (e.g. "tests pass", "committed") has no matching tool call in this session's own log.
5. Open items: if the start card showed `ALSO WAITING ON USER` items that are still open, include them in `--waiting-on`. If the output says it replaced another session's handoff, re-run with any item that is still open.
6. If `agent-context doctor` reports a stale partial-failure manifest, do not hand-edit `.ai/state/` — start a new session (SessionStart heals it automatically) or ask the owner before touching those files directly.

## Recovery-side: acknowledging a handoff (optional)

Only if the user asks for it, record how the recovered card held up (a log entry, not a gate; nothing reads it back):

```
agent-context acknowledge --harness claude --status accepted|rejected|needs-clarification [--note "..."]
```
