# screen-layout-menu Capability Spec

> NEW capability from `monitor-layout-menu`. The pre-connection monitor menu
> shows ONLY the active screens with their real spatial layout (S1–S3, S5–S6)
> and guarantees the RDP window(s) land on the selected screen(s) (S4), with a
> niri trailing-workspace step (S7). The Quickshell UI gains a visual-only
> monitor map and loses the manual Multi-Monitor switch (S8); the installer
> deploys the QML. Password path is out of scope: nothing here MAY interpose
> between the password pipe and the `xfreerdp3` argv (engine-security: no
> delta).

## Requirements

### Requirement: Active-monitor listing (S1, S2)

The pre-connect menu MUST list exactly the active monitors from the canonical
model (`get_monitors_json`) on every backend (hypr, niri, kde), each entry
carrying its stable selection token (`id`) and human description (`desc`). The
Quickshell chips and the fallback wofi/walker lines MUST present the SAME set
(S5: this menu slice is first; the rest of the menu improves later).

#### Scenario: Menu mirrors the canonical active set

- GIVEN backend fixtures (hypr, niri, kde synthetic) whose canonical arrays hold only active monitors
- WHEN the menu builds
- THEN exactly one selectable entry per active monitor appears, in canonical order
- AND (@test `precheck-menu.bats::menu_lists_canonical_active_set`)

#### Scenario: Quickshell and fallback present the same set

- GIVEN a canonical active set of N monitors
- WHEN the Quickshell chips and the wofi/walker fallback lines are built
- THEN both surfaces offer exactly the same N entries with the same tokens
- AND (@test `precheck-menu.bats::qs_and_fallback_same_active_set`)

### Requirement: Disposition visualization and map-first selection (S3, S6, S8→S9)

The menu MUST present the REAL spatial disposition as the compositor reports
it, from canonical x/y/w/h — never an invented arrangement. Quickshell:
`ui/shell.qml` MUST draw a monitor map as rectangles scaled from the canonical
geometry delivered via the existing `/tmp/rdp-data-*.json` data contract.
S9 (supersedes the S8 visual-only aspect for the map): each rectangle MUST be
CLICKABLE and toggles that monitor's selection — the map is THE selection
control; the PANTALLAS ACTIVAS chips are REMOVED (device toggles stay). Each
rectangle MUST display its resolution (WxH). The map MUST live in an overlay
panel that stays collapsed on top of the modal and expands when pressed.
Fallback: wofi/walker menu lines MUST be annotated with each monitor's relative
position + coordinates; selecting an annotated map line MUST be a no-op (R4).

#### Scenario: QS map renders canonical geometry with resolution labels

- GIVEN a data JSON with two side-by-side outputs (x=0 and x=1920, logical w/h)
- WHEN the Quickshell map renders
- THEN rectangle placement and sizes derive from canonical x/y/w/h (structurally checkable from the derived geometry), and each rectangle displays its resolution text
- AND (JSON contract + structural checks; live visual verification — no QML test harness exists, R7)

#### Scenario: QS map is the selection control

- GIVEN the monitor map component in `ui/shell.qml`
- WHEN structural checks scan the QML
- THEN each rectangle exposes exactly one click/toggle handler bound to its monitor id; the PANTALLAS ACTIVAS chips no longer exist; selected state highlights the rectangle reactively
- AND (structural grep contract in `tests/qs-contract.bats`)

#### Scenario: QS sub-menus share one collapsible pattern

- GIVEN the modal's sub-menu sections (RESOLUCIONES, DISPOSITIVOS Y
  REDIRECCIONES, MOTOR RDP, ARGUMENTOS EXTRA)
- WHEN structural checks scan the QML
- THEN exactly one collapsible-section component exists; every sub-menu
  section instantiates it (collapsed by default); the map and the profile
  list never do
- AND (structural grep contract in `tests/qs-contract.bats` + live visual verification)

#### Scenario: Fallback lines are annotated and inert

