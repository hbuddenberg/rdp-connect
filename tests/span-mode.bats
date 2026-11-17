#!/usr/bin/env bats
# tests/span-mode.bats — covers MONITOR_MODE=span / --span: unifying N
# physical monitors into ONE floating xfreerdp3 window sized to their
# combined canvas (the "3 monitores como si fuera uno solo" case).
#
# Unlike single (one remote monitor, fullscreened) and multi (/multimon, one
# window per FreeRDP's own layout), span computes an explicit /size:<W>x<H>
# canvas from hyprctl monitors -j at RUNTIME (width = sum of selected
# monitors' widths, height = MAX of their heights — takes the FULL resolution
# of the tallest selected monitor, e.g. a 1440p center between two 1080p
# monitors gets its full 1440 height; the 1080p monitors then only display
# the top 1080 rows of that shared canvas, since they have no physical pixels
# below that — this is a hard display-hardware limit, not a bug), then floats
# + resizes + moves the window to the selected monitors' origin via the
# CLASSIC hyprctl dispatch forms (setfloating / resizewindowpixel exact /
# movewindowpixel exact — see tests/hyprland-api.bats for why classic, not
# Lua hl.dsp.*, is correct here). noborder/noblur/noshadow were dropped:
# `hyprctl setprop` returned "unknown request" for every property name tried
# live on the target Hyprland build.
#
# Monitor selection reuses the SAME precedence as multi mode (MONITOR_ORDER /
# MONITORS / --monitor-order / --monitors) — no new profile keys.
#
# Coverage:
#   - Structural (engine): --span parsed, span case computes width/height via
#     jq, /size: built from the computed canvas, --help documents it.

load test_helper

@test "engine_parses_span_flag" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  run grep -cF -- '--span' "$engine"
  assert_success
  [ "$output" != "0" ] || fail "--span not handled"
}

@test "engine_computes_span_canvas_from_hyprctl_monitors" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  # Width = sum of selected monitors' LOGICAL widths (auto-detected, not
  # hardcoded). hyprctl reports PHYSICAL width/height, but
  # movewindowpixel/resizewindowpixel/x/y all operate in Hyprland's LOGICAL
  # (scale-adjusted) space — confirmed live: two 1920x1080 monitors at scale
  # 0.75 report logical width 2560, matching a real 2560x1440 @ scale 1.0
  # monitor's x-spacing. That / .scale correction lives ONLY in the lib hypr
  # adapter (_monitors_hypr — compositor-backends::hypr-owns-/scale); the span
  # block consumes the canonical ALREADY-LOGICAL .w/.h fields, so it is this
  # canonical 'add' over .w that the engine must carry. (Retarget, PR3 of
  # compositor-aware: since PR2 the old raw-form grep passed only via the
  # --expand block's coincidental identical literals — its last referent
  # disappeared when PR3 migrated the expand block to compute_expand_canvas.
  # Anchoring on the span block's own canonical forms makes this test
  # actually pin the span block it always claimed to test.)
  run bash -c "grep -vE '^[[:space:]]*#' '$engine' | grep -cF '[.[] | .w] | add'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "span canvas width not computed via canonical jq 'add' over detected monitor widths"
  # Height = max of selected monitors' LOGICAL heights (takes the tallest
  # monitor's full native resolution, e.g. a 1440p center monitor between two
  # 1080p monitors keeps its full 1440 height).
  run bash -c "grep -vE '^[[:space:]]*#' '$engine' | grep -cF '[.[] | .h] | max'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "span canvas height not computed via canonical jq 'max' over detected monitor heights"
}

@test "engine_builds_size_flag_from_span_canvas" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  # _SPAN_W/_SPAN_H (uppercase — renamed so they persist to the background
  # dispatcher subshell for resizewindowpixel; see engine comment).
  run bash -c "grep -vE '^[[:space:]]*#' '$engine' | grep -cF '/size:\${_SPAN_W}x\${_SPAN_H}'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "span mode missing '/size:\${_SPAN_W}x\${_SPAN_H}'"
}

@test "engine_enables_dynamic_resolution_in_span_mode" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  # /size: alone only sets the INITIAL canvas — without +dynamic-resolution,
  # dragging the floating window's edges never renegotiates the RDP
  # resolution (xfreerdp3 /help: "+dynamic-resolution: Enable Send
  # resolution updates when the window is resized"). Sliced to the span)
  # case arm so this doesn't just match single mode's own +dynamic-resolution.
  run bash -c "awk '/^    span\\)/,/^        ;;/' '$engine' | grep -cF '+dynamic-resolution'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "span mode does not enable +dynamic-resolution — window resize won't live-update the RDP canvas"
}

