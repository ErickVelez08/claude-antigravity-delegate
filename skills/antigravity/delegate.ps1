<#
.SYNOPSIS
  Delegate a task to Antigravity CLI (agy / Gemini) with Claude as the supervisor.

.DESCRIPTION
  "read" mode: Gemini reads the project and answers. It cannot modify anything.
  "work" mode: Gemini edits an ISOLATED COPY of the project (git worktree or a
               plain copy). Your project is not touched until Claude reviews the
               patch and runs -Apply. A missing project folder is created (new
               projects).

  The model is chosen automatically from the task complexity and the remaining
  quota (override with -Model). A short quota note is shown only when useful.

  Everything is auditable: every run, model choice, guard decision, patch and
  apply/discard decision is recorded under %LOCALAPPDATA%\agy-claude.

  Spanish parameter names and mode names still work as aliases.

.EXAMPLE
  .\delegate.ps1 -Task "Summarize this project's architecture" -Project C:\code\app
.EXAMPLE
  .\delegate.ps1 -Mode work -Complexity deep -TaskFile C:\tmp\task.md -Project C:\code\app
.EXAMPLE
  .\delegate.ps1 -Apply 20261208-153000-ab12
.EXAMPLE
  .\delegate.ps1 -History 10
.EXAMPLE
  .\delegate.ps1 -Quota
#>
[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(ParameterSetName = 'Run')][Alias('Tarea')][string]$Task,
    [Parameter(ParameterSetName = 'Run')][Alias('ArchivoTarea')][string]$TaskFile,
    [Parameter(ParameterSetName = 'Run')][Alias('Proyecto')][string]$Project = (Get-Location).Path,
    [Parameter(ParameterSetName = 'Run')][Alias('Modo')][ValidateSet('read', 'work', 'consulta', 'trabajo')][string]$Mode = 'read',
    [Parameter(ParameterSetName = 'Run')][ValidateSet('auto', 'simple', 'standard', 'deep')][string]$Complexity = 'auto',
    [Parameter(ParameterSetName = 'Run')][Alias('Modelo')][string]$Model = 'auto',
    [Parameter(ParameterSetName = 'Run')][int]$TimeoutMin = 20,
    [Parameter(ParameterSetName = 'Run')][switch]$Web,
    [Parameter(ParameterSetName = 'Apply', Mandatory)][Alias('Aplicar')][string]$Apply,
    [Parameter(ParameterSetName = 'Discard', Mandatory)][Alias('Descartar')][string]$Discard,
    [Parameter(ParameterSetName = 'Discard')][string]$Reason = '',
    [Parameter(ParameterSetName = 'Cleanup', Mandatory)][Alias('Limpiar')][string]$Cleanup,
    [Parameter(ParameterSetName = 'History', Mandatory)][Alias('Historial')][int]$History,
    [Parameter(ParameterSetName = 'Quota', Mandatory)][Alias('Cuota')][switch]$Quota
)

# 'Continue': in PowerShell 5.1, stderr from git/agy would become fatal with 'Stop'.
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$OutputEncoding = [Text.Encoding]::UTF8

if ($Mode -eq 'consulta') { $Mode = 'read' }
if ($Mode -eq 'trabajo')  { $Mode = 'work' }

# Windows (PowerShell 5.1 has no $IsWindows) or Linux/macOS (pwsh 7+).
$onWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or $IsWindows
$userName  = if ($env:USERNAME) { $env:USERNAME } else { $env:USER }
$dataRoot  = if ($onWindows) { $env:LOCALAPPDATA } elseif ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $HOME '.local/share' }

$skillDir  = $PSScriptRoot
$baseDir   = Join-Path $dataRoot 'agy-claude'
$runsDir   = Join-Path $baseDir 'runs'
$auditFile = Join-Path $baseDir 'audit.jsonl'
$stateFile = Join-Path $baseDir 'state.json'
New-Item -ItemType Directory -Force $runsDir | Out-Null

