#!/usr/bin/env bats
# tests/smart-sizing-anchor.bats — single-mode smart-sizing canvas anchor.
#
# Spec provenance: openspec/specs/hidpi-scaling/spec.md
#   ::"Single-mode smart-sizing canvas anchor" (anchor + degrade scenarios).
#
# Bug being fixed: FreeRDP 3 (SDL + X11 clients) skips its "update size to
# monitor" step while SmartSizing is on and the launch carries no /size: —
# the session stays at the client default 1024x768 stretched to the window.
# The anchor gives single-mode smart-sizing a real canvas: the TARGET
# monitor's NATIVE PHYSICAL resolution (logical w/h x scale — multiplication
# only; the /scale division lives only in the hypr adapter,
# niri-api.bats::scale_conversion_only_in_hypr_adapter).
#
# Mock strategy (tests/hidpi.bats pattern): every @test declares local
# info_lines/warn_lines arrays and installs a log_event stub that records
# into them; MON_FLAGS/EXTRA_FLAGS are declared per-test because
# apply_smart_sizing_anchor reads/writes those globals, exactly like the
# engine does. Direct calls (not `run`) so array mutations persist.

load test_helper

# Canonical-model fixtures (LOGICAL px + effective scale), the shape the lib
# adapters emit: [{id,desc,x,y,w,h,scale,ws_ref}].
# Niri fractional-scale panel: 1920x1080 logical @ scale 1.333… -> 2560x1440.
_NIRI_MON='[{"id":"DP-1","desc":"ASUSTek PG279 1234x","x":0,"y":0,"w":1920,"h":1080,"scale":1.3333333333333333,"ws_ref":"1"}]'
# Hypr rounding case: 1925x1083 logical @ scale 1.33 -> 2560x1440.
_HYPR_MON='[{"id":0,"desc":"Analogix LG 1925","x":0,"y":0,"w":1925,"h":1083,"scale":1.33,"ws_ref":2}]'
# Two monitors: Goldstar first (1920x1080 @1), ASUS second (2560x1440 @1).
_TWO_MONS='[{"id":0,"desc":"Goldstar 27GL850 301NTQ","x":0,"y":0,"w":1920,"h":1080,"scale":1,"ws_ref":1},{"id":1,"desc":"ASUSTek PG279 1234x","x":1920,"y":0,"w":2560,"h":1440,"scale":1,"ws_ref":2}]'

setup() {
  unset MON_FLAGS EXTRA_FLAGS
}

# log_event stub: records INFO/WARN lines into the caller's local arrays
# (bash dynamic scoping — hidpi.bats pattern). Returns 0 on every path: a
# stub rc!=0 on an INFO line would fail the @test under bats
# (tests/verbose-mode.bats precedent).
_anchor_stub_log() {
  log_event() {
    local level="$1" msg="$2"
    if [[ "$level" == "INFO" ]]; then
      info_lines+=("$msg")
    elif [[ "$level" == "WARN" ]]; then
      warn_lines+=("$msg")
    fi
  }
}

# ============================================================================
# Anchor rule: single + /smart-sizing + no /size: -> /size prepended
# ============================================================================

@test "anchor: target by id with fractional scale (niri) prepends the native size" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_NIRI_MON" "DP-1" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:2560x1440 +dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "/smart-sizing" ]
  [ "${#info_lines[@]}" = "1" ]
  [[ "${info_lines[0]}" == *"2560x1440"* && "${info_lines[0]}" == *"DP-1"* ]]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "anchor: hypr rounding case (1925x1083 @1.33) yields 2560x1440" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_HYPR_MON" "0" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:2560x1440 +dynamic-resolution" ]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "anchor: prepends keeping the rest of MON_FLAGS in order" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("/f" "+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_NIRI_MON" "DP-1" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:2560x1440 /f +dynamic-resolution" ]
  [ "${#info_lines[@]}" = "1" ]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "anchor: targets by case-insensitive desc substring" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_TWO_MONS" "asus" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:2560x1440 +dynamic-resolution" ]
  [[ "${info_lines[0]}" == *"2560x1440"* && "${info_lines[0]}" == *"1"* ]]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "anchor: exact id wins over a desc-substring match" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("+dynamic-resolution")
  # token "0": monitor 1's desc contains a "0" (substring), but monitor 0's
  # id IS "0" — the id precedence must win (same order as the engine lookup).
  local rc=0
  apply_smart_sizing_anchor single "$_TWO_MONS" "0" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:1920x1080 +dynamic-resolution" ]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "anchor: empty token falls back to the first monitor" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_TWO_MONS" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:1920x1080 +dynamic-resolution" ]
  [[ "${info_lines[0]}" == *"1920x1080"* && "${info_lines[0]}" == *"0"* ]]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "anchor: unknown token falls back to the first monitor" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_TWO_MONS" "dell" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:1920x1080 +dynamic-resolution" ]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "anchor: a /smart-sizing:<WxH> variant also counts as active smart-sizing" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing:1280x800")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_NIRI_MON" "DP-1" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:2560x1440 +dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "/smart-sizing:1280x800" ]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "anchor: null scale counts as 1 (native logical size)" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single \
    '[{"id":"DP-1","desc":"x","x":0,"y":0,"w":1920,"h":1080,"scale":null,"ws_ref":"1"}]' \
    "DP-1" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:1920x1080 +dynamic-resolution" ]
  [ "${#warn_lines[@]}" = "0" ]
}

