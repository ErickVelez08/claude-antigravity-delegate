# Guardia PreToolUse para Antigravity CLI (agy).
# Solo actua cuando delegar.ps1 pone AGY_CLAUDE_MODO; en tu uso normal de agy
# este hook ni siquiera esta registrado (vive en la carpeta de control temporal).
#
# Reglas:
#   - Terminal (run_command), navegador, URLs y herramientas MCP: bloqueado.
#   - Lecturas: solo dentro de las carpetas del workspace y de la carpeta de
#     artefactos de la conversacion.
#   - Escrituras: modo "consulta" -> solo carpeta de artefactos de agy.
#                 modo "trabajo"  -> ademas, la copia aislada (AGY_CLAUDE_ESCRIBIBLE).
#   - Herramientas desconocidas: bloqueadas (y quedan en el log para revisarlas).
# Ante cualquier error interno responde "deny".

$ErrorActionPreference = 'Stop'

function Write-Decision([string]$decision, [string]$reason) {
    $o = @{ decision = $decision }
    if ($reason) { $o.reason = $reason }
    [Console]::Out.Write(($o | ConvertTo-Json -Compress))
}

$modo = $env:AGY_CLAUDE_MODO
$raw = [Console]::In.ReadToEnd()
if (-not $modo) { [Console]::Out.Write('{}'); exit 0 }

try {
    $evt  = $raw | ConvertFrom-Json
    $tool = [string]$evt.toolCall.name
    $targs = $evt.toolCall.args
    $cwd  = [string]$evt.cwd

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

    $artefactos = [string]$evt.artifactDirectoryPath
    $lectura = @($evt.workspacePaths) + @($cwd, $artefactos)
    $escritura = @($artefactos)
    if ($modo -eq 'trabajo' -and $env:AGY_CLAUDE_ESCRIBIBLE) { $escritura += $env:AGY_CLAUDE_ESCRIBIBLE }

    # Herramientas siempre bloqueadas.
    if ($tool -match '^(run_command|send_command_input|browser_|read_url|execute_url|download_url|open_browser|mcp_|ask_custom_permission)' -or $tool -match 'mcp') {
        if (-not ($env:AGY_CLAUDE_WEB -eq '1' -and $tool -match '^(read_url|search_web)$')) {
            $why = "Herramienta '$tool' bloqueada por la delegacion de Claude. Trabaja solo con herramientas de archivos."
            Add-Content -Path (Join-Path $env:TEMP 'agy-claude-hook.log') -Value "DENY $tool" -Encoding utf8
            Write-Decision 'deny' $why; exit 0
        }
    }

    $esLectura   = $tool -match '^(read_file|view_file|view_.*|list_dir.*|list_files|find_.*|grep.*|search.*|codebase_search|glob)$'
    $esEscritura = $tool -match '^(write_file|write_to_file|edit_file|replace_.*|multi_edit.*|create_file|delete_file|move_file|rename_file|apply_patch)$'

    if (-not ($esLectura -or $esEscritura)) {
        if ($tool -match '^(search_web)$' -and $env:AGY_CLAUDE_WEB -eq '1') { Write-Decision 'allow'; exit 0 }
        Add-Content -Path (Join-Path $env:TEMP 'agy-claude-hook.log') -Value "DENY-UNKNOWN $tool $($raw)" -Encoding utf8
        Write-Decision 'deny' "Herramienta '$tool' no permitida en la delegacion."; exit 0
    }

    # Revisa todas las rutas que aparezcan en los argumentos.
    $permitidas = if ($esEscritura) { $escritura } else { $lectura }
    $rutas = @()
    foreach ($prop in $targs.PSObject.Properties) {
        $v = $prop.Value
        $vals = if ($v -is [array]) { $v } else { @($v) }
        foreach ($x in $vals) {
            if ($x -isnot [string] -or -not $x) { continue }
            $pareceRuta = ($prop.Name -match '(?i)path|file|dir|target|uri|root|cwd|source|dest') -or ($x -match '^([A-Za-z]:[\\/]|\\\\|~[\\/]|file:///)')
            if ($pareceRuta -and $x.Length -lt 1024 -and $x -notmatch '[\r\n*?<>|"]') { $rutas += (Get-Full $x) }
        }
    }
    if ($esEscritura -and $rutas.Count -eq 0) { Write-Decision 'deny' 'No se pudo determinar la ruta de escritura.'; exit 0 }
    foreach ($r in $rutas) {
        if (-not (Test-Under $r $permitidas)) {
            Add-Content -Path (Join-Path $env:TEMP 'agy-claude-hook.log') -Value "DENY-PATH $tool $r" -Encoding utf8
            $donde = if ($esEscritura) { 'escribir' } else { 'leer' }
            Write-Decision 'deny' "No tienes permiso para $donde '$r'. Limitate a las carpetas indicadas en tus instrucciones."; exit 0
        }
    }
    Write-Decision 'allow'
}
catch {
    Write-Decision 'deny' "Guardia de Claude: error interno ($($_.Exception.Message)); accion bloqueada."
}

