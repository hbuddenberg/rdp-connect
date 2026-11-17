#!/usr/bin/env bats
# tests/qs-contract.bats — Quickshell UI contract (ui/shell.qml) for the
# monitor-layout-menu change, PR2a (S3, S6, S8) + PR3-QS (S9, T5b).
#
# There is NO QML test harness in this repo (R7): the QS surface is verified
# by structural greps over ui/shell.qml (READ-ONLY here — this file never
# edits the QML or the engine), plus an engine contract pin over
# engine/rdp-connect.
#
# Pinned contract:
#   - Disposition map (S3/S6, rewritten by S9): the map renders the REAL WM
#     disposition from the canonical logical geometry (x, y, w, h) carried
#     by root.monitors (bounding box + aspect-preserving fit scale), and is
#     now THE SELECTION CONTROL: each rectangle carries exactly one click
#     handler that toggles its monitor id (the PANTALLAS ACTIVAS chips are
#     REMOVED; the device toggles stay), and each rectangle shows its
#     resolution (WxH).
#   - Collapsed overlay (S9): the map lives in a panel anchored OVER the
#     card ("que quede siempre solapado"), collapsed to a one-line summary
#     bar by default (fixed height — it never pushes the modal layout) and
#     expanding on press to show the full map + per-output resolution
#     pickers.
#   - Output resolution control (S9): the expanded panel offers each
#     output's REAL backend modes (engine data contract `modes`), the
#     current mode highlighted; picking spawns ONE backend-agnostic engine
#     command — `rdp-connect --set-monitor-mode <output> <WxH[@Hz]>` — via
#     a Quickshell Process; rc≠0 surfaces as a visible inline warning.
#   - Multi-Monitor switch REMOVED (S8, preserved): the literal switch
#     (label "Multi-Monitor" + its Switch) is gone; `optMultimon` survives
#     ONLY as an auto-derived property ((cnt > 1), now inside the map's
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

