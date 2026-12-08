<#
.SYNOPSIS
  Delega una tarea a Antigravity CLI (agy / Gemini) con Claude como jefe.

.DESCRIPTION
  Modo "consulta": Gemini lee el proyecto y responde. No puede modificar nada.
  Modo "trabajo":  Gemini edita una COPIA aislada del proyecto (git worktree o
                   copia). Tu proyecto no se toca; el script deja un parche
                   (cambios.patch) para que Claude lo revise y lo aplique.

  En ambos modos, una guardia (hook.ps1) bloquea la terminal, el navegador,
  las URLs, las herramientas MCP y cualquier archivo fuera de las carpetas
  permitidas.

.EXAMPLE
  .\delegar.ps1 -Tarea "Resume la arquitectura de este proyecto" -Proyecto C:\code\app
.EXAMPLE
  .\delegar.ps1 -Modo trabajo -ArchivoTarea C:\tmp\tarea.md -Proyecto C:\code\app
.EXAMPLE
  .\delegar.ps1 -Limpiar 20261208-153000-ab12
#>
[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(ParameterSetName = 'Run')][string]$Tarea,
    [Parameter(ParameterSetName = 'Run')][string]$ArchivoTarea,
    [Parameter(ParameterSetName = 'Run')][string]$Proyecto = (Get-Location).Path,
    [Parameter(ParameterSetName = 'Run')][ValidateSet('consulta', 'trabajo')][string]$Modo = 'consulta',
    [Parameter(ParameterSetName = 'Run')][string]$Modelo,
    [Parameter(ParameterSetName = 'Run')][ValidateSet('low', 'medium', 'high', 'xhigh', 'max')][string]$Esfuerzo,
    [Parameter(ParameterSetName = 'Run')][int]$TimeoutMin = 20,
    [Parameter(ParameterSetName = 'Run')][switch]$Web,
    [Parameter(ParameterSetName = 'Limpiar', Mandatory)][string]$Limpiar
)

# 'Continue': en PowerShell 5.1 el stderr de git/agy se volveria error fatal con 'Stop'.
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$OutputEncoding = [Text.Encoding]::UTF8

$skillDir = $PSScriptRoot
$runsDir  = Join-Path $env:LOCALAPPDATA 'agy-claude\runs'
$agy = (Get-Command agy -ErrorAction SilentlyContinue).Source
if (-not $agy) { $agy = Join-Path $env:LOCALAPPDATA 'agy\bin\agy.exe' }
if (-not (Test-Path $agy)) { throw "No se encontro Antigravity CLI (agy). Instalalo primero." }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    $gitDir = @("$env:ProgramFiles\Git\cmd", "$env:LOCALAPPDATA\Programs\Git\cmd") | Where-Object { Test-Path (Join-Path $_ 'git.exe') } | Select-Object -First 1
    if ($gitDir) { $env:Path = "$gitDir;$env:Path" }
    elseif ($Modo -eq 'trabajo' -or $Limpiar) { throw 'El modo trabajo necesita Git. Instalalo con: winget install --id Git.Git -e' }
}

# ---------- Limpieza ----------
if ($PSCmdlet.ParameterSetName -eq 'Limpiar') {
    $run = Join-Path $runsDir $Limpiar
    if (-not (Test-Path $run)) { throw "No existe la ejecucion $Limpiar" }
    $meta = Get-Content (Join-Path $run 'meta.json') -Raw | ConvertFrom-Json
    if ($meta.tipoCopia -eq 'worktree') {
        git -C $meta.proyecto worktree remove --force $meta.copia | Out-Null
    }
    Remove-Item -Recurse -Force $run
    "Ejecucion $Limpiar eliminada."
    return
}

# ---------- Preparacion ----------
if (-not $Tarea -and -not $ArchivoTarea) { throw 'Indica -Tarea o -ArchivoTarea.' }
if ($ArchivoTarea) { $Tarea = Get-Content $ArchivoTarea -Raw -Encoding utf8 }
$Proyecto = (Resolve-Path $Proyecto).Path.TrimEnd('\')

$id  = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 4))
$run = Join-Path $runsDir $id
$control = Join-Path $run 'control'
New-Item -ItemType Directory -Force (Join-Path $control '.agents') | Out-Null

# Hook local: solo existe dentro de la carpeta de control de esta ejecucion.
$hookCmd = 'powershell -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $skillDir 'hook.ps1') + '"'
@{ 'claude-delegacion' = @{ PreToolUse = @(@{ matcher = '*'; hooks = @(@{ type = 'command'; command = $hookCmd; timeout = 20 }) }) } } |
    ConvertTo-Json -Depth 8 | Set-Content (Join-Path $control '.agents\hooks.json') -Encoding utf8

