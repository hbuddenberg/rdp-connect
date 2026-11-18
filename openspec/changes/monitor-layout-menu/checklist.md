# Checklist: monitor-layout-menu — E2E en vivo

> Ejecutado 2026-11-17/18 sobre el motor DESPLEGADO (`make install` + manifest OK),
> sesión niri 26.04 del usuario, perfil de pruebas **SmartBots-Server-01** (L5).

| Ítem | Resultado | Evidencia |
|------|-----------|-----------|
| S1/S2 — backends hypr/niri/kde, solo pantallas activas | ✅ código + tests (kde vía fixtures sintéticas; gate Plasma Wayland diferido como MV — L2) | 335/335 → 348/348 |
| S3/S9 — mapa directo inline, siempre visible | ✅ VERIFICADO VISUALMENTE por el usuario (v3: "se ve bien") | qs-contract pins + check v3 |
| S9 — clic en la caja = selección (chips eliminados) | ✅ estructura pineada; aceptación visual pendiente del comportamiento final en el picker v4 (L10) | qs-contract |
| S9 — resolución por caja | ✅ implementada (label por rectángulo) | qs-contract |
| S9 — submenús con un solo patrón colapsable | ✅ CollapsibleSection único × 4 secciones | qs-contract pins |
| S4 — single: ventana en la pantalla ELEGIDA | ✅ VIVO: `MONITOR_ID=T6LMTF111342` (serial, sobrevive re-enumeración) → "movida al monitor DP-8" | log 2026-11-18 06:39 |
| S7 — niri: workspace FINAL nuevo del output | ✅ VIVO: "movida al workspace final de DP-8 (6)" — workspace fresco, aislado; sesión del usuario vive ahí | log + niri workspaces |
| S4 — span usa solo el subset seleccionado | ✅ pineado (canvas + ancla min-x del subset); E2E span multi-monitor pendiente de demo en vivo | span-mode.bats |
| L10 — picker cambia el tamaño de la VENTANA RDP | ✅ VIVO: 1600x900 → floating [1600,900]; 2560x1440 → [2560,1440]; dynamic-resolution sigue la ventana | ejecución real 2026-11-18 |
| L10 — errores degradan sin crash | ✅ VIVO: sin sesión → "no hay sesión activa..." rc=1 (perfil válido, fallback correcto) | ejecución real |
| Hyprland column | ⏳ pendiente session-toggle (decisión del usuario) | — |
| KDE live gate | ⏳ diferido MV (sin hardware — L2) | — |

Warts conocidos: dedupe de Hz ya implementado (PR L10); el mensaje de fallback S7 dice
"se mantiene en el monitor seleccionado" cuando el monitor ya no existe — imprecisión
cosmética del texto (el comportamiento es correcto).
