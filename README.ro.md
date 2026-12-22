# agent-context v1.3

[English](README.md) | Română

Continuitate și recuperare de proiect pentru Claude Code și Codex, independent de furnizor.

Ține, pentru fiecare depozit Git în care lucrezi, o evidență mică și limitată despre „ce făceam”, ca
o sesiune nouă (după `/clear`, după un crash, după rotirea contextului sau pur și simplu într-un
terminal nou) să continue de unde a rămas cea anterioară, fără să recitească tot depozitul și fără să
ghicească.

## Cerințe

**Proiectul în care îl rulezi trebuie să fie un depozit Git.** Starea curentă este delimitată de
directorul rădăcină Git (`git rev-parse --show-toplevel`), iar identitatea depozitului este hash-ul
commit-ului rădăcină (vezi Arhitectură). Așa deosebește un proiect de altul și nu amestecă starea
între ele. Este nevoie de Python >= 3.11 (`tomllib`); pe versiuni mai vechi manifestul este ignorat,
iar `agent-context doctor` avertizează. Dacă folderul nu are încă `.git`, rulează:

```bash
git init
```

apoi `agent-context init`. În afara unui depozit Git, majoritatea comenzilor spun doar că nu au ce
face (`agent-context recover --list` poate fi rulat de oriunde).

## Arhitectură

- Identitatea este hash-ul commit-ului rădăcină (`git rev-list --max-parents=0 HEAD`), scris în
  `.ai/project-context.toml` la `init` și verificat de hook când se creează o sesiune. Nu depinde de
  nicio cale, deci rămâne valabilă pe alt calculator, în clone și în `git worktree`. Un depozit fără
  commit-uri folosește numele directorului până la primul commit. Dacă identitatea nu se potrivește,
  hook-ul nu face nimic.
- Activare explicită: într-un depozit fără `.ai/project-context.toml` hook-ul nu face nimic (fără
  card, fără stare). Nimic nu este urmărit până nu rulezi `agent-context init` acolo.
- Un singur program global (`~/.local/bin/agent-context`); fiecare proiect are manifestul și
  trimiterile lui în `.ai/`, în propriul depozit.
- Fără daemon, fără bază de date, fără apeluri de model, fără rețea, fără embeddings/RAG.
- Salvare automată: promptul când îl trimiți, apelurile de tool importante pe măsură ce au loc,
  răspunsul când se termină. Un crash, `Ctrl+C` sau o pană de curent păstrează deci ultima cerere;
  se pierd doar răspunsul neterminat și câmpurile de handoff pe care nu le scrisesei.
- Sesiunea următoare recuperează sesiunea care **a lucrat ultima**, închisă sau nu.
- Rulările headless (`claude -p`, `codex exec`) trec prin aceleași hook-uri și contează ca sesiuni.
- Salvare la întrerupere, la eroare de API și înainte de compactare, acolo unde agentul oferă
  evenimentul.
- Recuperare după `/clear` prin legătura `SessionEnd` -> `SessionStart`.
- Păstrează ultimele 3 perechi de tură pentru o sesiune vie și ultimele 5 arhive de sesiune pe
  depozit; restul se șterge automat.
- Transcrierea completă a agentului este doar referită prin cale, niciodată încărcată automat.
- Handoff durabil doar la cerere: nimic nu se scrie acolo fără `agent-context handoff`. Fiecare agent
  are fișierul lui, `HANDOFF.claude.md` / `HANDOFF.codex.md` / `HANDOFF.freebuff.md`, scris imediat, așa că agenții nu se
  blochează și nu se suprascriu. Cardul de pornire urmează cel mai nou fișier (după data din el) și
  listează punctele *Waiting on user* deschise ale celuilalt agent, până când o sesiune pornită după
  ele își face handoff-ul. La două ferestre ale aceluiași agent, câștigă ultima scriere și primește
  lista punctelor pe care le-a înlocuit. Un `HANDOFF.md` vechi este citit în continuare.
