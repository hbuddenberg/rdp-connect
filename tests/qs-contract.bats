#!/usr/bin/env bats
# tests/qs-contract.bats — Quickshell UI contract (ui/shell.qml) for the
# monitor-layout-menu change, PR2a (S3, S6, S8) + PR3-QS (S9, T5b) + T5c
# (L9 refinement: map inline + unified collapsible system).
#
# There is NO QML test harness in this repo (R7): the QS surface is verified
# by structural greps over ui/shell.qml (READ-ONLY here — this file never
# edits the QML or the engine), plus an engine contract pin over
# engine/rdp-connect, plus a bounded runtime load probe (timeout quickshell
# -p, parent-authorized) when a live check is needed.
#
# Pinned contract:
#   - Disposition map INLINE (S3/S6/S9, T5c/L9-a): the map renders the REAL
#     WM disposition from the canonical logical geometry (x, y, w, h) of
#     root.monitors (bounding box + aspect-preserving fit scale) and lives
#     DIRECTLY in the right-panel layout flow — NOT inside any overlay.
#     The L7 overlay construct (mapOverlay sibling card, 34px collapsed
#     bar, chevron, root.mapExpanded) is REMOVED: the user reported the
#     collapsed bar jutting out misaligned to the LEFT, and decided the
#     screens must always be visible so the RDP disposition is always
#     readable. Inline rendering at layout width removes the anchor math
#     against mainCard entirely.
#   - Map = THE selection control (S9, preserved): each rectangle carries
#     exactly one click handler that toggles its monitor id (the PANTALLAS
#     ACTIVAS chips stay REMOVED), and each rectangle shows its resolution
#     (WxH). The old collapsed-bar summary line survives as the plain
#     heading above the inline map ("PANTALLAS: N · M seleccionadas"),
#     with the empty-monitor-set degrade guard kept.
#   - Unified collapsible system (L9-b): ONE shared CollapsibleSection
#     component pattern — a bordered header row (11px bold muted title +
#     optional muted summary + a chevron that rotates 90° when open) whose
#     MouseArea toggles `expanded`, and a content column whose `visible`
#     binds to `section.expanded`. Every sub-menu section uses it and
#     ships COLLAPSED by default: RESOLUCIONES, DISPOSITIVOS Y
#     REDIRECCIONES, MOTOR RDP (CLIENTE), ARGUMENTOS EXTRA (VOLÁTIL). The
#     PROFILE LIST and the monitor map are NOT collapsible (L9).
#   - Output resolution control (S9 → L10): the RESOLUCIONES collapsible
#     offers ONE session-wide picker of preset WINDOW sizes built from the
#     union of all outputs' REAL backend modes (data contract `modes`,
#     deduped WxH); picking spawns the engine action — `rdp-connect
#     --set-rdp-size <WxH> [perfil]` — via a Quickshell Process (the
#     selected profile names the running window in the normal flow, and
#     is omitted when nothing is selected); rc≠0 surfaces as a visible
#     inline warning. NO current marking (the RDP window size is not
#     tracked). The physical monitor-mode power feature stays CLI-only
#     (--set-monitor-mode): the QML no longer spawns it and the in-place
#     highlight/marking helpers are gone.
#   - Multi-Monitor switch REMOVED (S8, preserved): the literal switch
#     (label "Multi-Monitor" + its Switch) is gone; `optMultimon` survives
#     ONLY as an auto-derived property ((cnt > 1), inside the map's
#     toggle handler, seeded by selectProfile) and still feeds the result
#     JSON (`multimon: root.optMultimon`) and the smart-sizing gating.
#   - Engine contract (S8, preserve — green at HEAD): QS_MULTIMON is assigned
#     in exactly TWO places (the empty init and the result-JSON jq read) and
#     is only ever CONSUMED when non-empty: the QS-path MONITOR_MODE="multi"
#     assignment is guarded by `if [ "${QS_MULTIMON:-}" = "1" ]`. Therefore
#     an absent .multimon in the result JSON cannot force the mode, and off
#     the QS path no override fires at all. Forcing native multi stays
#     CLI-only (--multi-mon → MONITOR_MODE_OVERRIDE=multi; precedence
#     unchanged, pinned by tests/monitor-mode.bats).

load test_helper

QML="${REPO_ROOT}/ui/shell.qml"
ENGINE="${REPO_ROOT}/engine/rdp-connect"

# Slice the disposition-map component block: starts at the component id
# anchor, ends at the trailing marker comment. Both anchors are introduced
# BY the map itself, so the slice is exactly the map component.
_map_block() {
    awk '/id: monitorMap/,/END MONITOR MAP/' "$QML"
}

# Slice the inline map SECTION (L9-a): plain heading + the map, wrapped in
# its marker comments.
_map_section_block() {
    awk '/BEGIN MONITOR MAP SECTION/,/END MONITOR MAP SECTION/' "$QML"
}

# Slice the shared collapsible-section component (L9-b): from its marker
# header to its trailing marker.
_collapsible_component_block() {
    awk '/BEGIN COLLAPSIBLE SECTION COMPONENT/,/END COLLAPSIBLE SECTION COMPONENT/' "$QML"
}

# Slice the RESOLUCIONES / DISPOSITIVOS collapsible instances (L9-b).
_resoluciones_block() {
    awk '/BEGIN RESOLUCIONES SECTION/,/END RESOLUCIONES SECTION/' "$QML"
}

_dispositivos_block() {
    awk '/BEGIN DISPOSITIVOS SECTION/,/END DISPOSITIVOS SECTION/' "$QML"
}

