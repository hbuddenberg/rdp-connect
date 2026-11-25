# Arquitectura y Diagnóstico: Smart-Sizing y Manejo de Periféricos en rdp-connect

Este documento detalla el diagnóstico, diseño, flujo de decisión y secuencia de ejecución técnica correspondientes a la solución del comportamiento de **Smart-Sizing** en modo single y el fix de tolerancia a fallos en la detección de **Webcam** bajo `set -euo pipefail`.

---

## 1. Resumen Ejecutivo de Causa Raíz

### A. Smart-Sizing en modo single
* **Problema:** Con `SMART_SIZING=1` y `RDP_SIZE=""` (sin tamaño forzado), el escritorio remoto se renderizaba borroso y en tamaño gigante a pantalla completa.
* **Causa interna (FreeRDP 3):** En el código fuente de FreeRDP 3 (`client/SDL/SDL3/sdl_context.cpp:179-187`), si la opción `FreeRDP_SmartSizing` está activa, el cliente **omite deliberadamente la rutina `Update size to <maxWidth>x<maxHeight>`**. 
* **Causa interna (rdp-connect):** El engine aplicaba exclusión mutua (`/smart-sizing` descarta `+dynamic-resolution`), pero no inyectaba ningún flag `/size:`. En consecuencia, FreeRDP caía al valor por defecto de 1024x768 y luego lo estiraba vía OpenGL/SDL a la resolución de pantalla completa (2560x1440 o 1920x1080), produciendo una imagen pixelada y deformada.
* **Solución:** Se implementó `apply_smart_sizing_anchor` en `lib/rdp-common.bash`. En modo `single`, si `/smart-sizing` está activo y no hay un `/size:` previo, el engine calcula la **resolución física nativa** del monitor destino (`round(w * scale) x round(h * scale)`) y prependea `/size:<WxH>` a `MON_FLAGS`. De este modo, la sesión RDP se negocia a la resolución nativa de tu monitor y Smart-Sizing realiza el escalado sobre el canvas completo.

### B. Fallo de ejecución en Ti_Partner
* **Problema:** El perfil `Ti_Partner.env` no lograba iniciar y se cortaba antes de ejecutar FreeRDP.
* **Causa interna:** `Ti_Partner.env` era el único perfil con `WEBCAM_REDIRECT="1"`. En `lib/rdp-common.bash` (`build_webcam_flags`), la autodetección de cámara ejecutaba:
  ```bash
  camera_id=$(lsusb 2>/dev/null | grep -iE "emeet|logitech|microsoft.*camera|webcam|video" | head -1 | awk '{print $6}')
  ```
  Al no haber una cámara conectada con ese criterio, `grep` devolvía código de salida `1`. Con `set -euo pipefail` activo, la sustitución `$()` retornaba código `1` y `set -e` abortaba el script inmediatamente en silencio tras `build_usb_flags`.
* **Solución:** Se agregó `|| true` al final del pipeline en `$()` para que devuelva cadena vacía si no hay coincidencias y continúe con el log de advertencia previsto (`log_event WARN "Webcam redirect requested but no camera detected (omitted)"`).

---

## 2. Diagrama de Flujo: Resolución de Flags y Anclaje de Canvas

```mermaid
flowchart TD
    Start([Inicio conexión RDP]) --> ParseProfile[Parsear perfil .env\nparse_env_safe]
    ParseProfile --> CheckWebcam{WEBCAM_REDIRECT == 1?}
    
    %% Flujo Periféricos (Fix Ti_Partner)
    CheckWebcam -- Sí --> DetectCam["lsusb | grep ... | awk || true\n(Protegido contra pipefail)"]
    DetectCam --> HasCam{¿Cámara encontrada?}
    HasCam -- Sí --> SetWebcamFlag["WEBCAM_FLAGS += (/usb:id:VID:PID)"]
    HasCam -- No --> WarnCam["log WARN 'no camera detected'\n(Engine NO aborta)"]
    CheckWebcam -- No --> PeriDone[Continuar periféricos]
    SetWebcamFlag --> PeriDone
    WarnCam --> PeriDone

    %% Flujo Smart-Sizing
    PeriDone --> CheckSS{¿Smart-Sizing activo?\n_eff_smart_sizing == 1}
    CheckSS -- No --> KeepDynamic[Conserva +dynamic-resolution estándar]
    CheckSS -- Sí --> AddSSFlag["EXTRA_FLAGS += (/smart-sizing)"]
    
    AddSSFlag --> CheckMulti{¿Modo == 'multi'?}
    CheckMulti -- Sí --> DropSSMulti["WARN: Incompatible con multi\nElimina /smart-sizing de EXTRA_FLAGS"]
    CheckMulti -- No --> CheckSingle{¿Modo == 'single'?}

    CheckSingle -- No --> Exclusion
    CheckSingle -- Sí --> RunAnchor["apply_smart_sizing_anchor\n(lib/rdp-common.bash)"]

    %% Detalle de apply_smart_sizing_anchor
    subgraph apply_smart_sizing_anchor
        RunAnchor --> HasSize{¿Ya existe /size:\nen MON_FLAGS?}
        HasSize -- Sí (RDP_SIZE o MONITOR_id) --> AnchorNoop[No-op: respeta el /size explícito]
        HasSize -- No --> QueryCanon[Consultar JSON canónico de monitores]
        QueryCanon --> MatchMon{¿Monitor encontrado?}
        
        MatchMon -- No / JSON vacío --> DegradeSS["Degradación segura:\n1. log WARN\n2. Elimina /smart-sizing\n3. Mantiene +dynamic-resolution"]
        MatchMon -- Sí (por id, desc o .[0]) --> CalcPhys["Calcular resolución física nativa:\nW_nat = round(w * scale)\nH_nat = round(h * scale)"]
        CalcPhys --> PrependSize["MON_FLAGS = (/size:W_nat x H_nat, ...)\nlog INFO canvas anclado"]
    end

    AnchorNoop --> Exclusion
    DegradeSS --> Exclusion
    PrependSize --> Exclusion

    Exclusion{"¿/smart-sizing sigue en EXTRA_FLAGS?"}
    Exclusion -- Sí --> StripDynRes["Elimina +dynamic-resolution de MON_FLAGS\n(Exclusión mutua de FreeRDP)"]
    Exclusion -- No --> KeepDynRes[Conserva +dynamic-resolution]

    StripDynRes --> LaunchRDP["Lanzar FreeRDP con MON_FLAGS y EXTRA_FLAGS"]
    KeepDynRes --> LaunchRDP
    KeepDynamic --> LaunchRDP
```