- Sesiunile simultane din același depozit nu împart niciodată fișierul de stare curentă.

## Comenzi

```bash
agent-context init
agent-context doctor
agent-context doctor --all-projects
agent-context recover                  # același card pe care îl primește o sesiune nouă
agent-context recover --list
agent-context recover --session <id>   # o sesiune, complet
agent-context handoff --harness claude|codex|freebuff --mode rotate --objective ... --next-action ... \
    [--waiting-on ...] [--decisions ...] [--deployed ...]     # ultimele trei se pot repeta
agent-context dump --on|--off|--show|--clear
agent-context init --no-commit-handoff
agent-context uninstall-hooks --harness all [--dry-run]
agent-context acknowledge --status accepted|rejected|needs-clarification
agent-context install-hooks --harness all
agent-context set-default-format --format md|yaml
```

Handoff explicit în Claude Code: `/handoff`

Handoff explicit în Codex: `$handoff`

Handoff explicit în Freebuff: `/handoff`

Câmpurile de handoff le completează agentul; nu vin din git și nici de la un model din
`agent-context`. Skill-urile `handoff` îi dau agentului un șablon cu toate cele cinci flag-uri; dacă
`--waiting-on`, `--decisions` sau `--deployed` lipsesc, comanda afișează o linie `Missing:`, ca
agentul să o ruleze din nou.

## Actualizare

Adu codul nou, rulează din nou `./install.sh`, apoi `agent-context init` o dată în fiecare proiect
inițializat (actualizează `.gitignore` și blocul gestionat din `AGENTS.md`). Repornește sesiunile
Claude Code / Codex deschise, ca să încarce skill-ul nou.

## Instalare

```bash
./install.sh [--claude|--codex|--both] [--md|--yaml]
```

- `--claude` / `--codex` / `--both` (implicit `--both`): pentru ce agent se instalează integrarea
  (skill + hook-uri). Dacă alegi unul singur, folderele și configurația celuilalt nu sunt atinse.
- `--md` (implicit) / `--yaml`: formatul implicit `[handoff].format` scris de `agent-context init` în
  proiectele fără manifest. Proiectele deja inițializate își păstrează formatul; îl schimbi din
  manifest (`format = "yaml"`) sau cu `AGENT_CONTEXT_FORMAT=yaml` în mediul proiectului.

`install.sh --dry-run` arată exact ce ar atinge și nu schimbă nimic.

Ce atinge `install.sh` (și nimic altceva): `~/.local/bin/agent-context`; fișierul skill-ului
`handoff` din `~/.claude/skills/handoff/` și/sau `~/.codex/skills/handoff/`; intrările de hook din
`~/.claude/settings.json` și/sau `~/.codex/hooks.json` (adăugate lângă ale altor unelte);
`<folderul de stare>/config.json` (formatul implicit). Orice fișier existent care se schimbă este
copiat întâi, cu marcaj de timp (`*.backup-<ts>`, `*.agent-context-backup-<ts>`).

Revenire / dezinstalare: `./install.sh --uninstall [--claude|--codex|--both] [--dry-run]` scoate doar
hook-urile agent-context, skill-ul (doar dacă nu l-ai modificat) și programul; starea din
`~/.local/state/agent-context` rămâne, dacă nu adaugi `--purge-state`. Ca să refaci exact un fișier
de setări, copiază înapoi `*.agent-context-backup-<ts>`.

În Codex, hook-urile trebuie verificate și aprobate din `/hooks` înainte să ruleze.

## Freebuff (fără hook-uri)

```bash
./install.sh --claude        # sau --codex / --both: instalează binarul agent-context din această versiune
./install.sh --freebuff      # copiază doar skill-ul în ~/.agents/skills/handoff/SKILL.md
```

`--freebuff` nu scrie altceva: `~/.agents/hooks.json` și fișierele `mcp.json` nu sunt nici citite,
nici scrise.