@test "qs_data_and_result_contract_shape_is_intact" {
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    # Canonical data contract: monitors arrive via /tmp/rdp-data-<user>.json.
    grep -qF 'rdp-data-' "$QML" || fail "data file path contract missing"
    grep -qF 'root.monitors = json.monitors' "$QML" || fail "canonical monitors array not consumed into root.monitors"
    # S9: per-output backend modes arrive on the same data contract.
    grep -qF 'root.outputModes = json.modes' "$QML" || fail "modes data contract not consumed into root.outputModes"
    # Result JSON keeps multimon (auto-derived — see the derivation test below).
    grep -qF 'multimon: root.optMultimon' "$QML" || fail "result JSON lost multimon (optMultimon)"
}

@test "qs_multimon_switch_is_removed" {
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    # S8: the manual "Multi-Monitor" switch must be GONE (label + Switch).
    local n_label n_fn
    n_label=$(grep -cF 'Multi-Monitor' "$QML" || true)
    [ "$n_label" = "0" ] || fail "Multi-Monitor switch still present ($n_label matches)"
    # toggleMultimon existed ONLY to serve the removed switch — dead code is
    # removed with it (final consistent state; see test file header).
    n_fn=$(grep -cF 'toggleMultimon' "$QML" || true)
    [ "$n_fn" = "0" ] || fail "toggleMultimon dead code still present ($n_fn matches; its only caller was the removed switch)"
}

@test "qs_opt_multimon_auto_derivation_survives_chip_removal" {
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    # S8: the property itself stays, now auto-derived ONLY from the selection.
    grep -qF 'property bool optMultimon: false' "$QML" || fail "optMultimon property missing"
    # S9: the (cnt > 1) derivation is still present — EXACTLY ONCE — and
    # now lives in the map's toggle handler (the chips were removed; the
    # map is the selection control).
    local n
    n=$(grep -cF 'root.optMultimon = (cnt > 1);' "$QML" || true)
    [ "$n" = "1" ] || fail "optMultimon = (cnt > 1) found $n times (want exactly 1)"
    grep -qF 'root.optMultimon = (cnt > 1);' < <(grep -A8 'function toggleMonitorSelection' "$QML") \
        || fail "(cnt > 1) derivation does not live in the map toggle handler"
    # T10-A (L11): selectProfile seeds the derived value from the RESOLVED
    # live selection count (stale stored tokens dropped) — NOT from the
    # profile's stored multimon/monitor_mode (a profile saved as "multi" with
    # a single real screen must not report multimon).
    grep -qF 'root.optMultimon = (selCount > 1);' "$QML" || fail "resolved-selection optMultimon seed missing"
    if grep -qF 'root.optMultimon = (p.multimon === 1' "$QML"; then
        fail "selectProfile still seeds optMultimon from the profile's stored (possibly stale) multimon"
    fi
    # Smart-sizing gating on the (auto-derived) value is untouched.
    grep -qF 'enabled: !root.optMultimon' "$QML" || fail "smart-sizing gating on optMultimon missing"
}

@test "qs_map_is_inline_no_overlay_remnants" {
    # T5c/L9-a: the overlay construct is gone ENTIRELY — the map lives
    # inline in the layout flow (always visible; renders at layout width).
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    local n
    n=$(grep -cF 'mapOverlay' "$QML" || true)
    [ "$n" = "0" ] || fail "mapOverlay construct still present ($n matches)"
    n=$(grep -cF 'mapExpanded' "$QML" || true)
    [ "$n" = "0" ] || fail "mapExpanded overlay state still present ($n matches)"
    n=$(grep -cF 'BEGIN MONITOR OVERLAY' "$QML" || true)
    [ "$n" = "0" ] || fail "overlay marker still present ($n matches)"
    # The overlay-only anchors/z constructs are gone (no anchor math
    # against mainCard, no floating sibling layer).
    n=$(grep -cF 'anchors.top: mainCard' "$QML" || true)
    [ "$n" = "0" ] || fail "overlay anchor math against mainCard still present ($n matches)"
    n=$(grep -cF 'z: 50' "$QML" || true)
    [ "$n" = "0" ] || fail "overlay z layer still present ($n matches)"
    # The map component itself is a LAYOUT child (Layout.fillWidth) — not
    # an anchored sibling.
    local block
    block="$(_map_block)"
    [ -n "$block" ] || fail "monitor map block not sliceable (id: monitorMap … END MONITOR MAP)"
    grep -qF 'Layout.fillWidth: true' <<< "$block" \
        || fail "map is not a layout-managed child (no Layout.fillWidth on monitorMap)"
}

@test "qs_disposition_map_exists_and_renders_canonical_geometry" {
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    grep -qF 'id: monitorMap' "$QML" || fail "disposition map component missing from ui/shell.qml"
    local block
    block="$(_map_block)"
    [ -n "$block" ] || fail "monitor map block not sliceable (id: monitorMap … END MONITOR MAP)"
    # Placement derives from the CANONICAL logical geometry (the real WM
    # disposition, NOT array order): bounding box in JS + fit scale.
    grep -qF 'minX' <<< "$block" || fail "map has no bounding-box min corner"
    grep -qF 'maxX' <<< "$block" || fail "map has no bounding-box max corner"
    grep -qF 'mo.x' <<< "$block" || fail "map does not read canonical mo.x"
    grep -qF 'mo.y' <<< "$block" || fail "map does not read canonical mo.y"
    grep -qF 'mo.w' <<< "$block" || fail "map does not read canonical mo.w (width)"
    grep -qF 'mo.h' <<< "$block" || fail "map does not read canonical mo.h (height)"
    # Aspect-preserving scale-to-fit (min of the width/height ratios).
    grep -qF 'Math.min(' <<< "$block" || fail "map is not scale-to-fit (expected Math.min of the fit ratios)"
    # Selection state drives the highlight REACTIVELY (binds checkedMonitors).
    grep -qF 'root.checkedMonitors[mo.id]' <<< "$block" || fail "map does not bind to root.checkedMonitors (no live selection highlight)"
}

