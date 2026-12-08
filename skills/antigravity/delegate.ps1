<#
.SYNOPSIS
  Delegate a task to Antigravity CLI (agy / Gemini) with Claude as the supervisor.

.DESCRIPTION
  "read" mode: Gemini reads the project and answers. It cannot modify anything.
  "work" mode: Gemini edits an ISOLATED COPY of the project (git worktree or a
               plain copy). Your project is not touched; the script leaves a
               patch (changes.patch) for Claude to review and apply.

  In both modes a guard (hook.ps1) blocks the terminal, browser, URLs, MCP tools
  and any file outside the allowed folders.

  Spanish parameter names and mode names still work as aliases
  (-Tarea, -ArchivoTarea, -Proyecto, -Modo consulta|trabajo, -Limpiar...).

.EXAMPLE
  .\delegate.ps1 -Task "Summarize this project's architecture" -Project C:\code\app
.EXAMPLE
  .\delegate.ps1 -Mode work -TaskFile C:\tmp\task.md -Project C:\code\app
.EXAMPLE
  .\delegate.ps1 -Cleanup 20261208-153000-ab12
#>
[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(ParameterSetName = 'Run')][Alias('Tarea')][string]$Task,
    [Parameter(ParameterSetName = 'Run')][Alias('ArchivoTarea')][string]$TaskFile,
    [Parameter(ParameterSetName = 'Run')][Alias('Proyecto')][string]$Project = (Get-Location).Path,
    [Parameter(ParameterSetName = 'Run')][Alias('Modo')][ValidateSet('read', 'work', 'consulta', 'trabajo')][string]$Mode = 'read',
    [Parameter(ParameterSetName = 'Run')][Alias('Modelo')][string]$Model,
    [Parameter(ParameterSetName = 'Run')][Alias('Esfuerzo')][ValidateSet('low', 'medium', 'high', 'xhigh', 'max')][string]$Effort,
    [Parameter(ParameterSetName = 'Run')][int]$TimeoutMin = 20,
    [Parameter(ParameterSetName = 'Run')][switch]$Web,
    [Parameter(ParameterSetName = 'Cleanup', Mandatory)][Alias('Limpiar')][string]$Cleanup
)

# 'Continue': in PowerShell 5.1, stderr from git/agy would become fatal with 'Stop'.
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$OutputEncoding = [Text.Encoding]::UTF8

if ($Mode -eq 'consulta') { $Mode = 'read' }
if ($Mode -eq 'trabajo')  { $Mode = 'work' }

$skillDir = $PSScriptRoot
$runsDir  = Join-Path $env:LOCALAPPDATA 'agy-claude\runs'
$agy = (Get-Command agy -ErrorAction SilentlyContinue).Source
if (-not $agy) { $agy = Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe' }
if (-not (Test-Path $agy)) { throw 'Antigravity CLI (agy) not found. Install it first.' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    $gitDir = @("$env:ProgramFiles\Git\cmd", "$env:LOCALAPPDATA\Programs\Git\cmd") | Where-Object { Test-Path (Join-Path $_ 'git.exe') } | Select-Object -First 1
    if ($gitDir) { $env:Path = "$gitDir;$env:Path" }
    elseif ($Mode -eq 'work' -or $Cleanup) { throw 'Work mode needs Git. Install it with: winget install --id Git.Git -e' }
}

# ---------- Cleanup ----------
if ($PSCmdlet.ParameterSetName -eq 'Cleanup') {
    $run = Join-Path $runsDir $Cleanup
    if (-not (Test-Path $run)) { throw "Run $Cleanup does not exist." }
    $meta = Get-Content (Join-Path $run 'meta.json') -Raw -Encoding utf8 | ConvertFrom-Json
    if ($meta.copyType -eq 'worktree') {
        git -C $meta.project worktree remove --force $meta.copy 2>&1 | Out-Null
    }
    Remove-Item -Recurse -Force $run
    "Run $Cleanup removed."
    return
}

# ---------- Setup ----------
if (-not $Task -and -not $TaskFile) { throw 'Provide -Task or -TaskFile.' }
if ($TaskFile) { $Task = Get-Content $TaskFile -Raw -Encoding utf8 }
$Project = (Resolve-Path $Project).Path.TrimEnd('\')

$id  = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 4))
$run = Join-Path $runsDir $id
$control = Join-Path $run 'control'
New-Item -ItemType Directory -Force (Join-Path $control '.agents') | Out-Null

# Local hook: exists only inside this run's control folder.
$hookCmd = 'powershell -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $skillDir 'hook.ps1') + '"'
@{ 'claude-delegation' = @{ PreToolUse = @(@{ matcher = '*'; hooks = @(@{ type = 'command'; command = $hookCmd; timeout = 20 }) }) } } |
    ConvertTo-Json -Depth 8 | Set-Content (Join-Path $control '.agents\hooks.json') -Encoding utf8

