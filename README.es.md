# claude-antigravity-delegate

[English](README.md) | **Español**

Skill para **Claude Code** que le permite delegar trabajo a **Gemini** a través de
**Antigravity CLI (`agy`)**, con Claude como jefe: Claude planifica y elige el modelo,
Gemini ejecuta con permisos mínimos y Claude revisa todo antes de que llegue a tu
proyecto. Cada paso queda registrado para que puedas auditarlo después.

La idea: si tienes plan en Claude y en Antigravity, aprovechar ambos. El trabajo
pesado y de bajo riesgo (crear proyectos, tests, documentación, leer muchos archivos)
lo hace Gemini; las decisiones y la revisión, Claude.

## Cómo se siente

> **Tú:** Quiero crear una pequeña app de tareas en Python.
>
> **Claude:** Esto le va bien a Antigravity: Gemini la escribe en una copia aislada
> y yo reviso cada archivo antes de aplicarlo. ¿Usamos Antigravity o lo hago yo?
>
> **Tú:** Antigravity.
>
> **Claude:** *(planifica la estructura, delega con Hydrogen, revisa el parche, lo
> aplica y ejecuta la app)* Listo. Gemini escribió `todo.py` y `README.md`; los revisé
> y la probé. Cuota de Antigravity: Gemini 97 % (5 h), 76 % (semana).

Claude te ofrece Antigravity cuando empiezas trabajo grande y de bajo riesgo (un
proyecto nuevo, muchos archivos, tests, documentación, refactors grandes, leer un
proyecto enorme), o cuando se lo pides ("usa Antigravity", "delega esto a Gemini").

## Modos

| Modo | Qué puede hacer Gemini | Tu proyecto |
|---|---|---|
| `read` / `consulta` (por defecto) | Leer archivos del proyecto y responder | No se modifica |
| `work` / `trabajo` | Editar una **copia aislada** (git worktree o copia). Si la carpeta no existe, la crea (proyectos nuevos) | No se toca hasta que Claude revisa `changes.patch` y ejecuta `-Apply` |

## Elección automática de modelo

Claude clasifica cada tarea y el script elige el modelo, según la documentación oficial
de Antigravity (Hydrogen: rápido para el día a día y el más económico; Neon: máxima
profundidad de razonamiento, 512K de contexto; la cuota se gasta según el costo de
los tokens):

| Complejidad | Modelo |
|---|---|
| `simple` (búsquedas, resúmenes cortos) | `gemini-4-hydrogen-low` |
| `standard` (estructura base, tests, docs, funciones) | `gemini-4-hydrogen-medium` |
| `deep` (arquitectura, bugs difíciles, migraciones grandes) | `gemini-4-neon-high` |

- Cuota de Gemini bajo 20 %: un nivel de esfuerzo menos.
- Cuota de Gemini bajo 5 %: Claude Sonnet **dentro de Antigravity** (cuota aparte).
- Si tu versión de `agy` no ofrece el modelo, usa el predeterminado de agy.
- Cada elección se muestra y se registra con su motivo. `-Model <id>` la reemplaza.

## Cuota de un vistazo

Después de delegar aparece una línea con la cuota solo cuando es útil: la primera
vez, cada 6 horas, si bajó 10 puntos o más, o si algún límite de Gemini está bajo 25 %.

```
Antigravity quota - Gemini: 5h 97%, week 76% (week resets dom 13 dic 19:25) | Claude/GPT: 5h 100%, week 50%
```

Pregúntale a Claude "¿cuánta cuota de Antigravity me queda?" o ejecuta `delegate.ps1 -Cuota`.

## Auditoría

Todo queda en `%LOCALAPPDATA%\agy-claude` (en Linux/macOS: `~/.local/share/agy-claude`):

- `audit.jsonl`: cada evento con fecha y hora (inicio, fin, aplicado, descartado),
  con modelo, motivo, hash de la tarea, tokens, archivos cambiados y bloqueos.
- `runs\<id>\`: `TASK.md` (instrucciones exactas enviadas), `output.txt` (salida
  original de Gemini), `guard.log` (cada herramienta que usó Gemini, permitida o
  bloqueada), `changes.patch` y `meta.json`.

```powershell
delegate.ps1 -Historial 20
```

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

- Windows con PowerShell 5.1 o superior, o Linux/macOS con PowerShell 7+ (`pwsh`) y `rsync`.
- [Claude Code](https://claude.com/claude-code).
- Antigravity CLI (`agy`) 1.5.22 o superior, instalado desde la página oficial de Antigravity, con sesión iniciada.
- Git (solo para el modo trabajo): `winget install --id Git.Git -e`

## Instalación

```powershell
git clone https://github.com/ErickVelez08/claude-antigravity-delegate
cd claude-antigravity-delegate
.\install.ps1
```

Reinicia Claude Code. Para quitarla: `.\install.ps1 -Desinstalar`.

En Linux/macOS:

```bash
git clone https://github.com/ErickVelez08/claude-antigravity-delegate
cd claude-antigravity-delegate
pwsh -NoProfile -File install.ps1
```

## Uso manual

Claude ejecuta el script por ti, pero también puedes usarlo directamente (los
nombres en español funcionan como alias):

```powershell
$d = "$env:USERPROFILE\.claude\skills\antigravity\delegate.ps1"
& $d -Proyecto C:\code\app -Complexity simple -Tarea "Explica la arquitectura"
& $d -Modo trabajo -Proyecto C:\code\app-nueva -Complexity standard -Tarea "Crea una app Flask hola mundo"
& $d -Aplicar <id>                     # aplica un parche revisado
& $d -Descartar <id> -Reason "enfoque equivocado"
& $d -Historial 20
& $d -Cuota
```

Otros parámetros: `-ArchivoTarea`, `-Modelo`, `-TimeoutMin`, `-Web` (permite solo
`read_url` y `search_web`). Gemini responde en el idioma en que esté escrita la tarea.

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
