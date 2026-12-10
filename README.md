# claude-antigravity-delegate

**English** | [Español](README.es.md)

A **Claude Code** skill that lets Claude delegate work to **Gemini** through
**Antigravity CLI (`agy`)**, with Claude as the boss: Claude plans, picks the model,
Gemini executes with minimal permissions, and Claude reviews everything before it
reaches your project. Every step is recorded so you can audit it later.

The idea: if you pay for both Claude and Antigravity, use both. Gemini handles the
heavy, low-risk work (scaffolding projects, tests, docs, reading many files); Claude
handles the decisions and the review.

## How it feels

> **You:** I want to create a small to-do app in Python.
>
> **Claude:** This is a good fit for Antigravity: Gemini drafts it in an isolated
> copy and I review every file before applying it. Use Antigravity, or should I do it myself?
>
> **You:** Antigravity.
>
> **Claude:** *(plans the structure, delegates with Hydrogen, reviews the patch,
> applies it, runs the app)* Done. Gemini wrote `todo.py` and `README.md`; I checked
> both and ran it. Antigravity quota: Gemini 97% (5h), 76% (week).

Claude offers Antigravity when you start sizable, low-risk work (a new project, many
files, tests, docs, big refactors, reading a large codebase), or when you ask for it
("use Antigravity", "delegate this to Gemini").

## Modes

| Mode | What Gemini can do | Your project |
|---|---|---|
| `read` (default) | Read project files and answer | Not modified |
| `work` | Edit an **isolated copy** (git worktree or plain copy). A missing folder is created, for new projects | Untouched until Claude reviews `changes.patch` and runs `-Apply` |

## Automatic model choice

Claude classifies each task and the script picks the model, following the official
Antigravity docs (Hydrogen: fast everyday coding and the most cost-effective; Neon:
maximum reasoning depth, 512K context; quota is consumed in proportion to token cost):

| Complexity | Model |
|---|---|
| `simple` (lookups, small summaries) | `gemini-4-hydrogen-low` |
| `standard` (scaffolding, tests, docs, features) | `gemini-4-hydrogen-medium` |
| `deep` (architecture, tricky bugs, large migrations) | `gemini-4-neon-high` |

- Gemini quota under 20%: one effort level lower.
- Gemini quota under 5%: Claude Sonnet **inside Antigravity** (a separate quota).
- Models that your `agy` version does not offer fall back to agy's default.
- Every choice is printed and recorded with its reason. `-Model <id>` overrides it.

## Quota at a glance

After a delegation, a one-line quota note appears only when it is useful: the first
time, every 6 hours, after a drop of 10+ points, or when a Gemini limit is under 25%.

```
Antigravity quota - Gemini: 5h 97%, week 76% (week resets Sun 13 Dec 19:25) | Claude/GPT: 5h 100%, week 50%
```

Ask Claude "how much Antigravity quota is left?" or run `delegate.ps1 -Quota`.

## Audit trail

Everything is kept in `%LOCALAPPDATA%\agy-claude` (Linux/macOS: `~/.local/share/agy-claude`):

- `audit.jsonl`: every event with a timestamp (started, finished, applied, discarded),
  including model, reason, task hash, tokens, files changed and guard blocks.
- `runs\<id>\`: `TASK.md` (exact instructions sent), `output.txt` (Gemini's raw
  output), `guard.log` (every tool call Gemini made, allowed or denied),
  `changes.patch` and `meta.json`.

```powershell
delegate.ps1 -History 20
```

```
Id                   Mode Model                    Status  Files Denied Outcome Task
20261207-212756-62b5 work gemini-4-hydrogen-medium SUCCESS     2      0 applied Create a tiny Python command-line to-do app
20261207-212838-6f05 read gemini-4-hydrogen-low    SUCCESS     0      0 -       What format does the data file use?
```

## Security

Every delegation creates a temporary control folder with its own `PreToolUse` hook
(`hook.ps1`). That hook blocks:

- The terminal (`run_command`), browser, URLs and MCP tools.
- Any unknown tool.
- Reading or writing outside the allowed folders (for example `~\.ssh`).
- In read mode, any write (except agy's own internal artifacts).

Also:

- It does **not** modify Antigravity's global config or Claude's `settings.json`.
- It does **not** register hooks that run on every session.
- It **never** uses `--dangerously-skip-permissions`.
- It does not download or run remote installers.

**Why the guard is needed:** in tests with `agy` 1.5, in `-p` (print) mode, Gemini was
able to write files outside its folder without asking, even with `--sandbox`.

**Known limit:** Antigravity's user hooks "fail open": if PowerShell could not start
the hook, agy would continue without it. That is why work mode also runs on a copy.

## Requirements

- Windows with PowerShell 5.1 or later, or Linux/macOS with PowerShell 7+ (`pwsh`) and `rsync`.
- [Claude Code](https://claude.com/claude-code).
- Antigravity CLI (`agy`) 1.5.22 or later, installed from the official Antigravity site and signed in.
- Git (work mode only): `winget install --id Git.Git -e`

## Install

```powershell
git clone https://github.com/ErickVelez08/claude-antigravity-delegate
cd claude-antigravity-delegate
.\install.ps1
```

Restart Claude Code. To remove it: `.\install.ps1 -Uninstall`.

On Linux/macOS:

```bash
git clone https://github.com/ErickVelez08/claude-antigravity-delegate
cd claude-antigravity-delegate
pwsh -NoProfile -File install.ps1
```

## Manual use

Claude runs the script for you, but you can also use it directly:

```powershell
$d = "$env:USERPROFILE\.claude\skills\antigravity\delegate.ps1"
& $d -Project C:\code\app -Complexity simple -Task "Explain the architecture"
& $d -Mode work -Project C:\code\new-app -Complexity standard -Task "Create a Flask hello-world app"
& $d -Apply <id>                       # apply a reviewed patch
& $d -Discard <id> -Reason "wrong approach"
& $d -History 20
& $d -Quota
```

Other parameters: `-TaskFile`, `-Model`, `-TimeoutMin`, `-Web` (allows only
`read_url` and `search_web`). Gemini answers in the language the task is written in.
Spanish names work as aliases (`-Tarea`, `-Proyecto`, `-Modo consulta|trabajo`,
`-Aplicar`, `-Descartar`, `-Historial`, `-Cuota`).

## Tests

```powershell
.\tests\guard-test.ps1
```

Simulates tool calls and checks that the guard allows or blocks each one.

## Credits

Inspired by [itzsebas121/claude-antigravity-skill](https://github.com/itzsebas121/claude-antigravity-skill)
(MIT). This project is an independent rewrite with a stricter approach.

## License

MIT. See [LICENSE](LICENSE).
