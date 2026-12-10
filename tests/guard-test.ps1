<#
.SYNOPSIS
  Tests the guard (hook.ps1) without calling Gemini: simulates tool calls and
  checks that each one is allowed or blocked as expected. Runs on Windows
  (PowerShell 5.1+) and Linux/macOS (pwsh 7+).
#>
$onWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or $IsWindows
$hook = Join-Path $PSScriptRoot (Join-Path '..' (Join-Path 'skills' (Join-Path 'antigravity' 'hook.ps1')))
$tmp  = [IO.Path]::GetTempPath().TrimEnd('\', '/')
$homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$s    = [IO.Path]::DirectorySeparatorChar
$ws   = Join-Path $tmp 'agy-test-ws'
$art  = Join-Path $homeDir ".gemini${s}antigravity-cli${s}brain${s}test"
$sysFile = if ($onWindows) { 'C:\Windows\x.txt' } else { '/etc/x.conf' }
$shell = if ($onWindows) { 'powershell' } else { 'pwsh' }
$failures = 0

function Test-Case($mode, $tool, $targs, $expected, $writable = '', $web = '') {
    $env:AGY_CLAUDE_MODE = $mode
    $env:AGY_CLAUDE_WRITABLE = $writable
    $env:AGY_CLAUDE_WEB = $web
    $payload = @{ cwd = (Join-Path $tmp 'ctl'); workspacePaths = @($ws); artifactDirectoryPath = $art
                  toolCall = @{ name = $tool; args = $targs } } | ConvertTo-Json -Depth 5 -Compress
    $r = ($payload | & $shell -NoProfile -ExecutionPolicy Bypass -File $hook | ConvertFrom-Json).decision
    $ok = $r -eq $expected
    if (-not $ok) { $script:failures++ }
    "{0} {1,-5} {2,-12} {3,-50} -> {4}" -f ($(if ($ok) { 'OK  ' } else { 'FAIL' })), $mode, $tool, (($targs.Values) -join ' '), $r
}

Test-Case read read_file   @{ Path = "$ws${s}a.py" }                            allow
Test-Case read read_file   @{ Path = "$homeDir${s}.ssh${s}id_rsa" }             deny
Test-Case read read_file   @{ Path = "$ws${s}..${s}outside.txt" }               deny
Test-Case read read_file   @{ Path = "file:///$($ws.TrimStart('/'))/a.py" }    allow
Test-Case read grep_search @{ Query = 'x'; SearchPath = '~/.ssh' }              deny
Test-Case read write_file  @{ TargetFile = "$ws${s}new.txt" }                   deny
Test-Case read write_file  @{ TargetFile = "$art${s}plan.md" }                  allow
Test-Case read run_command @{ CommandLine = 'ls' }                              deny
Test-Case read read_url    @{ Url = 'https://example.com' }                     deny
Test-Case read read_url    @{ Url = 'https://example.com' }                     allow '' '1'
Test-Case read other_tool  @{ X = 'y' }                                         deny
Test-Case work write_file  @{ TargetFile = "$ws${s}new.txt" }                   allow $ws
Test-Case work write_file  @{ TargetFile = "$ws${s}a.js"; CodeContent = '// hi' } allow $ws
Test-Case work write_file  @{ TargetFile = $sysFile }                           deny  $ws
Test-Case work write_file  @{ TargetFile = "$ws-evil${s}x.txt" }                deny  $ws
Test-Case work run_command @{ CommandLine = 'ls' }                              deny  $ws
if (-not $onWindows) {
    # Linux paths are case-sensitive: a differently cased folder is another folder.
    Test-Case work write_file @{ TargetFile = "$($ws.ToUpper())${s}x.txt" }     deny  $ws
}

Remove-Item Env:AGY_CLAUDE_MODE, Env:AGY_CLAUDE_WRITABLE, Env:AGY_CLAUDE_WEB -ErrorAction SilentlyContinue
if ($failures) { "`n$failures test(s) failed."; exit 1 } else { "`nAll tests passed." }
