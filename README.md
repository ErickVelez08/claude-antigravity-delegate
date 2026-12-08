# claude-antigravity-delegar

Skill para **Claude Code** que le permite delegar trabajo a **Gemini** a travÃ©s de
**Antigravity CLI (`agy`)**, con Claude como jefe: Claude planifica, Gemini ejecuta
con permisos mÃ­nimos y Claude revisa todo antes de usarlo.

La idea: si tienes plan en Claude y en Antigravity, aprovechar ambos. El trabajo
pesado y de bajo riesgo (leer muchos archivos, resumir, borradores) lo hace Gemini;
las decisiones y la revisiÃ³n, Claude.

## Modos

| Modo | QuÃ© puede hacer Gemini | Tu proyecto |
|---|---|---|
| `consulta` (por defecto) | Leer archivos del proyecto y responder | No se modifica |
| `trabajo` | Editar una **copia aislada** (git worktree o copia) | No se toca: queda un `cambios.patch` que Claude revisa y aplica |

## Seguridad

Cada delegaciÃ³n crea una carpeta de control temporal con su propio hook
`PreToolUse` (`hook.ps1`). Ese hook bloquea:

- Terminal (`run_command`), navegador, URLs y herramientas MCP.
- Cualquier herramienta desconocida.
- Leer o escribir fuera de las carpetas permitidas (por ejemplo `~\.ssh`).
- En modo consulta, cualquier escritura (salvo los artefactos internos de agy).

AdemÃ¡s:

- **No** modifica la configuraciÃ³n global de Antigravity ni el `settings.json` de Claude.
- **No** registra hooks que se ejecuten en cada sesiÃ³n.
- **Nunca** usa `--dangerously-skip-permissions`.
- No descarga ni ejecuta instaladores remotos.

**Por quÃ© hace falta la guardia:** en pruebas con `agy` 1.5, en modo `-p` Gemini
pudo escribir archivos fuera de su carpeta sin pedir permiso, incluso con `--sandbox`.

**LÃ­mite conocido:** los hooks de usuario de Antigravity "fallan abiertos": si
PowerShell no pudiera arrancar el hook, agy seguirÃ­a sin Ã©l. Por eso el modo trabajo
ademÃ¡s opera sobre una copia.

## Requisitos

- Windows con PowerShell 5.1 o superior.
- [Claude Code](https://claude.com/claude-code).
- Antigravity CLI (`agy`) instalado desde la pÃ¡gina oficial de Antigravity, con sesiÃ³n iniciada.
- Git (solo para el modo trabajo): `winget install --id Git.Git -e`

## InstalaciÃ³n

```powershell
git clone https://github.com/ErickVelez08/claude-antigravity-delegar
cd claude-antigravity-delegar
.\install.ps1
```

Reinicia Claude Code. Para quitarla: `.\install.ps1 -Desinstalar`.

## Uso

PÃ­deselo a Claude en lenguaje normal, por ejemplo:

- "Delega a Gemini un resumen de cÃ³mo estÃ¡ organizado este proyecto."
- "Que Gemini escriba los tests de `utils.py`; tÃº revisas el parche."

Claude ejecuta `delegar.ps1` por ti. TambiÃ©n puedes usarlo a mano:

```powershell
$d = "$env:USERPROFILE\.claude\skills\antigravity\delegar.ps1"
& $d -Proyecto C:\code\app -Tarea "Explica la arquitectura"
& $d -Modo trabajo -Proyecto C:\code\app -Tarea "Corrige el bug de resta en calc.py"
& $d -Limpiar <id>
```

ParÃ¡metros: `-Modelo` (ver `agy models`), `-Esfuerzo`, `-TimeoutMin`, `-ArchivoTarea`,
`-Web` (permite solo `read_url` y `search_web`).

Para ver tu cuota de Antigravity: `agy usage`.

## Pruebas

```powershell
.\tests\prueba-guardia.ps1
```

Simula llamadas de herramientas y comprueba que la guardia permita o bloquee cada una.

## CrÃ©ditos

Inspirado en [itzsebas121/claude-antigravity-skill](https://github.com/itzsebas121/claude-antigravity-skill)
(MIT). Este proyecto es una reescritura independiente con un enfoque mÃ¡s restrictivo.

## Licencia

MIT. Ver [LICENSE](LICENSE).