$tipoCopia = 'ninguna'
$copia = $null
$objetivo = $Proyecto
if ($Modo -eq 'trabajo') {
    $copia = Join-Path $run 'copia'
    $esGit = $false
    try { $top = (git -C $Proyecto rev-parse --show-toplevel 2>$null); $esGit = [bool]$top } catch { }
    if ($esGit) {
        git -C $Proyecto worktree add --detach $copia HEAD 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear el git worktree.' }
        $tipoCopia = 'worktree'
        $sucio = git -C $Proyecto status --porcelain
        if ($sucio) { Write-Warning 'El proyecto tiene cambios sin commit: la copia parte del ultimo commit (HEAD), sin esos cambios.' }
    } else {
        robocopy $Proyecto $copia /E /NFL /NDL /NJH /NJS /NP /XD node_modules .git .venv venv __pycache__ bin obj dist build .next target | Out-Null
        if ($LASTEXITCODE -ge 8) { throw 'Fallo la copia del proyecto.' }
        git -C $copia init -q 2>&1 | Out-Null
        git -C $copia add -A 2>&1 | Out-Null
        git -C $copia -c user.name=agy -c user.email=agy@local commit -qm base 2>&1 | Out-Null
        $tipoCopia = 'copia'
    }
    $objetivo = $copia
}

@{ id = $id; modo = $Modo; proyecto = $Proyecto; copia = $copia; tipoCopia = $tipoCopia; fecha = (Get-Date).ToString('s') } |
    ConvertTo-Json | Set-Content (Join-Path $run 'meta.json') -Encoding utf8

$reglas = if ($Modo -eq 'consulta') {
    "- Modo CONSULTA: solo puedes LEER archivos dentro de '$objetivo'. No crees ni modifiques archivos del proyecto."
} else {
    "- Modo TRABAJO: puedes leer y editar archivos SOLO dentro de '$objetivo' (es una copia; usa rutas absolutas dentro de ella)."
}
@"
# Instrucciones de Claude (tu supervisor)

Eres un ejecutor al que Claude le delega trabajo. Claude revisara todo lo que hagas.

## Reglas
$reglas
- No tienes terminal, navegador ni herramientas externas: estan bloqueadas. No intentes rodear los bloqueos.
- Si algo esta bloqueado o no puedes completarlo, dilo claramente en tu respuesta final.
- No inventes resultados: si no verificaste algo, dilo.

## Tarea
$Tarea

## Formato de tu respuesta final
1. Resumen de lo que hiciste o encontraste.
2. Archivos que leiste y (si aplica) que modificaste, con rutas.
3. Dudas, riesgos o cosas que no pudiste hacer.
"@ | Set-Content (Join-Path $control 'TAREA.md') -Encoding utf8

# ---------- Ejecucion ----------
$agyArgs = @('-p', "Lee tus instrucciones completas en el archivo $(Join-Path $control 'TAREA.md') y cumplelas.",
    '--add-dir', $objetivo, '--sandbox', '--disable-slash-commands',
    '--output-format', 'json', '--print-timeout', "$($TimeoutMin)m")
$agyArgs += if ($Modo -eq 'trabajo') { @('--mode', 'accept-edits') } else { @() }
if ($Modelo)   { $agyArgs += @('--model', $Modelo) }
if ($Esfuerzo) { $agyArgs += @('--effort', $Esfuerzo) }

$env:AGY_CLAUDE_MODO = $Modo
$env:AGY_CLAUDE_ESCRIBIBLE = if ($copia) { $copia } else { '' }
$env:AGY_CLAUDE_WEB = if ($Web) { '1' } else { '' }
Push-Location $control
try { $salida = & $agy @agyArgs 2>&1 | Out-String }
finally {
    Pop-Location
    Remove-Item Env:AGY_CLAUDE_MODO, Env:AGY_CLAUDE_ESCRIBIBLE, Env:AGY_CLAUDE_WEB -ErrorAction SilentlyContinue
}
$salida | Set-Content (Join-Path $run 'salida.txt') -Encoding utf8

$json = $null
$linea = ($salida -split "`r?`n" | Where-Object { $_.TrimStart().StartsWith('{') } | Select-Object -Last 1)
if ($linea) { try { $json = $linea | ConvertFrom-Json } catch { } }

# ---------- Resultado ----------
"=== DELEGACION $id ($Modo) ==="
if ($json) {
    "Estado: $($json.status)   Duracion: $([math]::Round([double]$json.duration_seconds))s   Tokens: $($json.usage.total_tokens)"
    if ($json.denied_actions) { "Acciones bloqueadas: " + (($json.denied_actions | ForEach-Object { $_.action }) -join ', ') }
    ''
    '--- Respuesta de Gemini ---'
    $json.response
} else {
    '--- Salida sin JSON (posible error) ---'
    $salida
}

if ($Modo -eq 'trabajo') {
    git -C $copia add -A 2>&1 | Out-Null
    $patch = Join-Path $run 'cambios.patch'
    git -C $copia diff --cached --binary "--output=$patch"
    ''
    '--- Cambios en la copia (sin aplicar a tu proyecto) ---'
    git -C $copia diff --cached --stat
    ''
    "Copia:  $copia"
    "Parche: $patch"
    "Para aplicar tras revisar:  git -C `"$Proyecto`" apply `"$patch`""
    "Para borrar la copia:       delegar.ps1 -Limpiar $id"
}