$agy = (Get-Command agy -ErrorAction SilentlyContinue).Source
if (-not $agy) { $agy = if ($onWindows) { Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe' } else { Join-Path $HOME '.local/bin/agy' } }
if (-not (Test-Path $agy)) { throw 'Antigravity CLI (agy) not found. Install it first.' }
if (-not (Get-Command git -ErrorAction SilentlyContinue) -and -not $onWindows) {
    if ($Mode -eq 'work' -or $Apply -or $Discard -or $Cleanup) { throw 'Work mode needs Git. Install it with your package manager (e.g. sudo apt install git).' }
} elseif (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    $gitDir = @("$env:ProgramFiles\Git\cmd", "$env:LOCALAPPDATA\Programs\Git\cmd") | Where-Object { Test-Path (Join-Path $_ 'git.exe') } | Select-Object -First 1
    if ($gitDir) { $env:Path = "$gitDir;$env:Path" }
    elseif ($Mode -eq 'work' -or $Apply -or $Discard -or $Cleanup) { throw 'Work mode needs Git. Install it with: winget install --id Git.Git -e' }
}

# ================= Helpers =================
function Add-Audit([hashtable]$entry) {
    $o = [ordered]@{ ts = (Get-Date).ToString('s') }
    foreach ($k in $entry.Keys) { $o[$k] = $entry[$k] }
    Add-Content -Path $auditFile -Value ($o | ConvertTo-Json -Compress -Depth 6) -Encoding utf8
}

function Get-State {
    if (Test-Path $stateFile) { try { return Get-Content $stateFile -Raw -Encoding utf8 | ConvertFrom-Json } catch { } }
    return [pscustomobject]@{}
}
function Save-State($s) { $s | ConvertTo-Json -Depth 6 | Set-Content $stateFile -Encoding utf8 }
function Set-StateValue($s, [string]$name, $value) {
    if ($s.PSObject.Properties[$name]) { $s.$name = $value } else { $s | Add-Member -NotePropertyName $name -NotePropertyValue $value }
}

function Get-Quota {
    try {
        $raw = & $agy usage --json 2>$null | Out-String
        $j = ($raw -split "`r?`n" | Where-Object { $_.TrimStart().StartsWith('{') } | Select-Object -Last 1) | ConvertFrom-Json
        $q = @{}
        foreach ($g in $j.command.data.groups) {
            $key = if ($g.name -match 'Gemini') { 'gemini' } else { 'claude' }
            foreach ($b in $g.buckets) {
                $q["$key-$($b.window)"] = [pscustomobject]@{ pct = [math]::Round(100 * [double]$b.remaining_fraction); reset = [string]$b.reset_time }
            }
        }
        return $q
    } catch { return $null }
}
function Get-MinPct($q, [string]$group) {
    if (-not $q) { return 100 }
    $vals = @($q.Keys | Where-Object { $_ -like "$group-*" } | ForEach-Object { $q[$_].pct })
    if ($vals.Count -eq 0) { return 100 }
    return ($vals | Measure-Object -Minimum).Minimum
}
function Format-Reset([string]$iso) {
    try { $d = [datetime]::Parse($iso).ToLocalTime(); if ($d.Year -lt 2000) { return '' }; return $d.ToString('ddd dd MMM HH:mm') } catch { return '' }
}
function Format-Quota($q) {
    if (-not $q) { return 'Antigravity quota: unavailable.' }
    $parts = @()
    foreach ($grp in @(@('gemini', 'Gemini'), @('claude', 'Claude/GPT'))) {
        $w = $q["$($grp[0])-weekly"]; $h = $q["$($grp[0])-5h"]
        if ($w -or $h) {
            $s = "$($grp[1]): 5h $($h.pct)%, week $($w.pct)%"
            $r = Format-Reset $w.reset
            if ($r -and $w.pct -lt 100) { $s += " (week resets $r)" }
            $parts += $s
        }
    }
    return 'Antigravity quota - ' + ($parts -join ' | ')
}
# Show the quota only when useful: first time, every 6 h, when it drops 10+
# points since last shown, or when any Gemini limit is under 25%.
function Show-QuotaIfUseful($q, [switch]$Force) {
    if (-not $q) { return }
    $state = Get-State
    $min = Get-MinPct $q 'gemini'
    $show = $Force
    $last = $state.quotaShownAt
    if (-not $last) { $show = $true }
    elseif (((Get-Date) - [datetime]$last).TotalHours -ge 6) { $show = $true }
    elseif ($state.quotaShownMin -ne $null -and ($state.quotaShownMin - $min) -ge 10) { $show = $true }
    if ($min -lt 25) { $show = $true }
    if ($show) {
        ''
        Format-Quota $q
        if ($min -lt 25) { "Warning: Gemini quota is low ($min%)." }
        Set-StateValue $state 'quotaShownAt' (Get-Date).ToString('s')
        Set-StateValue $state 'quotaShownMin' $min
        Save-State $state
    }
}

function Get-AvailableModels {
    $state = Get-State
    if ($state.modelsAt -and ((Get-Date) - [datetime]$state.modelsAt).TotalHours -lt 24 -and $state.models) { return @($state.models) }
    $list = @(& $agy models 2>$null | ForEach-Object { ($_ -split "`t")[0].Trim() } | Where-Object { $_ -match '^[a-z0-9-]+$' })
    if ($list.Count) {
        Set-StateValue $state 'models' $list
        Set-StateValue $state 'modelsAt' (Get-Date).ToString('s')
        Save-State $state
    }
    return $list
}

# Model policy (from Antigravity docs: Hydrogen = fast everyday coding, the most
# cost-effective; Neon = maximum reasoning depth, 512K context; quota is consumed
# in proportion to token cost; Gemini and Claude/GPT have separate quotas).
function Select-Model([string]$complexity, $q) {
    $why = @()
    if ($complexity -eq 'auto') { $complexity = 'standard'; $why += 'complexity not given -> standard' }
    $pick = switch ($complexity) {
        'simple'   { 'gemini-4-hydrogen-low';    $why += 'simple task -> Hydrogen (fast, cheapest), low effort' }
        'standard' { 'gemini-4-hydrogen-medium'; $why += 'standard task -> Hydrogen (everyday coding), medium effort' }
        'deep'     { 'gemini-4-neon-high';       $why += 'complex task -> Neon (deep reasoning, 512K context), high effort' }
    }
    $gem = Get-MinPct $q 'gemini'
    $cla = Get-MinPct $q 'claude'
    if ($gem -lt 5) {
        if ($cla -ge 20) {
            $pick = 'claude-sonnet-5-5-medium'
            $why += "Gemini quota nearly exhausted ($gem%) -> Claude Sonnet inside Antigravity (separate quota, $cla% left)"
        } else {
            throw "Antigravity quota exhausted (Gemini $gem%, Claude/GPT $cla%). $(Format-Quota $q)"
        }
    } elseif ($gem -lt 20) {
        $lower = @{ 'gemini-4-neon-high' = 'gemini-4-neon-medium'; 'gemini-4-hydrogen-medium' = 'gemini-4-hydrogen-low' }
        if ($lower[$pick]) { $pick = $lower[$pick]; $why += "Gemini quota low ($gem%) -> one effort level lower" }
    }
    $available = Get-AvailableModels
    if ($available.Count -and $available -notcontains $pick) {
        $why += "model '$pick' not offered by this agy version -> agy default"
        $pick = $null
    }
    return @{ model = $pick; reason = ($why -join '; '); complexity = $complexity }
}

function Get-Run([string]$id) {
    $run = Join-Path $runsDir $id
    if (-not (Test-Path (Join-Path $run 'meta.json'))) { throw "Run $id does not exist." }
    return @{ dir = $run; meta = (Get-Content (Join-Path $run 'meta.json') -Raw -Encoding utf8 | ConvertFrom-Json) }
}
function Remove-Copy($r) {
    $m = $r.meta
    if ($m.copy -and (Test-Path $m.copy)) {
        if ($m.copyType -eq 'worktree') { git -C $m.project worktree remove --force $m.copy 2>&1 | Out-Null }
        if (Test-Path $m.copy) { Remove-Item -Recurse -Force $m.copy }
    }
}

# ================= Actions =================
switch ($PSCmdlet.ParameterSetName) {
    'Quota' {
        Show-QuotaIfUseful (Get-Quota) -Force
        return
    }
    'History' {
        if (-not (Test-Path $auditFile)) { 'No delegations recorded yet.'; return }
        $events = Get-Content $auditFile -Encoding utf8 | ForEach-Object { try { $_ | ConvertFrom-Json } catch { } }
        $byId = $events | Group-Object id
        $rows = foreach ($g in $byId) {
            $s = $g.Group | Where-Object event -eq 'started' | Select-Object -First 1
            $f = $g.Group | Where-Object event -eq 'finished' | Select-Object -Last 1
            $d = $g.Group | Where-Object { $_.event -in 'applied', 'discarded' } | Select-Object -Last 1
            [pscustomobject]@{
                Id      = $g.Name
                Mode    = $s.mode
                Model   = $s.model
                Status  = $f.status
                Files   = $f.filesChanged
                Denied  = $f.guardDenied
                Outcome = if ($d) { $d.event } elseif ($s.mode -eq 'work' -and $f.filesChanged) { 'PENDING REVIEW' } else { '-' }
                Task    = ([string]$s.taskPreview).Substring(0, [Math]::Min(50, ([string]$s.taskPreview).Length))
            }
        }
        $rows | Select-Object -Last $History | Format-Table -AutoSize | Out-String -Width 220
        "Audit log: $auditFile"
        "Run folders (task, Gemini output, guard log, patch): $runsDir"
        return
    }
    'Apply' {
        $r = Get-Run $Apply
        $m = $r.meta
        $patch = Join-Path $r.dir 'changes.patch'
        if (-not (Test-Path $patch) -or (Get-Item $patch).Length -eq 0) { 'Nothing to apply: the patch is empty.'; return }
        if (-not (Test-Path $m.project)) { New-Item -ItemType Directory -Force $m.project | Out-Null }
        $check = git -C $m.project apply --check $patch 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) {
            Add-Audit @{ id = $Apply; event = 'apply-failed'; detail = $check.Trim() }
            throw "The patch does not apply cleanly (the project probably changed since the delegation):`n$check"
        }
        $files = @(git -C $m.project apply --numstat $patch 2>$null | ForEach-Object { ($_ -split "`t")[2] })
        git -C $m.project apply $patch 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'git apply failed.' }
        Add-Audit @{ id = $Apply; event = 'applied'; project = $m.project; files = $files; by = $userName }
        Remove-Copy $r
        "Applied $($files.Count) file(s) to $($m.project):"
        $files | ForEach-Object { "  $_" }
        "The isolated copy was removed; the task, output, guard log and patch stay in $($r.dir)."
        return
    }
    'Discard' {
        $r = Get-Run $Discard
        Add-Audit @{ id = $Discard; event = 'discarded'; reason = $Reason; by = $userName }
        Remove-Copy $r
        "Run $Discard discarded. Records kept in $($r.dir)."
        return
    }
    'Cleanup' {
        $r = Get-Run $Cleanup
        Remove-Copy $r
        Add-Audit @{ id = $Cleanup; event = 'cleanup' }
        "Isolated copy of run $Cleanup removed. Records kept in $($r.dir)."
        return
    }
}

