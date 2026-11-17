# Checklist: compositor-aware — E2E + gates

> Creado en PR3 (tarea 3.4). Gate D8 ejecutado 2026-11-17 sobre niri 26.04 (8ed0da4) en vivo,
> con ventana scratch desechable (`foot --app-id=d8-scratch`), jamás sobre ventanas del usuario.

## D8 — live gate expand niri (tarea 3.1) — RESULTADOS

| Sonda | Resultado | Evidencia |
|-------|-----------|-----------|
| (a) semántica `move-floating-window -x/-y` | **ABSOLUTA** (no delta): args idénticos ×2 → posición sin cambio; `[1004,58]` → `[100,126]` con `-x 100 -y 100` | probe wid=16 |
| (a-bis) clamping | coordenadas clampean a los límites de la vista del output (y=0 → y=26 por la barra superior) | origin test |
| (b) espacio de coordenadas | **LOCAL al workspace-view del monitor** (`tile_pos_in_workspace_view`), NO global-lógico: `(0,0)` = esquina superior-izquierda del output actual | origin test tras `move-window-to-monitor DP-5` |
| (c) app_id del cliente | **CONFIRMADO en vivo**: `sdl-freerdp3 ... /wm-class:rdp-SmartBots-Server-01` → `app_id == "rdp-SmartBots-Server-01"` en `niri msg --json windows` | ventana viva pid 21133 |
| acción move-to-output | **NO existe** `move-window-to-output` en este build; la acción es `move-window-to-monitor --id <ID> <OUTPUT>` (`--window-id` rechazado para ESTA acción; `move-window-to-workspace` SÍ acepta `--window-id`) | probe + `--help` |
| JSON de ventanas | sin `layout.x/y` globales: `pos_in_scrolling_layout` (tiled) / `tile_pos_in_workspace_view` + `window_size` (floating) | probe |

**Decision wire-or-degraded: WIRE** — las tres sondas verificaron; el canvas multi-monitor debe
convertirse a coordenadas locales del monitor ancla (`local = global - anchor.logical.x/y`).

## E2E — 6 ítems × {niri, hyprland}

| Ítem | niri | hyprland |
|------|------|----------|
| 1. conexión perfil real (`SmartBots-Server-01`) | pendiente (relanzamiento — no invasivo no ejecutado aún) | pendiente |
| 2. canvas por modo | **verificado vivo** — `--expand --monitor-order DP-5`: canvas 2560x1440 @1920,0, ancla DP-5, colocación local (0,26 clamped) | pendiente |
| 3. PREFERRED_WS pin | **verificado por observación** — ventana viva en workspace nombrado `escritorio-remoto` (DP-5) antes y después de las ops | pendiente |
| 4. DPI flags | pendiente | pendiente |
| 5. expand o expand degradado | **VERIFICADO VIVO 2026-11-17** — `--expand SmartBots-Server-01 --monitor-order DP-5` rc=0: tiled→floating 2560x1440 @(0,26), ws conservado; todo el camino nuevo ejercitado (find_window · resolve_order token niri · compute_expand_canvas · move-to-monitor --id · resize · move local) | pendiente |
| 6. cleanup sin huérfanos | pendiente (con item 1) | pendiente |
| none-mode (`/f` @100%) | pendiente | pendiente |

Perfil de pruebas designado por el usuario: **SmartBots-Server-01** (sesión SDL viva al momento
del gate — las pruebas E2E la relanzan; el engine mata el peer para relanzar por diseño).