@test "engine_reuses_monitor_order_and_monitors_precedence_in_span_mode" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  # span must consult the SAME MONITOR_ORDER_OVERRIDE/MONITORS_OVERRIDE chain
  # multi mode uses (no new profile keys for monitor selection).
  run bash -c "grep -n 'span)' '$engine'"
  assert_success
  [ -n "$output" ] || fail "no 'span)' case arm found"
  run bash -c "awk '/^    span\\)/,/^        ;;/' '$engine' | grep -cF 'MONITOR_ORDER_OVERRIDE'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "span case does not consult MONITOR_ORDER_OVERRIDE"
}

@test "span_flag_documented_in_help" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  run grep -cF -- '--span' "$engine"
  assert_success
  [ "$output" -ge 2 ] || fail "--span should appear in parsing AND --help (found $output)"
}

@test "parse_env_safe_accepts_MONITOR_MODE_span" {
  local tmp _rc
  tmp="$(mktemp)"
  printf 'MONITOR_MODE=span\n' > "$tmp"
  parse_env_safe "$tmp" profile && _rc=0 || _rc=$?
  rm -f "$tmp"
  [ "$_rc" -eq 0 ] || fail "parse_env_safe rejected MONITOR_MODE=span (rc=$_rc)"
  [ "${MONITOR_MODE:-}" = "span" ] || fail "MONITOR_MODE not assigned to 'span'"
}

@test "engine_re_dispatches_span_geometry_after_a_settle_delay" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  # SETTLE RETRY: xfreerdp3's own post-connect resolution negotiation PISA
  # the initial resizewindowpixel/movewindowpixel dispatch — confirmed live
  # (window visibly shrinks from the /size: canvas to a single-monitor size
  # ~1s after the initial dispatch, then recovers once the delayed re-dispatch
  # below fires and stays stable). Sliced to the span) case arm's background-
  # dispatcher branch so this doesn't match single/multi's own dispatch calls.
  run bash -c "awk '/_EFF_MODE:-multi}\" = \"span\"/,/elif ._EFF_MODE/' '$engine' | grep -cF 'sleep'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "span's background dispatcher has no settle-retry sleep"
  # PR2: exact resize via the dispatch_resize wrapper (byte-identical
  # resizewindowpixel argv — compositor-backends golden test).
  run bash -c "awk '/_EFF_MODE:-multi}\" = \"span\"/,/elif ._EFF_MODE/' '$engine' | grep -cF 'dispatch_resize'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 2 ] || fail "expected dispatch_resize at least twice (initial + settle retry), found $output"
}

@test "span_canvas_uses_selected_subset" {
  # Spec screen-layout-menu ::"Placement guarantee (S4)" scenario "Span
  # uses only the selected subset" (monitor-layout-menu T8, PRESERVE pin —
  # the compositor-aware PR2 migration already filtered; this locks it):
  # the canvas math MUST consume ONLY the resolved selection — _span_json
  # is the canonical array FILTERED by the resolved ids (D3 string match
  # over _span_ids) and every canvas value (W/H/X/Y) plus the S7 anchor
  # derive from that filtered json, never from the full detected set.
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  local span_arm
  span_arm=$(awk '/^    span\)/,/^        ;;/' "$engine")
  [ -n "$span_arm" ] || fail "span case arm not found"
  grep -qF -- '--arg ids "$_span_ids"' <<< "$span_arm" \
    || fail "span subset filter is missing or not keyed on the resolved ids"
  grep -qF 'index($id | tostring) != null' <<< "$span_arm" \
    || fail "span subset filter must be the canonical D3 string match"
  [ "$(grep -cF '"${_span_json:-[]}"' <<< "$span_arm")" -ge 5 ] \
    || fail "canvas W/H/X/Y (+ S7 anchor) must all derive from the filtered subset json"
}

@test "span_s7_anchor_derives_from_subset_min_x" {
  # Spec ::"Niri trailing-workspace placement (S7)" scenario "Span applies
  # the step once on the anchor output" (T8): the span anchor for the S7
  # step is the min-x output (tiebreak min y) of the SELECTED subset — the
  # same anchor semantics as compute_expand_canvas. One window over many
  # outputs → one anchor → the step fires once (see niri-api.bats).
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  local span_arm
  span_arm=$(awk '/^    span\)/,/^        ;;/' "$engine")
  [ -n "$span_arm" ] || fail "span case arm not found"
  grep -qF '_SPAN_ANCHOR_ID=$(printf' <<< "$span_arm" \
    || fail "span mode does not derive the S7 anchor output"
  grep -qF 'sort_by(.x, .y) | .[0].id' <<< "$span_arm" \
    || fail "span S7 anchor must be min x, tiebreak min y, from the subset json"
}