$copyType = 'none'
$copy = $null
$target = $Project
if ($Mode -eq 'work') {
    $copy = Join-Path $run 'copy'
    $isGit = $false
    try { $top = (git -C $Project rev-parse --show-toplevel 2>$null); $isGit = [bool]$top } catch { }
    if ($isGit) {
        git -C $Project worktree add --detach $copy HEAD 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the git worktree.' }
        $copyType = 'worktree'
        $dirty = git -C $Project status --porcelain
        if ($dirty) { Write-Warning 'The project has uncommitted changes: the copy starts from the last commit (HEAD), without them.' }
    } else {
        robocopy $Project $copy /E /NFL /NDL /NJH /NJS /NP /XD node_modules .git .venv venv __pycache__ bin obj dist build .next target | Out-Null
        if ($LASTEXITCODE -ge 8) { throw 'Copying the project failed.' }
        git -C $copy init -q 2>&1 | Out-Null
        git -C $copy add -A 2>&1 | Out-Null
        git -C $copy -c user.name=agy -c user.email=agy@local commit -qm base 2>&1 | Out-Null
        $copyType = 'copy'
    }
    $target = $copy
}

@{ id = $id; mode = $Mode; project = $Project; copy = $copy; copyType = $copyType; date = (Get-Date).ToString('s') } |
    ConvertTo-Json | Set-Content (Join-Path $run 'meta.json') -Encoding utf8

$rules = if ($Mode -eq 'read') {
    "- READ mode: you may only READ files inside '$target'. Do not create or modify project files."
} else {
    "- WORK mode: you may read and edit files ONLY inside '$target' (it is a copy; use absolute paths inside it)."
}
@"
# Instructions from Claude (your supervisor)

You are an executor that Claude delegates work to. Claude will review everything you do.

## Rules
$rules
- You have no terminal, browser or external tools: they are blocked. Do not try to work around the blocks.
- If something is blocked or you cannot finish it, say so clearly in your final answer.
- Do not invent results: if you did not verify something, say so.
- Answer in the same language the task is written in.

## Task
$Task

## Final answer format
1. Summary of what you did or found.
2. Files you read and (if any) modified, with paths.
3. Doubts, risks or things you could not do.
"@ | Set-Content (Join-Path $control 'TASK.md') -Encoding utf8

# ---------- Run ----------
$agyArgs = @('-p', "Read your full instructions in the file $(Join-Path $control 'TASK.md') and follow them.",
    '--add-dir', $target, '--sandbox', '--disable-slash-commands',
    '--output-format', 'json', '--print-timeout', "$($TimeoutMin)m")
if ($Mode -eq 'work') { $agyArgs += @('--mode', 'accept-edits') }
if ($Model)  { $agyArgs += @('--model', $Model) }
if ($Effort) { $agyArgs += @('--effort', $Effort) }

$env:AGY_CLAUDE_MODE = $Mode
$env:AGY_CLAUDE_WRITABLE = if ($copy) { $copy } else { '' }
$env:AGY_CLAUDE_WEB = if ($Web) { '1' } else { '' }
Push-Location $control
try { $output = & $agy @agyArgs 2>&1 | Out-String }
finally {
    Pop-Location
    Remove-Item Env:AGY_CLAUDE_MODE, Env:AGY_CLAUDE_WRITABLE, Env:AGY_CLAUDE_WEB -ErrorAction SilentlyContinue
}
$output | Set-Content (Join-Path $run 'output.txt') -Encoding utf8

$json = $null
$line = ($output -split "`r?`n" | Where-Object { $_.TrimStart().StartsWith('{') } | Select-Object -Last 1)
if ($line) { try { $json = $line | ConvertFrom-Json } catch { } }

# ---------- Result ----------
"=== DELEGATION $id ($Mode) ==="
if ($json) {
    "Status: $($json.status)   Duration: $([math]::Round([double]$json.duration_seconds))s   Tokens: $($json.usage.total_tokens)"
    if ($json.denied_actions) { 'Blocked actions: ' + (($json.denied_actions | ForEach-Object { $_.action }) -join ', ') }
    ''
    '--- Gemini answer ---'
    $json.response
} else {
    '--- Output without JSON (possible error) ---'
    $output
}

if ($Mode -eq 'work') {
    git -C $copy add -A 2>&1 | Out-Null
    $patch = Join-Path $run 'changes.patch'
    git -C $copy diff --cached --binary "--output=$patch"
    ''
    '--- Changes in the copy (NOT applied to your project) ---'
    git -C $copy diff --cached --stat
    ''
    "Copy:   $copy"
    "Patch:  $patch"
    "Apply after review:  git -C `"$Project`" apply `"$patch`""
    "Remove the copy:     delegate.ps1 -Cleanup $id"
}