---

## 3. Diagrama de Secuencia: Ciclo de Vida e Interacción entre Capas

```mermaid
sequenceDiagram
    autonumber
    actor Usuario
    participant Engine as engine/rdp-connect
    participant Lib as lib/rdp-common.bash
    participant Compositor as Compositor (Niri / Hyprland)
    participant FreeRDP as Cliente RDP (sdl-freerdp3)
    participant Server as Windows RDP Server

    Usuario->>Engine: rdp-connect Ti_Partner (o SmartBots-Server-01)
    Engine->>Lib: parse_env_safe(Ti_Partner.env)
    Lib-->>Engine: Variables parseadas (HOST, USER, SMART_SIZING, WEBCAM_REDIRECT...)

    %% Punto crítico 1: Periféricos y Webcam
    rect rgb(30, 45, 60)
        note over Engine,Lib: FIX 1: Detección de Webcam bajo 'set -euo pipefail'
        Engine->>Lib: build_webcam_flags()
        Lib->>Lib: lsusb | grep -iE "emeet|logitech|..." || true
        alt Sin cámara física conectada
            note over Lib: Antes: grep salía con rc=1 -> Engine crasheaba en silencio.<br/>Ahora: retorna string vacío sin error.
            Lib-->>Engine: log WARN "no camera detected", WEBCAM_FLAGS=()
        else Cámara conectada
            Lib-->>Engine: WEBCAM_FLAGS=(/usb:id:VID:PID)
        end
    end

    %% Punto crítico 2: Smart-Sizing y Anclaje de Canvas
    rect rgb(45, 30, 60)
        note over Engine,Lib: FIX 2: Anclaje de resolución para Smart-Sizing
        Engine->>Lib: get_monitors_json()
        Lib->>Compositor: IPC (niri msg --json outputs / hyprctl monitors -j)
        Compositor-->>Lib: Layout canónico [{id:"DP-5", w:2560, h:1440, scale:1.0}, ...]
        Lib-->>Engine: Array canónico de monitores

        Engine->>Lib: apply_smart_sizing_anchor("single", monitors_json, target_id)
        note over Lib: Verifica: modo single + /smart-sizing presente + sin /size:<br/>Calcula resolución nativa del monitor destino (ej: 2560x1440).
        Lib-->>Engine: Prependea "/size:2560x1440" a MON_FLAGS

        Engine->>Engine: Filtro exclusión: quita "+dynamic-resolution" porque hay "/smart-sizing"
    end

    %% Conexión FreeRDP
    Engine->>FreeRDP: exec sdl-freerdp3 /v:HOST /size:2560x1440 /smart-sizing ...
    FreeRDP->>Server: Negociación RDP (DesktopWidth: 2560, DesktopHeight: 1440)
    Server-->>FreeRDP: Framebuffer remoto renderizado nativamente a 2560x1440
    FreeRDP->>Compositor: Abre ventana Wayland y escala el canvas completo mediante SDL/OpenGL
    Compositor-->>Usuario: Escritorio remoto nítido, sin deformación ni barras negras gigantes
```

---

## 4. Archivos Modificados y Cobertura de Pruebas

| Archivo | Tipo de cambio | Propósito |
|---|---|---|
| `lib/rdp-common.bash` | Implementación | Agrega `apply_smart_sizing_anchor` y corrige `build_webcam_flags` con `\|\| true`. |
| `engine/rdp-connect` | Invocación | Invoca `apply_smart_sizing_anchor` tras el filtro multi y antes de la exclusión. |
| `tests/smart-sizing-anchor.bats` | Nuevo (18 tests) | Cobertura para ancla física, escala fraccional, precedencia por ID/descripción y degradación segura. |
| `tests/peripheral-flags.bats` | Test regresión | Asegura que `build_webcam_flags` sin cámara no falle bajo `set -euo pipefail`. |
| `openspec/specs/hidpi-scaling/spec.md` | Especificación | Formaliza el requisito de anclaje de canvas en modo single. |
| `README.md` | Documentación | Explica la característica para los usuarios finales. |
