# claude-antigravity-delegar

**English** | [Español](README.es.md)

A **Claude Code** skill that lets Claude delegate work to **Gemini** through
**Antigravity CLI (`agy`)**, with Claude as the boss: Claude plans, Gemini executes
with minimal permissions, and Claude reviews everything before using it.

The idea: if you pay for both Claude and Antigravity, use both. Gemini handles the
heavy, low-risk work (reading many files, summarizing, drafts); Claude handles the
decisions and the review.

## Modes

| Mode | What Gemini can do | Your project |
|---|---|---|
| `read` (default) | Read project files and answer | Not modified |
| `work` | Edit an **isolated copy** (git worktree or plain copy) | Untouched: a `changes.patch` is left for Claude to review and apply |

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

- Windows with PowerShell 5.1 or later.
- [Claude Code](https://claude.com/claude-code).
- Antigravity CLI (`agy`), installed from the official Antigravity site and signed in.
- Git (work mode only): `winget install --id Git.Git -e`

## Install

```powershell
git clone https://github.com/ErickVelez08/claude-antigravity-delegar
cd claude-antigravity-delegar
.\install.ps1
```

Restart Claude Code. To remove it: `.\install.ps1 -Uninstall`.

## Usage

Just ask Claude in plain language, for example:

- "Delegate to Gemini a summary of how this project is organized."
- "Have Gemini write the tests for `utils.py`; you review the patch."

Claude runs `delegate.ps1` for you. You can also run it by hand:

```powershell
$d = "$env:USERPROFILE\.claude\skills\antigravity\delegate.ps1"
& $d -Project C:\code\app -Task "Explain the architecture"
& $d -Mode work -Project C:\code\app -Task "Fix the subtraction bug in calc.py"
& $d -Cleanup <id>
```

Parameters: `-Model` (see `agy models`), `-Effort`, `-TimeoutMin`, `-TaskFile`,
`-Web` (allows only `read_url` and `search_web`).

Gemini answers in the language the task is written in. Spanish parameter names
(`-Tarea`, `-Proyecto`, `-Modo consulta|trabajo`, `-Limpiar`...) also work.

To check your Antigravity quota: `agy usage`.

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