Apoi, în Freebuff Desktop, folosește **Install skill** și dă calea `~/.agents/skills/handoff/SKILL.md`:
pe 0.0.212 skill-ul nu a apărut în listă până la acest pas. Repetă-l după actualizarea skill-ului (nu
s-a verificat dacă Freebuff păstrează o copie proprie).

Avertizează dacă binarul instalat este prea vechi pentru `--harness freebuff`. Se scoate
cu `./install.sh --freebuff --uninstall`.

**Ce merge**

- `/handoff` scrie `.ai/state/HANDOFF.freebuff.md` (id de sesiune generat local). Proiectul
  trebuie să fi fost pregătit cu `agent-context init`.
- `agent-context recover` afișează același card pe care Claude Code și Codex îl primesc la pornire,
  inclusiv punctele lor *Waiting on user* deschise. Skill-ul îl rulează o dată pe chat; poți să-i
  ceri și tu agentului.
- Claude Code și Codex văd handoff-ul Freebuff pe cardul de pornire. Ca între ei doi, o sesiune
  pornită după el care își face apoi handoff-ul este considerată că l-a văzut: să includă ce a rămas
  deschis.

**Ce NU merge**

- Niciun card automat la începutul unui chat.
- Nicio salvare sau arhivare la `/clear`, chat nou sau crash: ce n-ai trecut în handoff se pierde.
- Fără jurnal de evenimente, deci fără verificarea afirmațiilor, fără *Last request* / *Last reply*
  și nimic în `recover --list`.
- Al doilea handoff Freebuff îl înlocuiește pe primul și listează punctele de așteptare scoase.

**De ce nu instalăm hook-uri.** Măsurat pe Freebuff Desktop 0.0.212 (Linux): hook-urile se citesc din
`~/.agents/hooks.json`, global pentru toate proiectele; rulează doar `PreToolUse` și `PostToolUse`
(fără evenimente de pornire, oprire sau prompt); payload-ul nu are `session_id` și nici
`transcript_path`; iar codul de ieșire 2 la `PreToolUse` blochează tool-ul. Ar fi puțin de
înregistrat, iar un hook greșit ar bloca Freebuff peste tot.

**Numele skill-ului.** Freebuff citește și `~/.claude/skills`, unde skill-ul pentru Claude Code se
numește tot `handoff`. În sursa SDK-ului Codebuff, `~/.agents/skills` are prioritate față de
`~/.claude/skills`, iar un skill de proiect are prioritate față de ambele; nu s-a verificat în
Freebuff Desktop. O rulare corectă se termină cu `HANDOFF.freebuff.md`.

## Pregătirea unui proiect

```bash
cd /calea/depozitului   # trebuie să fie deja (sau să devină) un depozit Git, vezi Cerințe
agent-context init
agent-context doctor
```

`init` poate fi rulat de mai multe ori. Creează sau completează cu grijă, doar în acel depozit:

- `AGENTS.md`: o gardă de identitate scurtă (fără căi absolute) și un bloc de continuitate, adăugate
  fără să atingă conținutul existent. Este fișierul citit de Codex.
- `CLAUDE.md`: Claude Code citește `CLAUDE.md`, nu `AGENTS.md`, așa că `init` se asigură că există
  linia `@AGENTS.md` (creează fișierul minim sau adaugă linia; conținutul, terminatorii de linie și
  permisiunile se păstrează). Astfel `AGENTS.md` intră în contextul lui Claude la fiecare pornire;
  recuperarea prin hook merge și fără această linie.
- `.ai/project-context.toml`: manifestul proiectului (format, hash-ul rădăcină, trimiteri,
  retenție, `[handoff] commit`).
- `.ai/PROJECT.md`: rezumat de identitate de o pagină.
- `.ai/state/HANDOFF.claude.md`, `HANDOFF.codex.md`: handoff-urile durabile, scrise doar la cerere
  (`HANDOFF.md` este fișierul inițial / vechi).
- `.gitignore`: primește `.ai/state/*` (fișiere locale) și excepțiile `!.ai/state/HANDOFF*.md`.