# ============================================================================
# Existing /size: wins — the anchor never duplicates it
# ============================================================================

@test "existing /size: in MON_FLAGS is untouched (no duplicate, no log)" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("/size:1280x1024" "+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_NIRI_MON" "DP-1" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:1280x1024 +dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "/smart-sizing" ]
  [ "${#info_lines[@]}" = "0" ]
  [ "${#warn_lines[@]}" = "0" ]
}

# ============================================================================
# Mode guard: only single mode is touched
# ============================================================================

@test "mode span: arrays untouched, nothing logged" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("/size:5760x2160" "+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor span "$_TWO_MONS" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/size:5760x2160 +dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "/smart-sizing" ]
  [ "${#info_lines[@]}" = "0" ]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "mode multi: arrays untouched, nothing logged" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("/multimon" "/monitors:0,1" "+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor multi "$_TWO_MONS" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/multimon /monitors:0,1 +dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "/smart-sizing" ]
  [ "${#info_lines[@]}" = "0" ]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "mode none: arrays untouched, nothing logged" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("/f")
  local rc=0
  apply_smart_sizing_anchor none "[]" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "/f" ]
  [ "${EXTRA_FLAGS[*]}" = "/smart-sizing" ]
  [ "${#info_lines[@]}" = "0" ]
  [ "${#warn_lines[@]}" = "0" ]
}

# ============================================================================
# Degrade rule: no usable anchor -> WARN, /smart-sizing stripped, rc 0
# ============================================================================

@test "degrade: canonical [] -> WARN, /smart-sizing stripped, MON_FLAGS unchanged" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("-decorations" "/smart-sizing" "/smart-sizing:1280x800" "+fonts")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "[]" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "+dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "-decorations +fonts" ]
  [ "${#warn_lines[@]}" = "1" ]
  [ "${#info_lines[@]}" = "0" ]
}

@test "degrade: malformed JSON -> WARN, /smart-sizing stripped" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing" "+fonts")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "this-is-not-json" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "+dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "+fonts" ]
  [ "${#warn_lines[@]}" = "1" ]
  [ "${#info_lines[@]}" = "0" ]
}

@test "degrade: monitor without usable geometry -> WARN, /smart-sizing stripped" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("/smart-sizing")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single \
    '[{"id":"DP-1","desc":"x","x":0,"y":0,"w":0,"h":1080,"scale":1,"ws_ref":"1"}]' \
    "DP-1" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "+dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "" ]
  [ "${#warn_lines[@]}" = "1" ]
  [ "${#info_lines[@]}" = "0" ]
}

# ============================================================================
# Preservation: smart-sizing off -> complete no-op
# ============================================================================

@test "preservation: no /smart-sizing in EXTRA_FLAGS -> arrays unchanged, nothing logged" {
  local -a info_lines=() warn_lines=()
  _anchor_stub_log
  EXTRA_FLAGS=("+fonts")
  MON_FLAGS=("+dynamic-resolution")
  local rc=0
  apply_smart_sizing_anchor single "$_NIRI_MON" "DP-1" || rc=$?
  [ "$rc" = "0" ]
  [ "${MON_FLAGS[*]}" = "+dynamic-resolution" ]
  [ "${EXTRA_FLAGS[*]}" = "+fonts" ]
  [ "${#info_lines[@]}" = "0" ]
  [ "${#warn_lines[@]}" = "0" ]
}

# ============================================================================
# Wiring (structural — niri-api.bats t11_* style): the engine calls the
# anchor exactly once, AFTER the multi-mode smart-sizing filter and BEFORE
# the /smart-sizing vs +dynamic-resolution exclusion.
# ============================================================================

@test "wiring: engine anchors smart-sizing after the multi filter, before the exclusion" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  local call='apply_smart_sizing_anchor "${_EFF_MODE:-}" "$(get_monitors_json)" "${_SINGLE_OUTPUT_ID:-}"'
  [ "$(grep -cF "$call" "$engine")" = "1" ] \
    || fail "engine must call apply_smart_sizing_anchor with mode/canonical-json/target-token exactly once"
  local ln_multi ln_call ln_excl
  ln_multi=$(grep -nF 'if [ "${_EFF_MODE:-multi}" = "multi" ]; then' "$engine" | head -1 | cut -d: -f1)
  ln_call=$(grep -nF "$call" "$engine" | head -1 | cut -d: -f1)
  ln_excl=$(grep -nF 'son mutuamente excluyentes' "$engine" | head -1 | cut -d: -f1)
  [ -n "$ln_multi" ] && [ -n "$ln_call" ] && [ -n "$ln_excl" ] \
    || fail "anchor landmarks not found (multi=$ln_multi call=$ln_call excl=$ln_excl)"
  [ "$ln_multi" -lt "$ln_call" ] \
    || fail "anchor call must come after the multi-mode smart-sizing filter ($ln_multi !< $ln_call)"
  [ "$ln_call" -lt "$ln_excl" ] \
    || fail "anchor call must come before the smart-sizing vs +dynamic-resolution exclusion ($ln_call !< $ln_excl)"
}
