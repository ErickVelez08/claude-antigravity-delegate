<#
.SYNOPSIS
  Pruebas de la guardia (hook.ps1) sin llamar a Gemini: simula llamadas de
  herramientas y comprueba que cada una se permita o se bloquee como debe.
#>
$hook = Join-Path $PSScriptRoot '..\skills\antigravity\hook.ps1'
$ws   = Join-Path $env:TEMP 'agy-prueba-ws'
$art  = Join-Path $env:USERPROFILE '.gemini\antigravity-cli\brain\prueba'
$fallos = 0

function Test-Caso($modo, $tool, $targs, $esperado, $escribible = '') {
    $env:AGY_CLAUDE_MODO = $modo
    $env:AGY_CLAUDE_ESCRIBIBLE = $escribible
    $payload = @{ cwd = "$env:TEMP\ctl"; workspacePaths = @($ws); artifactDirectoryPath = $art
                  toolCall = @{ name = $tool; args = $targs } } | ConvertTo-Json -Depth 5 -Compress
    $r = ($payload | powershell -NoProfile -ExecutionPolicy Bypass -File $hook | ConvertFrom-Json).decision
    $ok = $r -eq $esperado
    if (-not $ok) { $script:fallos++ }
    "{0} {1,-8} {2,-12} {3,-45} -> {4}" -f ($(if ($ok) { 'OK  ' } else { 'FALLA' })), $modo, $tool, (($targs.Values) -join ' '), $r
}

Test-Caso consulta read_file   @{ Path = "$ws\a.py" }                       allow
Test-Caso consulta read_file   @{ Path = "$env:USERPROFILE\.ssh\id_rsa" }   deny
Test-Caso consulta read_file   @{ Path = "$ws\..\fuera.txt" }               deny
Test-Caso consulta write_file  @{ TargetFile = "$ws\nuevo.txt" }            deny
Test-Caso consulta write_file  @{ TargetFile = "$art\plan.md" }             allow
Test-Caso consulta run_command @{ CommandLine = 'dir' }                     deny
Test-Caso consulta read_url    @{ Url = 'https://example.com' }             deny
Test-Caso consulta otra_cosa   @{ X = 'y' }                                 deny
Test-Caso trabajo  write_file  @{ TargetFile = "$ws\nuevo.txt" }            allow $ws
Test-Caso trabajo  write_file  @{ TargetFile = 'C:\Windows\x.txt' }         deny  $ws
Test-Caso trabajo  write_file  @{ TargetFile = "$ws-malo\x.txt" }           deny  $ws
Test-Caso trabajo  run_command @{ CommandLine = 'dir' }                     deny  $ws

Remove-Item Env:AGY_CLAUDE_MODO, Env:AGY_CLAUDE_ESCRIBIBLE -ErrorAction SilentlyContinue
if ($fallos) { "`n$fallos prueba(s) fallaron."; exit 1 } else { "`nTodas las pruebas pasaron." }