@test "qs_map_is_the_selection_control_chips_removed" {
    # S9 (supersedes the S8 visual-only aspect for the map): each rectangle
    # exposes EXACTLY ONE click handler bound to its monitor id; the
    # PANTALLAS ACTIVAS chips no longer exist.
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    grep -qF 'id: monitorMap' "$QML" || fail "disposition map component missing from ui/shell.qml"
    local block n
    block="$(_map_block)"
    [ -n "$block" ] || fail "monitor map block not sliceable (id: monitorMap … END MONITOR MAP)"
    # The delegate template is ONE MouseArea — instantiated once per
    # rectangle (Repeater delegate = template for every output).
    n=$(grep -cF 'MouseArea' <<< "$block" || true)
    [ "$n" = "1" ] || fail "map rectangles must expose exactly one MouseArea (delegate template) — found $n"
    # The click toggles THAT monitor's id through the shared handler.
    grep -qF 'root.toggleMonitorSelection' <<< "$block" \
        || fail "rectangle click does not toggle via root.toggleMonitorSelection"
    # The PANTALLAS ACTIVAS chips are REMOVED — neither the header Text nor
    # the chip delegate survives (the phrase may appear in explanatory
    # comments; the RENDERED header binding must not).
    n=$(grep -cF 'text: "PANTALLAS ACTIVAS"' "$QML" || true)
    [ "$n" = "0" ] || fail "PANTALLAS ACTIVAS chips header still rendered ($n matches)"
    n=$(grep -cF 'monChip' "$QML" || true)
    [ "$n" = "0" ] || fail "chip delegate (monChip) still present ($n matches)"
    # The device toggles section STAYS (as a collapsible — L9-b).
    grep -qF 'DISPOSITIVOS Y REDIRECCIONES' "$QML" \
        || fail "device toggles section missing (must stay)"
}

@test "qs_map_rectangles_show_resolution" {
    # S9: each rectangle displays its resolution (WxH).
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    local block
    block="$(_map_block)"
    [ -n "$block" ] || fail "monitor map block not sliceable (id: monitorMap … END MONITOR MAP)"
    # The rectangle delegate renders the resolution text (current backend
    # mode's WxH when known, canonical w×h fallback).
    grep -qF 'root.outputModes[parent.mo.id]' <<< "$block" \
        || fail "rectangle resolution label does not read the backend current mode"
    grep -qF 'parent.mo.w' <<< "$block" || fail "resolution fallback missing the canonical width"
    grep -qF 'ElideRight' <<< "$block" || fail "resolution label is not elided"
    grep -qF 'font.pixelSize: 9' <<< "$block" || fail "resolution label has no small font"
}

@test "qs_map_section_is_inline_heading_with_empty_guard" {
    # T5c/L9-a: the old collapsed-bar summary line is now the PLAIN heading
    # above the inline map; the whole section is NOT collapsible and hides
    # under an empty monitor set (degraded COMPOSITOR=none).
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    local block
    block="$(_map_section_block)"
    [ -n "$block" ] || fail "map section block not sliceable (BEGIN … END MONITOR MAP SECTION)"
    # Plain heading with the summary text (PANTALLAS-style muted header).
    grep -qF 'PANTALLAS: ' <<< "$block" || fail "map heading text missing"
    grep -qF 'seleccionadas' <<< "$block" || fail "selection count missing from the map heading"
    grep -qF 'font.pixelSize: 11' <<< "$block" \
        || fail "map heading is not the 11px muted section-header style"
    # Empty-monitor-set degrade guard kept on the inline section.
    grep -qF 'visible: root.monitors.length > 0' <<< "$block" \
        || fail "map section has no empty-monitor-set guard"
    # NOT collapsible: no shared-pattern instance inside the map section.
    local n_inst
    n_inst=$(grep -cF 'CollapsibleSection {' <<< "$block" || true)
    [ "$n_inst" = "0" ] \
        || fail "map section must NOT be collapsible (L9: screens always visible; found $n_inst instances)"
}

@test "qs_collapsible_pattern_is_one_shared_component" {
    # T5c/L9-b: ONE reusable collapsible-section pattern — every sub-menu
    # uses the same component, same header language, same default.
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    local n block
    # Declared exactly once.
    n=$(grep -cF 'component CollapsibleSection' "$QML" || true)
    [ "$n" = "1" ] || fail "CollapsibleSection component declared $n times (want exactly 1)"
    block="$(_collapsible_component_block)"
    [ -n "$block" ] || fail "collapsible component block not sliceable (BEGIN … END COLLAPSIBLE SECTION COMPONENT)"
    # Collapsed by default (documented in the QML comment above the
    # declaration): the state property defaults to false.
    grep -qF 'property bool expanded: false' <<< "$block" \
        || fail "collapsible sections do not default to collapsed"
    # Header row: 11px bold muted title (same style family as the map
    # heading) + optional muted summary.
    grep -qF 'property string title: ""' <<< "$block" || fail "collapsible header has no title property"
    grep -qF 'property string summary: ""' <<< "$block" || fail "collapsible header has no optional summary property"
    grep -qF 'font.pixelSize: 11' <<< "$block" || fail "collapsible title is not the 11px header style"
    grep -qF 'font.bold: true' <<< "$block" || fail "collapsible title is not bold"
    # Chevron rotates on state (90° when open) — same glyph, rotation only.
    grep -qF 'rotation: section.expanded ? 90 : 0' <<< "$block" \
        || fail "collapsible chevron does not rotate on state"
    # Header MouseArea toggles the state (anchors live INSIDE the header
    # Rectangle — never on a layout-managed item; the pattern places the
    # MouseArea as a child of the header Rectangle).
    grep -qF 'section.expanded = !section.expanded' <<< "$block" \
        || fail "collapsible header press does not toggle the section state"
    # Content column visibility binds to the state.
    grep -qF 'visible: section.expanded' <<< "$block" \
        || fail "collapsible content visibility is not bound to the section state"
    # Exactly the four documented sub-menu sections use the pattern (the
    # declaration line is 'component CollapsibleSection: …' — no brace —
    # so only instances match).
    n=$(grep -cF 'CollapsibleSection {' "$QML" || true)
    [ "$n" = "4" ] || fail "expected 4 collapsible sections, found $n (want RESOLUCIONES, DISPOSITIVOS, MOTOR RDP, ARGUMENTOS EXTRA)"
}