Integrarea globală (hook-uri, skill-uri) se instalează o singură dată pe calculator, cu
`install.sh`; nu se copiază în fiecare proiect.

## Handoff-ul ajunge pe GitHub când faci push

Implicit (`[handoff] commit = true`), fișierele `.ai/state/HANDOFF*.md` și
`.ai/project-context.toml` sunt **urmărite de git**, deci handoff-ul trece de la un calculator la
altul odată cu depozitul. `agent-context` nu rulează niciodată `git add`, `git commit` sau
`git push`; faci tu commit când vrei. După commit și push însă, handoff-ul **este pe server**.

- Nu pune secrete în handoff. Formele cunoscute de secrete sunt mascate la scriere, iar
  `agent-context doctor` avertizează dacă un `HANDOFF*.md` încă pare să conțină unul, dar asta e doar
  o plasă de siguranță. Citește fișierele înainte de push.
- Handoff-ul conține doar identificatori portabili (numele depozitului, ramura, hash-ul HEAD, id-ul
  sesiunii). Căile locale, `$HOME` și numele calculatorului sunt scoase, iar calea transcrierii rămâne
  doar în starea locală (`agent-context recover` o afișează în terminal). La fel sunt curățate
  textele din `--objective`/`--next-action`/`--note`.
- **Ca să-l oprești** (depozite publice sau sensibile): pune `commit = false` la `[handoff]` în
  `.ai/project-context.toml` (sau `agent-context init --no-commit-handoff` pe un depozit nou) și
  rulează din nou `agent-context init`: fișierele `HANDOFF*.md` sunt adăugate în `.gitignore`. Dacă
  erau deja comise, scoate-le din index (`git rm --cached '.ai/state/HANDOFF*.md'`; `doctor`
  avertizează) și rescrie istoricul dacă au conținut ceva sensibil.
- Starea pe tură (prompturi, răspunsuri, comenzi) nu ajunge niciodată în depozit: stă în
  `~/.local/state/agent-context/`, cu permisiuni private (directoare 0700, fișiere 0600).

## Jurnalul de evenimente (mereu pornit, fără conținut)

La fiecare eveniment de hook dintr-un proiect inițializat se adaugă o linie în
`~/.local/state/agent-context/events.jsonl` (0600, ultimele 300): numele evenimentului, momentul în
milisecunde, agentul și **numele** câmpurilor primite, niciodată valorile. Fără apeluri git; erorile
sunt ignorate. `agent-context doctor` îl citește și afișează
`WARN <agent> <event>: payload lacks <field> …` când lipsește un câmp pe care codul se bazează: este
semnalul timpuriu că o actualizare a agentului a schimbat datele trimise hook-ului.

## Captura brută, la cerere (depanare)

Oprită implicit. Ca să vezi exact ce trimit Claude Code / Codex hook-ului, pornește agentul cu
`AGENT_CONTEXT_DUMP=1`:

```bash
AGENT_CONTEXT_DUMP=1 claude        # sau: AGENT_CONTEXT_DUMP=1 codex
agent-context dump --show          # un obiect JSON pe linie
agent-context dump --clear         # șterge
```

Codex nu transmite variabila către hook-uri. Folosește comutatorul, care merge pentru ambii agenți:
`agent-context dump --on`, apoi `agent-context dump --off`. Se oprește singur după 24 h sau 200 de
evenimente.

- Se scrie în `~/.local/state/agent-context/payload-dump.jsonl` (0600), **niciodată** în proiect.
- Maximum 200 de evenimente, **șterse automat după 24 h**; datele peste ~100 KB sunt trunchiate.
- O eroare la captură este ignorată.
- **Atenție: captura este brută.** Conține prompturile, răspunsurile și ieșirile tool-urilor,
  **nemascate**. Rulează `agent-context dump --clear` imediat după test.

## Retenție