- GIVEN two active monitors at known coordinates
- WHEN the wofi/walker fallback lines are built
- THEN each line carries its relative position + coordinates, and selecting an annotated map line performs no action
- AND (@test `precheck-menu.bats::map_line_selection_is_noop`)

### Requirement: Session resolution control (S9, L10)

The RESOLUCIONES section of the expanded panel MUST offer preset
resolutions that size the RUNNING RDP session's WINDOW — not the physical
monitor mode (L10 correction: with `+dynamic-resolution` the remote desktop
follows the window live). Presets MUST come from the backend's own modes data
(deduped); applying one invokes a dedicated non-interactive action —
`rdp-connect --set-rdp-size <WxH> [perfil]` — which resolves the running
rdp-* session window (optional perfil arg; canonical profile scan with
zero/ambiguous errors), floats it and applies an EXACT resize (NO move);
invalid sizes and ambiguous/absent sessions MUST fail with distinct stderr
errors and exit 1. `--set-monitor-mode` (physical monitor modes) remains
available as a CLI power feature, NOT used by the picker UI. The action
MUST NOT touch the password path.

#### Scenario: Presets come from backend data (deduped)

- GIVEN outputs whose backend modes collapse to duplicate tokens after Hz
  rounding (e.g. 3× 1920x1080@60)
- WHEN the picker presets are built
- THEN tokens are deduped preserving first-occurrence order; no invented entries
- AND (@test `tests/output-mode.bats` dedupe pin)

#### Scenario: Apply resizes the RDP window live

