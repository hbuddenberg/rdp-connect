#!/usr/bin/env bats
# tests/qs-contract.bats — Quickshell UI contract (ui/shell.qml) for the
# monitor-layout-menu change, PR2a (S3, S6, S8).
#
# There is NO QML test harness in this repo (R7): the QS surface is verified
# by structural greps over ui/shell.qml (READ-ONLY here — this file never
# edits the QML or the engine), plus an engine contract pin over
# engine/rdp-connect.
#
# Pinned contract:
#   - Disposition map (S3/S6/S8): a VISUAL-ONLY monitor map renders the REAL
#     WM disposition from the canonical logical geometry (x, y, w, h) carried
#     by root.monitors (bounding box + aspect-preserving fit scale), and
#     highlights the chips-selected monitors reactively via
#     root.checkedMonitors. It contains NO MouseArea — selection stays on the
#     PANTALLAS ACTIVAS chips.
#   - Multi-Monitor switch REMOVED (S8): the literal switch (label
#     "Multi-Monitor" + its Switch) is gone; `optMultimon` survives ONLY as
#     an auto-derived property ((cnt > 1) in the chips MouseArea, seeded by
#     selectProfile) and still feeds the result JSON
#     (`multimon: root.optMultimon`) and the smart-sizing gating. The
#     toggleMultimon helper became dead code with the switch and is removed.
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

@test "qs_data_and_result_contract_shape_is_intact" {
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    # Canonical data contract: monitors arrive via /tmp/rdp-data-<user>.json.
    grep -qF 'rdp-data-' "$QML" || fail "data file path contract missing"
    grep -qF 'root.monitors = json.monitors' "$QML" || fail "canonical monitors array not consumed into root.monitors"
    # Result JSON keeps multimon (auto-derived — see the chips test below).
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

@test "qs_opt_multimon_auto_derivation_survives_switch_removal" {
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    # S8: the property itself stays, now auto-derived ONLY from the selection.
    grep -qF 'property bool optMultimon: false' "$QML" || fail "optMultimon property missing"
    # Chips MouseArea count derivation (S8: 1 → single, 2+ → multi/span).
    grep -qF 'root.optMultimon = (cnt > 1);' "$QML" || fail "chip-count derivation optMultimon = (cnt > 1) missing"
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
    # Chips selection drives the highlight REACTIVELY (binds checkedMonitors).
    grep -qF 'root.checkedMonitors[mo.id]' <<< "$block" || fail "map does not bind to root.checkedMonitors (no live chip highlight)"
}

@test "qs_disposition_map_is_visual_only_no_click_control" {
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    grep -qF 'id: monitorMap' "$QML" || fail "disposition map component missing from ui/shell.qml"
    local block n
    block="$(_map_block)"
    [ -n "$block" ] || fail "monitor map block not sliceable (id: monitorMap … END MONITOR MAP)"
    # S8: the map exposes NO mouse/click/selection handler at all.
    n=$(grep -cF 'MouseArea' <<< "$block" || true)
    [ "$n" = "0" ] || fail "map must be VISUAL-ONLY (S8): found $n MouseArea inside the map block"
    # The chips MouseArea remains the ONLY selection surface in the section.
    grep -qF 'root.optMultimon = (cnt > 1);' "$QML" || fail "chips MouseArea (the selection surface) missing"
}

@test "qs_disposition_map_degrades_gracefully" {
    [ -f "$QML" ] || fail "ui/shell.qml missing"
    grep -qF 'id: monitorMap' "$QML" || fail "disposition map component missing from ui/shell.qml"
    local block
    block="$(_map_block)"
    [ -n "$block" ] || fail "monitor map block not sliceable (id: monitorMap … END MONITOR MAP)"
    # Empty/invalid geometry renders NOTHING (validity guard, height 0).
    grep -qF 'mapValid' <<< "$block" || fail "map has no validity guard (must render nothing without monitors/coords)"
    grep -qF 'visible: monitorMap.mapValid' <<< "$block" || fail "map is not hidden when the geometry is invalid"
    grep -qF 'Layout.preferredHeight' <<< "$block" || fail "map does not collapse its layout height when invalid"
    # Defensive per-monitor coordinate check — missing/null coords are
    # skipped instead of crashing the UI.
    grep -qF 'typeof mo.x' <<< "$block" || fail "map does not defensively check monitor coordinates"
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
