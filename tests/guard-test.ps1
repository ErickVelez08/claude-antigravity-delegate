<#
.SYNOPSIS
  Tests the guard (hook.ps1) without calling Gemini: simulates tool calls and
  checks that each one is allowed or blocked as expected.
#>
$hook = Join-Path $PSScriptRoot '..\skills\antigravity\hook.ps1'
$ws   = Join-Path $env:TEMP 'agy-test-ws'
$art  = Join-Path $env:USERPROFILE '.gemini\antigravity-cli\brain\test'
$failures = 0

function Test-Case($mode, $tool, $targs, $expected, $writable = '', $web = '') {
    $env:AGY_CLAUDE_MODE = $mode
    $env:AGY_CLAUDE_WRITABLE = $writable
    $env:AGY_CLAUDE_WEB = $web
    $payload = @{ cwd = "$env:TEMP\ctl"; workspacePaths = @($ws); artifactDirectoryPath = $art
                  toolCall = @{ name = $tool; args = $targs } } | ConvertTo-Json -Depth 5 -Compress
    $r = ($payload | powershell -NoProfile -ExecutionPolicy Bypass -File $hook | ConvertFrom-Json).decision
    $ok = $r -eq $expected
    if (-not $ok) { $script:failures++ }
    "{0} {1,-5} {2,-12} {3,-45} -> {4}" -f ($(if ($ok) { 'OK  ' } else { 'FAIL' })), $mode, $tool, (($targs.Values) -join ' '), $r
}

Test-Case read read_file   @{ Path = "$ws\a.py" }                       allow
Test-Case read read_file   @{ Path = "$env:USERPROFILE\.ssh\id_rsa" }   deny
Test-Case read read_file   @{ Path = "$ws\..\outside.txt" }             deny
Test-Case read write_file  @{ TargetFile = "$ws\new.txt" }              deny
Test-Case read write_file  @{ TargetFile = "$art\plan.md" }             allow
Test-Case read run_command @{ CommandLine = 'dir' }                     deny
Test-Case read read_url    @{ Url = 'https://example.com' }             deny
Test-Case read read_url    @{ Url = 'https://example.com' }             allow '' '1'
Test-Case read other_tool  @{ X = 'y' }                                 deny
Test-Case work write_file  @{ TargetFile = "$ws\new.txt" }              allow $ws
Test-Case work write_file  @{ TargetFile = 'C:\Windows\x.txt' }         deny  $ws
Test-Case work write_file  @{ TargetFile = "$ws-evil\x.txt" }           deny  $ws
Test-Case work run_command @{ CommandLine = 'dir' }                     deny  $ws

Remove-Item Env:AGY_CLAUDE_MODE, Env:AGY_CLAUDE_WRITABLE, Env:AGY_CLAUDE_WEB -ErrorAction SilentlyContinue
if ($failures) { "`n$failures test(s) failed."; exit 1 } else { "`nAll tests passed." }
