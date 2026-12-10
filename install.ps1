<#
.SYNOPSIS
  Installs the "antigravity" skill into Claude Code (personal skills folder).

.DESCRIPTION
  It only copies skills\antigravity to ~\.claude\skills\antigravity.
  It does not touch settings.json, registers no global hooks and downloads nothing.
  Use -Uninstall (or -Desinstalar) to remove it.
#>
param([Alias('Desinstalar')][switch]$Uninstall)

$onWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or $IsWindows
$homeDir = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$dest = Join-Path $homeDir (Join-Path '.claude' (Join-Path 'skills' 'antigravity'))

if ($Uninstall) {
    if (Test-Path $dest) { Remove-Item -Recurse -Force $dest; "Skill removed from $dest" }
    else { 'The skill was not installed.' }
    return
}

$source = Join-Path $PSScriptRoot (Join-Path 'skills' 'antigravity')
New-Item -ItemType Directory -Force $dest | Out-Null
# Replace the previous version completely (removes files renamed in newer versions).
Get-ChildItem $dest -File | Remove-Item -Force
Copy-Item -Path (Join-Path $source '*') -Destination $dest -Force
"Skill installed in $dest"

if (-not (Get-Command agy -ErrorAction SilentlyContinue) -and -not ($onWindows -and (Test-Path "$env:LOCALAPPDATA\agy\bin\agy.exe")) -and -not (Test-Path (Join-Path $homeDir '.local/bin/agy'))) {
    Write-Warning 'Antigravity CLI (agy) not found. Install it from the official Antigravity site and sign in.'
}
if (-not (Get-Command git -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:ProgramFiles\Git\cmd\git.exe")) {
    if ($onWindows) { Write-Warning 'Git not found. "work" mode needs it: winget install --id Git.Git -e' }
    else { Write-Warning 'Git not found. "work" mode needs it: install it with your package manager.' }
}
if (-not $onWindows -and -not (Get-Command rsync -ErrorAction SilentlyContinue)) {
    Write-Warning 'rsync not found. "work" mode uses it to copy non-git projects: install it with your package manager.'
}
'Restart Claude Code so it picks up the skill.'