# Slice the always-collapsed overlay panel (S9): from its marker-comment
# header to the trailing marker.
_overlay_block() {
    awk '/BEGIN MONITOR OVERLAY/,/END MONITOR OVERLAY/' "$QML"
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
    # selectProfile still seeds the derived value from the profile state.
    grep -qF 'root.optMultimon = (p.multimon === 1' "$QML" || fail "profile-seeded optMultimon derivation missing"
    # Smart-sizing gating on the (auto-derived) value is untouched.
    grep -qF 'enabled: !root.optMultimon' "$QML" || fail "smart-sizing gating on optMultimon missing"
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
    # The device toggles section STAYS (only the chips were removed).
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

@test "qs_overlay_stays_collapsed_and_expands_on_press" {
    # S9: "que quede siempre solapado y se expanda al precionar" — the map
    # lives in an overlay that is ALWAYS present as a compact bar and
    # expands on press; the collapsed state never pushes the modal layout.
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    local block
    block="$(_overlay_block)"
    [ -n "$block" ] || fail "overlay block not sliceable (BEGIN … END MONITOR OVERLAY)"
    # ANCHORED to the card (a sibling of the layout flow) — the collapsed
    # bar cannot push the modal layout.
    grep -qF 'anchors.top: mainCard.top' <<< "$block" \
        || fail "overlay is not anchored to the card top (would push layout)"
    grep -qF 'anchors.right: mainCard.right' <<< "$block" \
        || fail "overlay is not anchored to the card right"
    grep -qF 'z: 50' <<< "$block" || fail "overlay has no explicit z (must float over the panel content)"
    # Collapsed = FIXED height (34px bar); expanded grows to the content.
    grep -qF 'height: root.mapExpanded' <<< "$block" \
        || fail "overlay height is not bound to the expand state"
    grep -qF ': 34' <<< "$block" || fail "collapsed overlay has no fixed bar height (34px)"
    # Pressing the header toggles expand.
    grep -qF 'root.mapExpanded = !root.mapExpanded' <<< "$block" \
        || fail "overlay header press does not toggle the expand state"
    # Collapsed shows the one-line summary "PANTALLAS: N · M seleccionadas".
    grep -qF 'PANTALLAS: ' <<< "$block" || fail "collapsed summary line missing"
    grep -qF 'seleccionadas' <<< "$block" || fail "selection count missing from the collapsed summary"
    # Under an empty monitor set (degraded COMPOSITOR=none) the overlay is
    # hidden — nothing to select, nothing to set.
    grep -qF 'visible: root.monitors.length > 0' <<< "$block" \
        || fail "overlay has no empty-monitor-set guard"
}

@test "qs_mode_picker_invokes_engine_set_monitor_mode" {
    # S9: per-output resolution picker inside the expanded panel — REAL
    # backend modes (data contract `modes`), current highlighted; picking
    # spawns the ONE backend-agnostic engine command via a Quickshell
    # Process; rc≠0 → visible inline warning.
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    local block
    block="$(_overlay_block)"
    [ -n "$block" ] || fail "overlay block not sliceable (BEGIN … END MONITOR OVERLAY)"
    # Picker per output over the backend's own modes (never invented).
    grep -qF 'ComboBox' <<< "$block" || fail "no mode picker (ComboBox) in the expanded panel"
    grep -qF 'root.outputModes[mo.id]' <<< "$block" \
        || fail "mode picker does not read the per-output backend modes"
    grep -qF 'root.currentModeIndexFor' <<< "$block" \
        || fail "mode picker does not highlight the current mode"
    # Picking spawns the engine action.
    grep -qF 'root.setMonitorMode' <<< "$block" \
        || fail "picker selection does not invoke root.setMonitorMode"
    # Quickshell.Io Process spawn of the backend-agnostic engine command;
    # the spawn argv uses the plain PATH/env-resolved "rdp-connect" name —
    # the SAME engine-path resolution the selector's other Process spawns
    # already use (documented in the QML next to the Process).
    grep -qF '"--set-monitor-mode"' "$QML" \
        || fail "no Process spawn of rdp-connect --set-monitor-mode"
    grep -qF 'id: setModeProc' "$QML" || fail "setModeProc Process missing"
    # rc≠0 surfaces as a visible inline warning (MSG_MODE_SET_FAILED pair —
    # presence in es/en pinned in tests/output-mode.bats).
    grep -qF 'root.modeSetWarning' "$QML" \
        || fail "no visible inline warning state for a failed mode set"
    grep -qF 'No se pudo cambiar la resolución' "$QML" \
        || fail "warning text missing from the QML"
    grep -qF 'root.markModeCurrent' "$QML" \
        || fail "picked mode is not marked current in place on success"
}

@test "engine_qs_multimon_only_consumed_when_nonempty" {
    # S8 engine contract — PRESERVE test, green at HEAD.
    [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
    # QS_MULTIMON is ASSIGNED in exactly two places: the empty init and the
    # result-JSON read. Everywhere else it is only READ via "${QS_MULTIMON:-}",
    # so off the QS path no override can ever fire.
    local n_assign
    n_assign=$(grep -c 'QS_MULTIMON=' "$ENGINE" || true)
    [ "$n_assign" = "2" ] || fail "QS_MULTIMON assignment sites changed (found $n_assign, want exactly 2: empty init + result-JSON read)"
    grep -qF 'QS_MULTIMON=""' "$ENGINE" || fail "QS_MULTIMON empty init missing"
    grep -F 'QS_MULTIMON=$(jq' "$ENGINE" | grep -qF '.multimon == true' || fail "QS_MULTIMON is not read from the result JSON .multimon key"
    # The QS-path multi override is guarded: non-empty "1" → multi, "0" →
    # single. An absent .multimon yields 0 (single), and an unconsumed/absent
    # result leaves it empty so NEITHER branch fires — absent .multimon can
    # never force the mode.
    local guard_block n_multi
    guard_block=$(awk '/QS_MULTIMON:-." = "1"/,/^    fi$/' "$ENGINE")
    [ -n "$guard_block" ] || fail "guarded QS_MULTIMON consumption block not found"
    n_multi=$(grep -cF 'MONITOR_MODE="multi"' <<< "$guard_block" || true)
    [ "$n_multi" = "1" ] || fail "QS path must assign MONITOR_MODE=\"multi\" exactly once, inside the QS_MULTIMON=1 guard (found $n_multi)"
    grep -qF 'MONITOR_MODE="single"' <<< "$guard_block" || fail "QS_MULTIMON=0 branch (single) missing"
    grep -qF '= "0"' <<< "$guard_block" || fail "explicit QS_MULTIMON=0 guard missing"
}