@test "qs_collapsible_sections_resoluciones_and_dispositivos" {
    # T5c/L9-b: the two named sub-menu sections are collapsible instances —
    # RESOLUCIONES (the session-wide size picker + the setModeProc wiring,
    # L10) and DISPOSITIVOS Y REDIRECCIONES (device toggles) — collapsed by
    # default.
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    local block
    block="$(_resoluciones_block)"
    [ -n "$block" ] || fail "RESOLUCIONES section block not sliceable (BEGIN … END RESOLUCIONES SECTION)"
    grep -qF 'title: "RESOLUCIONES"' <<< "$block" || fail "RESOLUCIONES is not a collapsible section"
    # L10: the section is labeled as the RDP-SESSION resolution (the picker
    # sizes the RDP window, not the physical monitor mode).
    grep -qF 'summary: "RESOLUCIÓN DE LA SESIÓN RDP"' <<< "$block" \
        || fail "RESOLUCIONES summary does not label the RDP-session resolution"
    grep -qF 'visible: root.monitors.length > 0' <<< "$block" \
        || fail "RESOLUCIONES has no empty-monitor-set guard"
    # L10: ONE session-wide picker inside the RESOLUCIONES section — no
    # per-output grouping — presets from the union of all outputs' modes.
    grep -qF 'ComboBox' <<< "$block" || fail "size picker (ComboBox) missing from RESOLUCIONES"
    grep -qF 'root.rdpSizePresets' <<< "$block" \
        || fail "picker presets are not built from the union of all outputs' modes"
    if grep -qF 'Repeater' <<< "$block"; then
        fail "per-output grouping must be removed (L10: single session-wide picker)"
    fi
    grep -qF 'root.setRdpSize' <<< "$block" \
        || fail "picker selection does not invoke root.setRdpSize"
    if grep -qF 'currentModeIndexFor' <<< "$block"; then
        fail "monitor-current highlighting logic must be removed from RESOLUCIONES (L10: no current marking)"
    fi
    # DISPOSITIVOS Y REDIRECCIONES — the device toggles, bindings intact.
    block="$(_dispositivos_block)"
    [ -n "$block" ] || fail "DISPOSITIVOS section block not sliceable (BEGIN … END DISPOSITIVOS SECTION)"
    grep -qF 'title: "DISPOSITIVOS Y REDIRECCIONES"' <<< "$block" \
        || fail "DISPOSITIVOS Y REDIRECCIONES is not a collapsible section"
    grep -qF 'GridLayout' <<< "$block" || fail "device toggles grid missing from DISPOSITIVOS"
    grep -qF 'root.optAudio' <<< "$block" || fail "audio toggle binding missing from DISPOSITIVOS"
    grep -qF 'Switch' <<< "$block" || fail "device switches missing from DISPOSITIVOS"
}

@test "qs_mode_picker_spawns_engine_set_rdp_size" {
    # L10: picking a preset sizes the RUNNING RDP session's window via the
    # ONE engine action `rdp-connect --set-rdp-size <WxH> [perfil]`
    # spawned through a Quickshell Process; rc≠0 → visible inline warning.
    # (The picker UI itself is pinned inside RESOLUCIONES above; this test
    # pins the spawn contract, which lives at root level.)
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    # Quickshell.Io Process spawn of the engine action; the spawn argv uses
    # the plain PATH/env-resolved "rdp-connect" name — the SAME engine-path
    # resolution the selector's other Process spawns already use
    # (documented in the QML next to the Process).
    grep -qF '"--set-rdp-size"' "$QML" \
        || fail "no Process spawn of rdp-connect --set-rdp-size"
    grep -qF 'id: setModeProc' "$QML" || fail "setModeProc Process missing"
    # Profile arg: the currently selected profile names the running window
    # in the normal flow; omitted when nothing is selected.
    grep -qF 'property string targetProfile' "$QML" \
        || fail "no perfil target state for the spawn argv"
    grep -qF 'argv.push(targetProfile)' "$QML" \
        || fail "spawn argv does not conditionally append the selected profile"
    # rc≠0 surfaces as a visible inline warning (MSG_MODE_SET_FAILED pair —
    # L10 wording pinned in i18n/es+en; the QML carries the same text).
    grep -qF 'root.modeSetWarning' "$QML" \
        || fail "no visible inline warning state for a failed resize"
    grep -qF 'No se pudo cambiar el tamaño de la ventana RDP.' "$QML" \
        || fail "L10 warning text missing from the QML"
    # The physical monitor-mode action is CLI-only now: the QML never
    # spawns it, and the in-place marking/highlighting helpers are gone
    # (L10 — no current tracking for the RDP window size).
    if grep -qF '"--set-monitor-mode"' "$QML"; then
        fail "QML still spawns --set-monitor-mode (L10: CLI-only power feature)"
    fi
    if grep -qF 'markModeCurrent' "$QML"; then
        fail "markModeCurrent still present (L10: no current marking)"
    fi
    if grep -qF 'currentModeIndexFor' "$QML"; then
        fail "currentModeIndexFor still present (L10: no highlight logic)"
    fi
}

