# PreToolUse guard for Antigravity CLI (agy).
# Only active when delegate.ps1 sets AGY_CLAUDE_MODE; it is registered only in
# the temporary control folder of each run, never globally.
#
# Rules:
#   - Terminal (run_command), browser, URLs and MCP tools: denied.
#   - Reads: only inside the workspace folders and the conversation's
#     artifact folder.
#   - Writes: "read" mode -> only agy's artifact folder.
#             "work" mode -> also the isolated copy (AGY_CLAUDE_WRITABLE).
#   - Unknown tools: denied (and logged for review).
# Any internal error results in "deny".

$ErrorActionPreference = 'Stop'

function Write-Decision([string]$decision, [string]$reason) {
    $o = @{ decision = $decision }
    if ($reason) { $o.reason = $reason }
    [Console]::Out.Write(($o | ConvertTo-Json -Compress))
}

$mode = $env:AGY_CLAUDE_MODE
$raw = [Console]::In.ReadToEnd()
if (-not $mode) { [Console]::Out.Write('{}'); exit 0 }
$logFile = Join-Path $env:TEMP 'agy-claude-hook.log'

try {
    $evt   = $raw | ConvertFrom-Json
    $tool  = [string]$evt.toolCall.name
    $targs = $evt.toolCall.args
    $cwd   = [string]$evt.cwd

    function Get-Full([string]$p) {
        if ($p.StartsWith('~')) { $p = $env:USERPROFILE + $p.Substring(1) }
        if ($p -match '^file:///') { $p = [Uri]::UnescapeDataString($p.Substring(8)) }
        if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $cwd $p }
        return [IO.Path]::GetFullPath($p).TrimEnd('\', '/')
    }
    function Test-Under([string]$path, [string[]]$roots) {
        foreach ($r in $roots) {
            if (-not $r) { continue }
            $rf = Get-Full $r
            if ($path -ieq $rf -or $path.StartsWith($rf + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        return $false
    }

    $artifacts = [string]$evt.artifactDirectoryPath
    $readRoots = @($evt.workspacePaths) + @($cwd, $artifacts)
    $writeRoots = @($artifacts)
    if ($mode -eq 'work' -and $env:AGY_CLAUDE_WRITABLE) { $writeRoots += $env:AGY_CLAUDE_WRITABLE }
    $webAllowed = $env:AGY_CLAUDE_WEB -eq '1'

    # Always-denied tools (read_url/search_web only with -Web).
    if ($webAllowed -and $tool -match '^(read_url|search_web)$') { Write-Decision 'allow'; exit 0 }
    if ($tool -match '^(run_command|send_command_input|browser_|read_url|search_web|execute_url|download_url|open_browser|ask_custom_permission)' -or $tool -match 'mcp') {
        Add-Content -Path $logFile -Value "DENY $tool" -Encoding utf8
        Write-Decision 'deny' "Tool '$tool' is blocked by Claude's delegation guard. Use file tools only."; exit 0
    }

    $isRead  = $tool -match '^(read_file|view_file|view_.*|list_dir.*|list_files|find_.*|grep.*|search.*|codebase_search|glob)$'
    $isWrite = $tool -match '^(write_file|write_to_file|edit_file|replace_.*|multi_edit.*|create_file|delete_file|move_file|rename_file|apply_patch)$'

    if (-not ($isRead -or $isWrite)) {
        Add-Content -Path $logFile -Value "DENY-UNKNOWN $tool $raw" -Encoding utf8
        Write-Decision 'deny' "Tool '$tool' is not allowed during delegation."; exit 0
    }

    # Check every path that appears in the arguments.
    $allowed = if ($isWrite) { $writeRoots } else { $readRoots }
    $paths = @()
    foreach ($prop in $targs.PSObject.Properties) {
        $v = $prop.Value
        $vals = if ($v -is [array]) { $v } else { @($v) }
        foreach ($x in $vals) {
            if ($x -isnot [string] -or -not $x) { continue }
            $looksLikePath = ($prop.Name -match '(?i)path|file|dir|target|uri|root|cwd|source|dest') -or ($x -match '^([A-Za-z]:[\\/]|\\\\|~[\\/]|file:///)')
            if ($looksLikePath -and $x.Length -lt 1024 -and $x -notmatch '[\r\n*?<>|"]') { $paths += (Get-Full $x) }
        }
    }
    if ($isWrite -and $paths.Count -eq 0) { Write-Decision 'deny' 'Could not determine the write path.'; exit 0 }
    foreach ($p in $paths) {
        if (-not (Test-Under $p $allowed)) {
            Add-Content -Path $logFile -Value "DENY-PATH $tool $p" -Encoding utf8
            $verb = if ($isWrite) { 'write' } else { 'read' }
            Write-Decision 'deny' "You are not allowed to $verb '$p'. Stay inside the folders given in your instructions."; exit 0
        }
    }
    Write-Decision 'allow'
}
catch {
    Write-Decision 'deny' "Claude guard: internal error ($($_.Exception.Message)); action blocked."
}
