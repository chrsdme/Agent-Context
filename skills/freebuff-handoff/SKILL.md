---
name: handoff
description: Save a durable project handoff (objective, next action, what you wait for from the user, decisions, deployed). Use before ending or leaving a chat, or at a stage boundary.
---

Create a concise durable handoff for the current repository. Freebuff has no hooks: nothing is saved or recovered automatically, so the command below is the only record.

Run the commands inside the project directory. If `agent-context` is not found, use `~/.local/bin/agent-context`.

0. Once per chat, before anything else, run this and read `WAITING ON USER` and `ALSO WAITING ON USER`:

   ```
   agent-context recover --harness freebuff
   ```

1. Re-read the conversation and answer these five questions. Use only what was actually said or done.
   - objective: what is being worked on?
   - next-action: what is the very next step?
   - waiting-on: what must the user answer, confirm, choose or give you? (also when the user said "you are waiting for X from me")
   - decisions: what was decided?
   - deployed: what is live, and how to roll it back?
2. Run this command once, with **all five flags**. Never drop a flag: if the answer to a question is "nothing was said", pass `nespecificat`.

   ```
   agent-context handoff --harness freebuff --mode rotate \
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
3. Do not fabricate validation, commits, or completion claims: nothing checks them here. Any credential-shaped text in these values is redacted automatically before it is written; do not rely on this to justify pasting secrets in the first place.
4. Report that the handoff was saved to `.ai/state/HANDOFF.freebuff.md`, only if the output has a line starting with `Handoff saved:`. Otherwise show the error to the user and stop.
5. Open items: every earlier Freebuff handoff is replaced, not merged. Include in `--waiting-on` each item from step 0 that is still open. If the output says `Replaced the previous freebuff handoff`, re-run with any item that is still open.
6. If the output says agent-context is not initialized, ask the user before running `agent-context init`. Never edit `.ai/state/` by hand.