- 3 perechi de tură pentru o sesiune vie.
- 5 arhive de sesiune pe depozit.
- Cardul de pornire este o *hartă*, nu o copie a handoff-ului: depozit, ramură, HEAD, **tipul
  salvării** (`handoff scris de agent` / `salvare automata (fara Waiting/Decisions)` /
  `nicio salvare anterioara`), *Waiting on user*, *Also waiting on user* (celălalt agent) și
  *Next action* când există, ultima cerere sau cea neterminată și ultimul răspuns (comanda
  `/handoff` este sărită), căile handoff-ului și arhivei și `agent-context recover`. Țintă ≈2.000 de
  caractere, limită 8.000. Blocul `@AGENTS.md` are cam 1.100 de caractere.
- Transcrierea completă: doar calea, niciodată încărcată automat.

## Mascarea secretelor

Se aplică în trei locuri: la fiecare scriere de stare, la generarea fișierelor de handoff și a
`.ai/PROJECT.md`, și în `agent-context doctor`, care afișează `WARN` pentru orice fișier comis
(`HANDOFF*.md`, `.ai/PROJECT.md`, manifest, `AGENTS.md`, `CLAUDE.md`) care pare să conțină un secret.
Valoarea este înlocuită cu `[REDACTED:...]`. Sunt recunoscute:

- valorile JSON `"token"`, `"api_key"`, `"password"`, `"secret"`, `"authorization"` (și `access_token` etc.)
- perechi `CHEIE=VALOARE` / `CHEIE: VALOARE`, URL-uri `user:parolă@gazdă`
- chei Anthropic `sk-ant-`, de tip OpenAI `sk-`, Google `AIza`, token-uri de bot Telegram
- GitHub `ghp_`/`github_pat_`, AWS `AKIA`, Slack `xox*`, JWT, blocuri PEM de cheie privată
- `Authorization: Bearer …`, antete cookie, `curl -u user:parolă`, `sshpass -p parolă`

Hash-urile git și id-urile de sesiune nu sunt mascate. Este o plasă mecanică, bazată pe forme
cunoscute: o parolă scrisă în text simplu sau un format necunoscut trece. Nu lipi secrete și citește
fișierele de handoff înainte de push.

## Skill-uri sugerate

Fiecare handoff se încheie cu o secțiune scurtă de skill-uri sugerate pentru sesiunea următoare,
deduse din cuvinte cheie (teste, PR/review, deploy, securitate, grafice, hook-uri). Dacă nu se
potrivește nimic, spune explicit asta.

## Recuperare după scrieri întrerupte

Scrierile în mai mulți pași (arhivarea unei sesiuni, salvarea unui handoff) notează întâi un mic
jurnal de intenție. Dacă procesul e întrerupt, `agent-context doctor` raportează jurnalul rămas, iar
următorul `SessionStart` din depozit îl repară automat.

## Verificarea afirmațiilor

O verificare mecanică, îngustă, pentru două afirmații: „testele trec” și „am făcut commit”.
„Commit” se verifică comparând HEAD de la începutul sesiunii cu cel de acum; „testele trec” se
verifică în jurnalul de tool-uri al sesiunii. O nepotrivire apare în handoff la „Claim check”.

## Confirmarea cardului

`agent-context acknowledge --status accepted|rejected|needs-clarification` este opțională: adaugă o
linie într-un jurnal pe care nimic nu îl citește. Cardul nu o cere.

## Nu blochează niciodată agentul

`agent-context` nu înregistrează niciun hook `PreToolUse`, deci nu poate bloca un apel de tool. Hook-ul
prinde orice eroare internă și iese mereu cu cod 0.

## Format YAML

`[handoff] format = "yaml"` (sau `AGENT_CONTEXT_FORMAT=yaml`, sau `install.sh --yaml` pentru
proiectele noi) scrie handoff-urile în YAML în loc de Markdown, fără dependențe noi. Măsurătorile
pe șase handoff-uri reale arată că YAML consumă **mai mulți** token-i decât
Markdown (+4,6% până la +9,9%), deci Markdown rămâne implicit.

## Istoric

Vezi [CHANGELOG.md](CHANGELOG.md) (în engleză).

## Licență

MIT, vezi `LICENSE`.