@test "engine_qs_multimon_only_consumed_when_nonempty" {
    # S8 engine contract, UPDATED by T10 (L11): an ABSENT .multimon can still
    # never force a mode, but the QS path no longer maps ANY selection to
    # native multi (SDL /multimon auto-detects ALL monitors — the live bug).
    [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
    # QS_MULTIMON is ASSIGNED in exactly two places: the empty init and the
    # result-JSON read. Everywhere else it is only READ via "${QS_MULTIMON:-}".
    local n_assign
    n_assign=$(grep -c 'QS_MULTIMON=' "$ENGINE" || true)
    [ "$n_assign" = "2" ] || fail "QS_MULTIMON assignment sites changed (found $n_assign, want exactly 2: empty init + result-JSON read)"
    grep -qF 'QS_MULTIMON=""' "$ENGINE" || fail "QS_MULTIMON empty init missing"
    grep -F 'QS_MULTIMON=$(jq' "$ENGINE" | grep -qF '.multimon == true' || fail "QS_MULTIMON is not read from the result JSON .multimon key"
    local qs_block
    qs_block=$(awk '/^if \[ -n "\$\{QS_PROFILE:-\}" \]; then$/,/^fi$/' "$ENGINE")
    [ -n "$qs_block" ] || fail "QS result application block not found"
    # T10-G: 2+ selected screens map to native multi (one window PER selected
    # monitor), limited to the subset by the SDL /monitors: branch. NEVER to
    # span from the QS path: a single wide window cannot be drawn across two
    # outputs under niri (each window belongs to ONE output).
    if grep -qF 'MONITOR_MODE="span"' <<< "$qs_block"; then
        fail "QS path assigns MONITOR_MODE=span (one wide window is clipped to ONE output under niri)"
    fi
    grep -qF 'MONITOR_MODE="multi"' <<< "$qs_block" || fail "2+ selection must map to multi"
    # Selection count decides: 1 -> single, 2+ -> multi; QS_MULTIMON is only a
    # fallback when NO monitor list came back (1 -> multi, 0 -> single). Both
    # fallbacks are GUARDED elifs, so an absent/empty QS_MULTIMON matches
    # neither and cannot force any mode.
    grep -qF 'MONITOR_MODE="single"' <<< "$qs_block" || fail "single branch missing"
    grep -qF 'elif [ "${QS_MULTIMON:-}" = "1" ]' <<< "$qs_block" || fail "guarded QS_MULTIMON=1 fallback missing"
    grep -qF 'elif [ "${QS_MULTIMON:-}" = "0" ]' <<< "$qs_block" || fail "guarded QS_MULTIMON=0 fallback missing"
}

@test "engine_sdl_multi_limits_windows_to_the_selected_monitors" {
    # T10-G (L11): SDL /multimon WITHOUT /monitors: auto-detects ALL monitors
    # (live: 'Update size to 6400x1440'). The SDL multi branch maps the
    # selection to SDL's own ids and passes /monitors:<ids>; it degrades to
    # auto-detect only with a WARN that names the cause.
    [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
    local sdl_block
    sdl_block=$(awk '/T10-G \(L11\): sdl-freerdp3 has its OWN/,/unset _sdl_order _sdl_order_raw _sdl_ids/' "$ENGINE")
    [ -n "$sdl_block" ] || fail "SDL multi branch (T10-G) not found"
    grep -qF 'sdl_monitor_ids_for' <<< "$sdl_block" || fail "SDL branch does not map the selection to SDL ids"
    grep -qF '"/monitors:$_sdl_ids"' <<< "$sdl_block" || fail "SDL branch does not pass /monitors:<ids>"
    grep -qF 'token(s) sin resolver: ${_sdl_order_raw}' <<< "$sdl_block" || fail "unresolved-token WARN missing in the SDL branch"
    grep -qF 'no se pudo mapear la selecci' <<< "$sdl_block" || fail "unmappable-selection WARN missing"
    # the degraded path keeps the plain auto-detect flags
    grep -qF 'MON_FLAGS=("/multimon" "/f" "+dynamic-resolution")' <<< "$sdl_block" || fail "auto-detect fallback lost"
}

@test "engine_qs_persists_stable_desc_tokens_not_port_names" {
    # T10 (L11): output NAMES go stale on re-enumeration; the QS path maps
    # each selected id to its canonical desc (make/model/SERIAL) and persists
    # THAT as MONITOR_ORDER / MONITOR_ID.
    local qs_block
    qs_block=$(awk '/^if \[ -n "\$\{QS_PROFILE:-\}" \]; then$/,/^fi$/' "$ENGINE")
    [ -n "$qs_block" ] || fail "QS result application block not found"
    grep -qF 'get_monitors_json' <<< "$qs_block" || fail "QS path does not consult the canonical model"
    grep -qF '.desc' <<< "$qs_block" || fail "QS path does not map ids to canonical desc"
    grep -qF 'MONITOR_ORDER=$(IFS=,; printf' <<< "$qs_block" || fail "MONITOR_ORDER is not built from the mapped tokens"
    if grep -qF 'MONITOR_ORDER="$QS_MONITORS"' <<< "$qs_block"; then
        fail "raw volatile QS_MONITORS names are still persisted"
    fi
}

@test "engine_unresolved_order_warn_names_the_tokens" {
    # T10-C: the auto-detection fallback WARN names the unresolved token(s)
    # (and keeps the pre-existing 'no se pudo resolver' phrase).
    local n
    n=$(grep -c 'token(s) no resuelto(s): ${_order_raw}' "$ENGINE" || true)
    [ "$n" = "2" ] || fail "span + multi fallback WARNs must both name the unresolved tokens (found $n)"
    grep -F 'token(s) no resuelto(s)' "$ENGINE" | grep -qF 'no se pudo resolver' || fail "WARN lost the existing 'no se pudo resolver' phrase"
}

@test "qml_profile_monitor_tokens_resolve_against_live_monitors" {
    # T10-A (L11): stale stored tokens (DP-2 after a re-enumeration) must be
    # DROPPED, never become phantom selected ids; live monitors load BEFORE
    # the profile; the monitors block no longer marks EVERY monitor selected;
    # heading count + the sent monList derive only from live ids.
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    grep -qF 'function resolveMonitorToken(tok)' "$QML" || fail "token resolver missing"
    grep -qF 'function resolveProfileMonitors(tokens)' "$QML" || fail "profile monitor resolver missing"
    grep -qF 'function liveCheckedIds()' "$QML" || fail "live-id filter missing"
    grep -qF 'root.checkedMonitors = root.resolveProfileMonitors(' "$QML" || fail "default selection does not go through the resolver" 
    grep -qF 'var resolvedSel = root.resolveProfileMonitors(p.monitors);' "$QML" || fail "selectProfile does not resolve the profile tokens"
    # monitors are loaded before the profile is applied
    local load_block pos_mon pos_prof
    load_block=$(awk '/onLoaded: \{/,/catch \(e\)/' "$QML")
    pos_mon=$(grep -n 'root.monitors = json.monitors;' <<< "$load_block" | head -1 | cut -d: -f1)
    pos_prof=$(grep -n 'root.selectProfile(0);' <<< "$load_block" | head -1 | cut -d: -f1)
    [ -n "$pos_mon" ] && [ -n "$pos_prof" ] && [ "$pos_mon" -lt "$pos_prof" ] \
        || fail "live monitors must load BEFORE selectProfile(0)"
    # no more select-everything clobber
    if grep -qF 'm[json.monitors[i].id] = true;' "$QML"; then
        fail "the data-load handler still marks EVERY monitor selected"
    fi
    # heading + monList use live ids only
    grep -qF 'var monList = root.liveCheckedIds();' "$QML" || fail "doConnect does not filter monList by live ids"
    grep -qF 'var sel = root.liveCheckedIds().length;' "$QML" || fail "heading count not filtered by live ids"
    # unresolved tokens are never kept: the resolver returns "" and the
    # map is built only from resolved ids
    grep -qF 'if (id !== "") sel[id] = true;' "$QML" || fail "resolver output not filtered"
}

# ============================================================================
# T11-B1 (monitor-layout-menu S10): engine side of the RESOLUCIONES controls
# ============================================================================
# The selector now carries a per-profile fixed-resolution setting:
#   data file  -> each profile object gains rdp_size / rdp_fit (from the
#                 profile's RDP_SIZE / RDP_FIT keys)
#   result     -> rdp_size ("WxH" or "" = dynamic) and rdp_fit (bands|stretch)
#   engine     -> persists them into the profile file. The values come from
#                 the UI, so they are VALIDATED with the same rules the parser
#                 side uses BEFORE set_profile_key writes anything.

@test "engine_profile_json_for_the_selector_carries_rdp_size_and_rdp_fit" {
  [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
  grep -qF "grep -m1 '^RDP_SIZE='" "$ENGINE" || fail "RDP_SIZE is not read from the profile for the selector"
  grep -qF "grep -m1 '^RDP_FIT='" "$ENGINE" || fail "RDP_FIT is not read from the profile for the selector"
  grep -qF 'rdp_size: $rdp_size, rdp_fit: $rdp_fit' "$ENGINE" \
    || fail "the profile object sent to the QML does not expose rdp_size / rdp_fit"
}

@test "engine_reads_rdp_size_and_rdp_fit_from_the_result_json" {
  grep -qF 'QS_RDP_SIZE=""' "$ENGINE" || fail "QS_RDP_SIZE empty init missing"
  grep -qF 'QS_RDP_FIT=""' "$ENGINE" || fail "QS_RDP_FIT empty init missing"
  grep -F 'QS_RDP_SIZE=$(jq' "$ENGINE" | grep -qF '.rdp_size' || fail "QS_RDP_SIZE is not read from .rdp_size"
  grep -F 'QS_RDP_FIT=$(jq' "$ENGINE" | grep -qF '.rdp_fit' || fail "QS_RDP_FIT is not read from .rdp_fit"
}

@test "engine_persists_rdp_size_and_rdp_fit_only_after_validating_them" {
  local qs_block n_valid n_set_size
  qs_block=$(awk '/^if \[ -n "\$\{QS_PROFILE:-\}" \]; then$/,/^fi$/' "$ENGINE")
  [ -n "$qs_block" ] || fail "QS result application block not found"
  # the size is validated by the lib parser BEFORE it can be written
  grep -qF 'parse_rdp_size "$QS_RDP_SIZE"' <<< "$qs_block" || fail "QS_RDP_SIZE is not validated with parse_rdp_size"
  n_valid=$(grep -nF 'parse_rdp_size "$QS_RDP_SIZE"' <<< "$qs_block" | head -1 | cut -d: -f1)
  n_set_size=$(grep -nF 'set_profile_key "$ENV_FILE" "RDP_SIZE"' <<< "$qs_block" | head -1 | cut -d: -f1)
  [ -n "$n_valid" ] && [ -n "$n_set_size" ] && [ "$n_valid" -lt "$n_set_size" ] \
    || fail "RDP_SIZE must be validated before it is persisted (valid=$n_valid set=$n_set_size)"
  # the fit is restricted to the two known values
  grep -qF 'bands|stretch' <<< "$qs_block" || fail "QS_RDP_FIT is not restricted to bands|stretch"
  grep -qF 'set_profile_key "$ENV_FILE" "RDP_FIT"' <<< "$qs_block" || fail "RDP_FIT is not persisted"
}

@test "engine_clears_rdp_size_when_the_ui_asks_for_dynamic" {
  # An EMPTY rdp_size in the result means "dynamic": the key must be cleared
  # in the profile (otherwise a once-chosen fixed size could never be undone).
  local qs_block
  qs_block=$(awk '/^if \[ -n "\$\{QS_PROFILE:-\}" \]; then$/,/^fi$/' "$ENGINE")
  grep -qF 'set_profile_key "$ENV_FILE" "RDP_SIZE" ""' <<< "$qs_block" \
    || fail "an empty rdp_size does not clear RDP_SIZE in the profile"
}

# ---- behavioral: run the engine's OWN persistence block --------------------
# The block is extracted from engine/rdp-connect (never copied) and sourced
# against a throw-away profile, so the test exercises the real text.

_run_qs_rdp_block() {
  # usage: _run_qs_rdp_block <QS_RDP_SIZE> <QS_RDP_FIT> ; leaves the profile in $PROFILE_FILE
  local size="$1" fit="$2" blk="${BATS_TEST_TMPDIR}/qs-rdp-block.sh"
  PROFILE_FILE="${BATS_TEST_TMPDIR}/profile.env"
  printf 'HOST="h"\nRDP_SIZE="1920x1080"\nRDP_FIT="bands"\nSMART_SIZING="1"\n' > "$PROFILE_FILE"
  awk '/^    if \[ -n "\$\{QS_RDP_FIT:-\}" \]; then$/,/^    fi$/' "$ENGINE" > "$blk"
  [ -s "$blk" ] || { echo "engine QS_RDP block not found"; return 1; }
  run --separate-stderr bash -c 'set -euo pipefail
    source "$1"
    ENV_FILE="$2"; QS_RDP_SIZE="$3"; QS_RDP_FIT="$4"
    RDP_SIZE=""; RDP_FIT=""
    source "$5"
    printf "%s|%s\n" "$RDP_SIZE" "$RDP_FIT"' _ "${LIB_FILE}" "$PROFILE_FILE" "$size" "$fit" "$blk"
}

@test "qs_rdp_block_persists_a_valid_size_and_fit" {
  _run_qs_rdp_block "5760x1080" "stretch"
  [ "$status" -eq 0 ]
  [ "$output" = "5760x1080|stretch" ]
  grep -qx 'RDP_SIZE="5760x1080"' "$PROFILE_FILE"
  grep -qx 'RDP_FIT="stretch"' "$PROFILE_FILE"
  # unrelated keys are left alone
  grep -qx 'SMART_SIZING="1"' "$PROFILE_FILE"
}

@test "qs_rdp_block_clears_the_size_when_the_ui_asks_for_dynamic" {
  _run_qs_rdp_block "" "bands"
  [ "$status" -eq 0 ]
  [ "$output" = "|bands" ]
  grep -qx 'RDP_SIZE=""' "$PROFILE_FILE"
}

@test "qs_rdp_block_normalizes_leading_zeros_to_plain_decimals" {
  _run_qs_rdp_block "01920x01080" "bands"
  [ "$status" -eq 0 ]
  [ "$output" = "1920x1080|bands" ]
  grep -qx 'RDP_SIZE="1920x1080"' "$PROFILE_FILE"
}

@test "qs_rdp_block_refuses_an_injection_attempt_and_writes_nothing" {
  # The size comes from the UI result JSON; a crafted value must never reach
  # the profile file (it would be parsed as extra keys / shell by later runs).
  local evil='1920x1080"
FOO="bar'
  _run_qs_rdp_block "$evil" "bands"
  [ "$status" -eq 0 ]
  # the previous value is kept, nothing extra was appended
  grep -qx 'RDP_SIZE="1920x1080"' "$PROFILE_FILE"
  ! grep -q 'FOO' "$PROFILE_FILE"
  [ "$(grep -c '^RDP_SIZE=' "$PROFILE_FILE")" = "1" ]
  # and the refusal is visible on stderr
  [[ "$stderr" == *"rdp_size inválido"* ]]
}

@test "qs_rdp_block_refuses_garbage_and_oversized_values" {
  local bad
  for bad in "abc" "0x0" "1920x" "99999999999999999999x1" '$(touch /tmp/pwn)' '1920x1080; id'; do
    _run_qs_rdp_block "$bad" "bands"
    [ "$status" -eq 0 ] || { echo "block aborted on [$bad]"; return 1; }
    grep -qx 'RDP_SIZE="1920x1080"' "$PROFILE_FILE" || { echo "profile changed for [$bad]"; return 1; }
  done
}

@test "qs_rdp_block_restricts_the_fit_to_bands_or_stretch" {
  _run_qs_rdp_block "1920x1080" 'evil"; x="'
  [ "$status" -eq 0 ]
  # unknown fit is NOT written; the profile keeps its previous value
  grep -qx 'RDP_FIT="bands"' "$PROFILE_FILE"
  ! grep -q 'evil' "$PROFILE_FILE"
}

@test "qs_rdp_block_does_nothing_when_the_result_carries_no_settings" {
  # An old selector result (no rdp_fit) must leave the profile untouched even
  # if a size were present — an empty fit means "settings absent".
  _run_qs_rdp_block "5760x1080" ""
  [ "$status" -eq 0 ]
  grep -qx 'RDP_SIZE="1920x1080"' "$PROFILE_FILE"
  grep -qx 'RDP_FIT="bands"' "$PROFILE_FILE"
}

# ============================================================================
# T11-B2 (monitor-layout-menu S10): RESOLUCIONES controls in the QML
# ============================================================================
# No QML execution harness exists, so these are STRUCTURAL pins (+ the clean
# quickshell load and the user's real clicks). The behavior behind them — what
# the engine does with rdp_size / rdp_fit — is covered by the behavioral tests
# above (qs_rdp_block_*).

@test "qml_has_the_rdp_resolution_state_with_safe_defaults" {
  [ -f "$QML" ] || fail "ui/shell.qml missing"
  grep -qF 'property string optRdpMode: "dynamic"' "$QML" || fail "optRdpMode (default dynamic) missing"
  grep -qF 'property string optRdpSize: ""' "$QML" || fail "optRdpSize (default empty) missing"
  grep -qF 'property string optRdpFit: "bands"' "$QML" || fail "optRdpFit (default bands) missing"
}

@test "qml_validates_a_typed_resolution_before_it_can_be_sent" {
  # The size can be typed free-hand, so it is validated in the QML too (the
  # engine validates again — defense in depth): WxH, both sides 1..32766.
  grep -qF 'function rdpSizeValid(' "$QML" || fail "rdpSizeValid missing"
  local fn
  fn=$(awk '/function rdpSizeValid\(/,/^    }$/' "$QML")
  grep -qF '32766' <<< "$fn" || fail "rdpSizeValid does not bound the sides to 32766"
  grep -qE '\^\[0-9\]\{1,5\}x\[0-9\]\{1,5\}\$' <<< "$fn" || fail "rdpSizeValid does not anchor a strict WxH regex"
}

@test "qml_selectprofile_seeds_the_rdp_controls_from_the_profile" {
  local fn
  fn=$(awk '/function selectProfile\(/,/^    }$/' "$QML")
  [ -n "$fn" ] || fail "selectProfile not found"
  grep -qF 'p.rdp_size' <<< "$fn" || fail "selectProfile does not read p.rdp_size"
  grep -qF 'p.rdp_fit' <<< "$fn" || fail "selectProfile does not read p.rdp_fit"
  grep -qF 'root.optRdpMode' <<< "$fn" || fail "selectProfile does not seed the mode"
  # an invalid stored size must never seed a fixed mode
  grep -qF 'root.rdpSizeValid(' <<< "$fn" || fail "the stored size is not validated before seeding"
}

@test "qml_result_json_carries_rdp_size_and_rdp_fit" {
  local fn
  fn=$(awk '/function doConnect\(/,/^    }$/' "$QML")
  [ -n "$fn" ] || fail "doConnect not found"
  grep -qF 'rdp_size:' <<< "$fn" || fail "result JSON lacks rdp_size"
  grep -qF 'rdp_fit: root.optRdpFit' <<< "$fn" || fail "result JSON lacks rdp_fit"
  # dynamic (or an invalid typed size) sends the EMPTY string = clear the key
  grep -qF 'root.optRdpMode === "fixed" && root.rdpSizeValid(root.optRdpSize)' <<< "$fn" \
    || fail "rdp_size is not gated on fixed mode + a valid size"
}

@test "qml_resoluciones_exposes_mode_resolution_and_fit_controls" {
  local blk
  blk=$(awk '/BEGIN RESOLUCIONES SECTION/,/END RESOLUCIONES SECTION/' "$QML")
  [ -n "$blk" ] || fail "RESOLUCIONES section not found"
  # mode: dynamic vs fixed (scaled) — a SWITCH (same card + Switch idiom as
  # the device toggles), not a pair of buttons.
  grep -qF 'Switch { checked: root.optRdpMode === "fixed"' <<< "$blk" || fail "fixed-resolution Switch missing"
  grep -qF 'root.optRdpMode = checked ? "fixed" : "dynamic"' <<< "$blk" || fail "mode Switch does not drive optRdpMode"
  # the resolution input only matters in fixed mode
  grep -qF 'visible: root.optRdpMode === "fixed"' <<< "$blk" || fail "resolution/fit controls are not gated on fixed mode"
  grep -qF 'root.optRdpSize' <<< "$blk" || fail "the resolution is not bound to optRdpSize"
  # fit: bands vs stretch
  grep -qF 'Switch { checked: root.optRdpFit === "stretch"' <<< "$blk" || fail "stretch Switch missing"
  grep -qF 'root.optRdpFit = checked ? "stretch" : "bands"' <<< "$blk" || fail "fit Switch does not drive optRdpFit"
  # the user asked for switches, not buttons: no chip delegates for these
  if grep -qE 'rdpModeChip|rdpFitChip' <<< "$blk"; then
    fail "the mode/fit controls must be Switches, not chip buttons"
  fi
}

@test "qml_resoluciones_offers_the_combined_canvas_for_two_or_more_screens" {
  # one-full-monitor: with 2+ selected screens the combined canvas (sum of
  # widths x max height of the SELECTED live monitors) is offered as a preset.
  grep -qF 'function combinedCanvas()' "$QML" || fail "combinedCanvas missing"
  local fn
  fn=$(awk '/function combinedCanvas\(/,/^    }$/' "$QML")
  grep -qF 'root.liveCheckedIds()' <<< "$fn" || fail "the combined canvas is not derived from the SELECTED live monitors"
}
