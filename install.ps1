<#
.SYNOPSIS
  Instala la skill "antigravity" en Claude Code (carpeta personal de skills).

.DESCRIPTION
  Solo copia skills\antigravity a ~\.claude\skills\antigravity.
  No toca settings.json, no registra hooks globales y no descarga nada.
  Usa -Desinstalar para quitarla.
#>
param([switch]$Desinstalar)

$destino = Join-Path $env:USERPROFILE '.claude\skills\antigravity'

if ($Desinstalar) {
    if (Test-Path $destino) { Remove-Item -Recurse -Force $destino; "Skill eliminada de $destino" }
    else { 'La skill no estaba instalada.' }
    return
}

$origen = Join-Path $PSScriptRoot 'skills\antigravity'
New-Item -ItemType Directory -Force $destino | Out-Null
Copy-Item -Path (Join-Path $origen '*') -Destination $destino -Force
"Skill instalada en $destino"

if (-not (Get-Command agy -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:LOCALAPPDATA\agy\bin\agy.exe")) {
    Write-Warning 'No se encontro Antigravity CLI (agy). Instalalo desde la pagina oficial de Antigravity e inicia sesion.'
}
if (-not (Get-Command git -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:ProgramFiles\Git\cmd\git.exe")) {
    Write-Warning 'No se encontro Git. El modo "trabajo" lo necesita: winget install --id Git.Git -e'
}
'Reinicia Claude Code para que detecte la skill.'