# ================= Run =================
if (-not $Task -and -not $TaskFile) { throw 'Provide -Task or -TaskFile.' }
if ($TaskFile) { $Task = Get-Content $TaskFile -Raw -Encoding utf8 }
$newProject = $false
if (-not (Test-Path $Project)) {
    if ($Mode -ne 'work') { throw "Project folder not found: $Project" }
    New-Item -ItemType Directory -Force $Project | Out-Null
    $newProject = $true
}
$Project = (Resolve-Path $Project).Path.TrimEnd('\', '/')

$quotaBefore = Get-Quota
if ($Model -eq 'auto') {
    $sel = Select-Model $Complexity $quotaBefore
} else {
    $sel = @{ model = $Model; reason = 'model chosen explicitly'; complexity = $Complexity }
}

$id  = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 4))
$run = Join-Path $runsDir $id
$control = Join-Path $run 'control'
New-Item -ItemType Directory -Force (Join-Path $control '.agents') | Out-Null

# Local hook: exists only inside this run's control folder.
$hookCmd = if ($onWindows) { 'powershell -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $skillDir 'hook.ps1') + '"' }
           else { 'pwsh -NoProfile -NonInteractive -File "' + (Join-Path $skillDir 'hook.ps1') + '"' }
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
        # Work from the repository root so the patch paths match on -Apply.
        $Project = (Resolve-Path $top).Path.TrimEnd('\', '/')
        git -C $Project worktree add --detach $copy HEAD 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the git worktree (does the repo have at least one commit?).' }
        $copyType = 'worktree'
        $dirty = git -C $Project status --porcelain
        if ($dirty) { Write-Warning 'The project has uncommitted changes: the copy starts from the last commit (HEAD), without them.' }
    } else {
        New-Item -ItemType Directory -Force $copy | Out-Null
        $skip = @('node_modules', '.git', '.venv', 'venv', '__pycache__', 'bin', 'obj', 'dist', 'build', '.next', 'target')
        if ($onWindows) {
            robocopy $Project $copy /E /NFL /NDL /NJH /NJS /NP /XD @skip | Out-Null
            if ($LASTEXITCODE -ge 8) { throw 'Copying the project failed.' }
        } else {
            $rsyncArgs = @('-a') + ($skip | ForEach-Object { "--exclude=/$_/" }) + @("$Project/", "$copy/")
            & rsync @rsyncArgs 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'Copying the project failed (rsync).' }
        }
        git -C $copy init -q 2>&1 | Out-Null
        git -C $copy add -A 2>&1 | Out-Null
        git -C $copy -c user.name=agy -c user.email=agy@local commit -q --allow-empty -m base 2>&1 | Out-Null
        $copyType = 'copy'
    }
    $target = $copy
}

