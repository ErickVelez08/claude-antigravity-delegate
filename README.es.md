# claude-antigravity-delegar

[English](README.md) | **Español**

Skill para **Claude Code** que le permite delegar trabajo a **Gemini** a través de
**Antigravity CLI (`agy`)**, con Claude como jefe: Claude planifica, Gemini ejecuta
con permisos mínimos y Claude revisa todo antes de usarlo.

La idea: si tienes plan en Claude y en Antigravity, aprovechar ambos. El trabajo
pesado y de bajo riesgo (leer muchos archivos, resumir, borradores) lo hace Gemini;
las decisiones y la revisión, Claude.

## Modos

| Modo | Qué puede hacer Gemini | Tu proyecto |
|---|---|---|
| `read` / `consulta` (por defecto) | Leer archivos del proyecto y responder | No se modifica |
| `work` / `trabajo` | Editar una **copia aislada** (git worktree o copia) | No se toca: queda un `changes.patch` que Claude revisa y aplica |

## Seguridad

Cada delegación crea una carpeta de control temporal con su propio hook
`PreToolUse` (`hook.ps1`). Ese hook bloquea:

- Terminal (`run_command`), navegador, URLs y herramientas MCP.
- Cualquier herramienta desconocida.
- Leer o escribir fuera de las carpetas permitidas (por ejemplo `~\.ssh`).
- En modo consulta, cualquier escritura (salvo los artefactos internos de agy).

Además:

- **No** modifica la configuración global de Antigravity ni el `settings.json` de Claude.
- **No** registra hooks que se ejecuten en cada sesión.
- **Nunca** usa `--dangerously-skip-permissions`.
- No descarga ni ejecuta instaladores remotos.

**Por qué hace falta la guardia:** en pruebas con `agy` 1.5, en modo `-p` Gemini
pudo escribir archivos fuera de su carpeta sin pedir permiso, incluso con `--sandbox`.

**Límite conocido:** los hooks de usuario de Antigravity "fallan abiertos": si
PowerShell no pudiera arrancar el hook, agy seguiría sin él. Por eso el modo trabajo
además opera sobre una copia.

## Requisitos

- Windows con PowerShell 5.1 o superior.
- [Claude Code](https://claude.com/claude-code).
- Antigravity CLI (`agy`) instalado desde la página oficial de Antigravity, con sesión iniciada.
- Git (solo para el modo trabajo): `winget install --id Git.Git -e`

## Instalación

```powershell
git clone https://github.com/ErickVelez08/claude-antigravity-delegar
cd claude-antigravity-delegar
.\install.ps1
```

Reinicia Claude Code. Para quitarla: `.\install.ps1 -Desinstalar`.

## Uso

Pídeselo a Claude en lenguaje normal, por ejemplo:

- "Delega a Gemini un resumen de cómo está organizado este proyecto."
- "Que Gemini escriba los tests de `utils.py`; tú revisas el parche."

Claude ejecuta `delegate.ps1` por ti. También puedes usarlo a mano (los nombres de
parámetros en español funcionan como alias):

```powershell
$d = "$env:USERPROFILE\.claude\skills\antigravity\delegate.ps1"
& $d -Proyecto C:\code\app -Tarea "Explica la arquitectura"
& $d -Modo trabajo -Proyecto C:\code\app -Tarea "Corrige el bug de resta en calc.py"
& $d -Limpiar <id>
```

Parámetros: `-Modelo` (ver `agy models`), `-Esfuerzo`, `-TimeoutMin`, `-ArchivoTarea`,
`-Web` (permite solo `read_url` y `search_web`).

Gemini responde en el idioma en que esté escrita la tarea.

Para ver tu cuota de Antigravity: `agy usage`.

## Pruebas

```powershell
.\tests\guard-test.ps1
```

Simula llamadas de herramientas y comprueba que la guardia permita o bloquee cada una.

## Créditos

Inspirado en [itzsebas121/claude-antigravity-skill](https://github.com/itzsebas121/claude-antigravity-skill)
(MIT). Este proyecto es una reescritura independiente con un enfoque más restrictivo.

## Licencia

MIT. Ver [LICENSE](LICENSE).