- GIVEN a running session and a picked preset
- WHEN the action runs
- THEN the window floats and is exactly resized to the preset (live-verified:
  1600x900 and 2560x1440 on the user's session, 2026-11-18), position preserved
- AND (argv-capture pins + live E2E on the user's session)

#### Scenario: Errors degrade without crash

- GIVEN a bad WxH / no running session / ambiguous sessions / COMPOSITOR=none
- WHEN the action runs
- THEN each case fails with its distinct stderr message and exit 1; the UI shows the inline i18n warning and the window keeps its previous size
- AND (live-verified error paths + structural pins)

### Requirement: Placement guarantee (S4)

The RDP window(s) MUST ALWAYS land on the selected screen(s). Single: after the
window poll, the engine MUST dispatch the window to the selected output through
the per-backend `dispatch_move_to_output` wrapper (reuse of the
`compositor-aware` PR3 wrapper — argv is NOT re-specified here; niri's monitor
move is `move-window-to-monitor` per the live-verified D8 action names).
Span/expand: the canvas and every dispatch MUST use ONLY the selected subset
(`MONITOR_ORDER`), never the full monitor set. Under `COMPOSITOR=none`:
WARN + no-op, launch proceeds (dispatch-contract parity). Placement dispatch
MUST NOT interpose between the password pipe and the `xfreerdp3` argv.

#### Scenario: Single lands on the selected output

- GIVEN single mode with output `DP-2` selected and argv-capturing compositor mocks
- WHEN the window poll matches the RDP window
- THEN the placement dispatch names `DP-2`
- AND (@test argv-capture in `hyprland-api.bats` / `niri-api.bats`)

#### Scenario: Span uses only the selected subset

- GIVEN three active monitors with a selected subset of two
- WHEN the span canvas and placement run
- THEN geometry and every dispatch reference ONLY the selected subset (`MONITOR_ORDER`)
- AND (@test `span-mode.bats::span_canvas_uses_selected_subset`)

#### Scenario: Placement no-ops with WARN under none

- GIVEN `COMPOSITOR=none`
- WHEN the placement step runs
- THEN it logs WARN, performs no IPC, and the launch path is reached
- AND (@test `compositor-backends.bats::placement_noop_under_none`)

### Requirement: Niri trailing-workspace placement (S7)

Under niri, after the window lands on the selected output, the engine MUST move
it to a FRESH trailing workspace of that output via
`move-window-to-workspace --window-id <id> <max_idx+1>` — LIVE-VERIFIED
2026-11-17 (niri 26.04, `8ed0da4`): this action CREATES a new workspace at the
end of the output (DP-5 idx 1–5 → created idx 6), isolating the RDP window
from the user's working workspaces. The step MUST be wired after the
window-poll in single mode. In span (a single window over a multi-output
canvas), the step MUST apply ONCE, on the canvas's anchor output (min x) —
not per output. Pin with argv-capture tests.

#### Scenario: Fresh trailing workspace created

- GIVEN single mode on niri with the selected output holding workspaces idx 1–5
- WHEN placement completes
- THEN the observed argv is `move-window-to-workspace --window-id <id> 6` (max_idx+1)
- AND (@test `niri-api.bats::trailing_workspace_step_argv`)

#### Scenario: Span applies the step once on the anchor output

- GIVEN a span canvas across multiple outputs anchored at min x
- WHEN the S7 step runs
- THEN exactly one trailing-workspace dispatch fires, naming the anchor output
- AND (@test `niri-api.bats::trailing_workspace_once_on_anchor`)

#### Scenario: LIVE — placement verified on the user's session

- GIVEN the user's live niri session (profile `SmartBots-Server-01`, L5)
- WHEN a real connection runs in single and span modes
- THEN the RDP window opens on the selected output inside a fresh trailing workspace, per the E2E checklist
- AND (LIVE checklist artifact: placement items, niri column)

### Requirement: QS Multi-Monitor switch removal (S8)

The manual "Multi-Monitor" switch MUST be removed from `ui/shell.qml`
(currently `:868-882`); `MONITOR_MODE` MUST derive from the selection via the
existing chip-count derivation (`optMultimon = (cnt > 1)`, `:698`): 1 →
single, 2+ → multi/span. The engine MUST NOT force multi-monitor mode when the
result JSON lacks `.multimon` (QS_MULTIMON absent → no override) — pinned by
an engine contract test. Forcing native multi-monitor remains CLI-only
(`--multi-mon|--multimon` → `MONITOR_MODE_OVERRIDE=multi`); flag precedence
over UI derivation is preserved.

#### Scenario: Switch removed, derivation intact

- GIVEN the modified `ui/shell.qml`
- WHEN structural checks run
- THEN no Multi-Monitor switch exists, and the chip-count derivation `optMultimon = (cnt > 1)` remains
- AND (structural grep contract + JSON data/result contract tests)

#### Scenario: Absent .multimon does not override the mode

- GIVEN a result JSON without `.multimon` and a single-screen selection
- WHEN the engine derives `MONITOR_MODE`
- THEN no multi override is applied (single stays single)
- AND (@test `monitor-mode.bats::absent_multimon_no_override` — engine contract test)

#### Scenario: CLI flag still forces multi (precedence unchanged)

- GIVEN `--multi-mon` on the command line
- WHEN flags are built
- THEN `MONITOR_MODE_OVERRIDE=multi` regardless of the UI selection
- AND (@test `monitor-mode.bats` existing `--multi-mon` expectation stays green)

### Requirement: Installer deploys the Quickshell UI

The installer MUST deploy `ui/shell.qml` → `~/.config/rdp/ui/shell.qml` (mode
644), MUST list it in the manifest, and the smoke path MUST exercise the
deployment (T6 gap: the installer does NOT deploy `ui/shell.qml` today — the
Quickshell selector only works from the repo).

#### Scenario: Deploy plus manifest entry

- GIVEN a fresh install run
- WHEN the installer completes
- THEN `~/.config/rdp/ui/shell.qml` exists with mode 644 and `make verify-manifest` passes with the QML listed
- AND (@test `installer-backends.bats::qml_deployed_and_manifest_listed`)

#### Scenario: Smoke exercises the QML deployment

- GIVEN a throwaway HOME
- WHEN `make smoke` runs the installer and the deployed `rdp-connect --help`
- THEN the installed tree contains `~/.config/rdp/ui/shell.qml` (deployed by the smoke run, not the repo copy)
- AND (manual-verify: smoke artifact lists the deployed QML path)