$taskBytes = [Text.Encoding]::UTF8.GetBytes($Task)
$taskHash = -join ([Security.Cryptography.SHA256]::Create().ComputeHash($taskBytes) | ForEach-Object { $_.ToString('x2') })
@{ id = $id; mode = $Mode; project = $Project; newProject = $newProject; copy = $copy; copyType = $copyType
   model = $sel.model; modelReason = $sel.reason; complexity = $sel.complexity; date = (Get-Date).ToString('s') } |
    ConvertTo-Json | Set-Content (Join-Path $run 'meta.json') -Encoding utf8
Add-Audit @{ id = $id; event = 'started'; mode = $Mode; project = $Project; newProject = $newProject
             model = $(if ($sel.model) { $sel.model } else { 'agy-default' }); modelReason = $sel.reason; complexity = $sel.complexity
             web = [bool]$Web; taskSha256 = $taskHash; taskPreview = ($Task -replace '\s+', ' ').Substring(0, [Math]::Min(120, ($Task -replace '\s+', ' ').Length))
             gemQuotaBefore = (Get-MinPct $quotaBefore 'gemini') }

$rules = if ($Mode -eq 'read') {
    "- READ mode: you may only READ files inside '$target'. Do not create or modify project files."
} elseif ($newProject) {
    "- WORK mode, NEW project: create all files ONLY inside '$target' (an empty folder; use absolute paths inside it)."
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
2. Files you read and (if any) created or modified, with paths.
3. Doubts, risks or things you could not do (including anything that needs to be run or tested).
"@ | Set-Content (Join-Path $control 'TASK.md') -Encoding utf8

$agyArgs = @('-p', "Read your full instructions in the file $(Join-Path $control 'TASK.md') and follow them.",
    '--add-dir', $target, '--sandbox', '--disable-slash-commands',
    '--output-format', 'json', '--print-timeout', "$($TimeoutMin)m")
if ($Mode -eq 'work') { $agyArgs += @('--mode', 'accept-edits') }
if ($sel.model) { $agyArgs += @('--model', $sel.model) }

$env:AGY_CLAUDE_MODE = $Mode
$env:AGY_CLAUDE_WRITABLE = if ($copy) { $copy } else { '' }
$env:AGY_CLAUDE_WEB = if ($Web) { '1' } else { '' }
$env:AGY_CLAUDE_RUNDIR = $run
Push-Location $control
try { $output = & $agy @agyArgs 2>&1 | Out-String }
finally {
    Pop-Location
    Remove-Item Env:AGY_CLAUDE_MODE, Env:AGY_CLAUDE_WRITABLE, Env:AGY_CLAUDE_WEB, Env:AGY_CLAUDE_RUNDIR -ErrorAction SilentlyContinue
}
$output | Set-Content (Join-Path $run 'output.txt') -Encoding utf8

$json = $null
$line = ($output -split "`r?`n" | Where-Object { $_.TrimStart().StartsWith('{') } | Select-Object -Last 1)
if ($line) { try { $json = $line | ConvertFrom-Json } catch { } }

$guardLog = Join-Path $run 'guard.log'
$guardDenied = if (Test-Path $guardLog) { @(Select-String -Path $guardLog -Pattern ' DENY ' -SimpleMatch).Count } else { 0 }

$changed = @()
if ($Mode -eq 'work') {
    git -C $copy add -A 2>&1 | Out-Null
    $patch = Join-Path $run 'changes.patch'
    git -C $copy diff --cached --binary "--output=$patch"
    $changed = @(git -C $copy diff --cached --name-only)
}

Add-Audit @{ id = $id; event = 'finished'; status = $(if ($json) { $json.status } else { 'NO-JSON' })
             durationS = $(if ($json) { [math]::Round([double]$json.duration_seconds) } else { $null })
             tokens = $(if ($json) { $json.usage.total_tokens } else { $null })
             agyDenied = $(if ($json.denied_actions) { @($json.denied_actions | ForEach-Object { $_.action }) } else { @() })
             guardDenied = $guardDenied; filesChanged = $changed.Count; files = $changed }

# ================= Report =================
"=== DELEGATION $id ($Mode$(if ($newProject) { ', new project' })) ==="
"Model:  $(if ($sel.model) { $sel.model } else { 'agy default' })  -  $($sel.reason)"
if ($json) {
    "Status: $($json.status)   Duration: $([math]::Round([double]$json.duration_seconds))s   Tokens: $($json.usage.total_tokens)   Guard blocks: $guardDenied"
    if ($json.denied_actions) { 'Blocked by agy: ' + (($json.denied_actions | ForEach-Object { $_.action }) -join ', ') }
    ''
    '--- Gemini answer ---'
    $json.response
} else {
    '--- Output without JSON (possible error) ---'
    $output
}

if ($Mode -eq 'work') {
    ''
    '--- Changes in the copy (NOT applied to your project yet) ---'
    if ($changed.Count) { git -C $copy diff --cached --stat } else { '(no changes)' }
    ''
    "Patch:   $patch"
    "Review it, then:  delegate.ps1 -Apply $id     (or -Discard $id -Reason '...')"
}
"Audit:   $run"

Show-QuotaIfUseful (Get-Quota)
