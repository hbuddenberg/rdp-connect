# tests/compositor-backends.bats — compositor-aware change, PR slice 1a
#
# Spec: openspec/changes/compositor-aware/specs/compositor-backends/spec.md
# (the @test names below are the spec scenario ids, verbatim, so the spec's
# annotations resolve; the file tasks.md 1.2 calls tests/backends.bats was
# renamed to compositor-backends.bats per the orchestrator's PR1a split).
#
# PR1a slice: lib adapter layer ONLY — detection, canonical monitor model,
# DPI source, dispatch wrappers. The niri argv-capture cases and the
# niri-windows.json fixture are PR2 (moved out of this slice).
#
# Mock strategy (two kinds, by necessity):
#   - DETECTION tests use PATH-shadowed FAKE BINARIES (executable scripts in
#     a temp dir prepended to PATH): detect_compositor probes through
#     `timeout 2 <cli> ...`, and timeout(1) must exec a real file — a bash
#     function mock cannot be exec'd, so the hidpi.bats function-mock
#     pattern is unusable on the probe path.
#   - CANONICAL/DPI/DISPATCH tests call lib fns that invoke the CLIs WITHOUT
#     timeout (post-detection, cache-first), so plain function mocks
#     (hidpi.bats:33 pattern) shadowing hyprctl()/niri() work there.
#
# Fixtures: tests/fixtures/compositor/ — niri-outputs/niri-workspaces frozen
# from a LIVE read-only probe (2026-08-20, niri 26.04 8ed0da4, outputs
# attached: DP-3/DP-8/DP-7 — twin Dell U2417Hs disambiguated ONLY by serial,
# top-level scale:null on every output, per-output is_active:true confirmed;
# the 2026-08-19 19:23 zero-output anomaly was re-checked: transient — 3
# outputs answered now). Two documented deviations from the raw probe, both
# required by spec scenarios: DP-3 logical.scale 1.0→2.0
# (niri_logical_scale_not_configured needs logical.scale:2 vs scale:null),
# and one synthetic unmapped workspace (output:null — the 19:23 anomaly
# shape) appended to workspaces. hypr fixtures mirror the same physical desk
# in hyprctl monitors -j shape (id0 3840x2160@2 → canonical 1920x1080).

load test_helper

setup() {
  # Scrub compositor state + session hints: this file runs on a live niri
  # host where NIRI_SOCKET/XDG_CURRENT_DESKTOP are exported — detection MUST
  # be tested against controlled hints only.
  unset COMPOSITOR _PROBE_JSON_HYPR _PROBE_JSON_NIRI _PROBE_TEXT_KDE _CANON_MONITORS _WIN_TOKEN
  unset NIRI_SOCKET HYPRLAND_INSTANCE_SIGNATURE XDG_CURRENT_DESKTOP
  unset KDE_FULL_SESSION KDE_SESSION_VERSION
}

# ---------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------

# _setup_fakebin — create the fake-binary dir and prepend it to PATH.
_setup_fakebin() {
  FAKEBIN="${BATS_TEST_TMPDIR}/fakebin"
  mkdir -p "${FAKEBIN}"
  export PATH="${FAKEBIN}:${PATH}"
}

# _fake_cli <name> <payload> <rc> — write a fake CLI that prints <payload>
# to stdout and exits <rc>. Payload is embedded with %q quoting, so
# multi-line JSON is safe.
_fake_cli() {
  printf '#!/usr/bin/env bash\nprintf %%s %q\nexit %s\n' "$2" "$3" > "${FAKEBIN}/$1"
  chmod +x "${FAKEBIN}/$1"
}

_hypr_monitors_json() { cat "${TESTS_DIR}/fixtures/compositor/hypr-monitors.json"; }
_niri_outputs_json()  { cat "${TESTS_DIR}/fixtures/compositor/niri-outputs.json"; }
_niri_workspaces_json() { cat "${TESTS_DIR}/fixtures/compositor/niri-workspaces.json"; }
_hypr_clients_json()  { cat "${TESTS_DIR}/fixtures/compositor/hypr-clients.json"; }

# monitor-layout-menu PR1: frozen synthetic kscreen-doctor -o text (verified
# against libkscreen doctor.cpp; DP-1 enabled 2560x1440@(0,0) scale 1 ·
# DP-2 enabled 1920x1200@1.25 -> logical Geometry 2560,0 1536x960 · eDP-1
# DISABLED and must be excluded). ANSI-escaped variant for the strip test
# lives in kde-api.bats (escapes wrap enabled/disabled/connected only).
_kde_doctor_text()    { cat "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor.txt"; }

# ============================================================================
# Detection (spec: compositor-backends::detection — 4 scenarios)
# ============================================================================

@test "detect_niri_via_json_probe" {
  _setup_fakebin
  _fake_cli niri "$(_niri_outputs_json)" 0
  _fake_cli hyprctl 'HYPRLAND_INSTANCE_SIGNATURE not set! (is hyprland running?)' 1
  detect_compositor
  [ "$COMPOSITOR" = "niri" ]
  [ -n "${_PROBE_JSON_NIRI:-}" ]
}

@test "detect_hypr_via_json_probe" {
  _setup_fakebin
  _fake_cli hyprctl "$(_hypr_monitors_json)" 0
  _fake_cli niri 'error connecting to the niri socket' 1
  detect_compositor
  [ "$COMPOSITOR" = "hypr" ]
  # jq -e . normalizes (pretty-prints) its input, so compare canonicalized
  # forms — the cache must carry the probe's JSON, not the raw file bytes.
  [ "$(printf '%s' "${_PROBE_JSON_HYPR:-}" | jq -c .)" = "$(_hypr_monitors_json | jq -c .)" ]
}

@test "detect_none_when_no_valid_json" {
  _setup_fakebin
  _fake_cli hyprctl 'HYPRLAND_INSTANCE_SIGNATURE not set! (is hyprland running?)' 1
  _fake_cli niri 'error connecting to the niri socket' 1
  export MSG_COMPOSITOR_NONE="TEST-MSG-NONE"
  local warn_log="${BATS_TEST_TMPDIR}/warn.log"
  : > "${warn_log}"
  export _WARN_LOG="${warn_log}"
  # Child bash under set -euo pipefail: proves "no jq parse crash, engine
  # continues" (spec scenario wording) — a plain-text rc=1 answer from both
  # CLIs must land in COMPOSITOR=none with EXACTLY one WARN.
  run bash -c 'set -euo pipefail
    source "$1"
    log_event() { printf "%s\t%s\n" "$1" "$2" >> "${_WARN_LOG}"; }
    detect_compositor
    printf "COMPOSITOR=%s" "$COMPOSITOR"' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "COMPOSITOR=none" ]
  [ "$(grep -c . "${warn_log}")" = "1" ]
  grep -q "$(printf 'WARN\tTEST-MSG-NONE')" "${warn_log}"
}

@test "env_hint_does_not_decide" {
  _setup_fakebin
  export XDG_CURRENT_DESKTOP="niri" NIRI_SOCKET="/run/user/1000/niri.wayland-1.fake.sock"
  # Hint points at niri, but the niri CLI answers rc=0 GARBAGE (worse than
  # rc=1: a lying CLI) and hyprctl answers valid monitors JSON.
  _fake_cli niri 'totally-not-json' 0
  _fake_cli hyprctl "$(_hypr_monitors_json)" 0
  run bash -c 'set -euo pipefail
    source "$1"
    detect_compositor
    printf "COMPOSITOR=%s" "$COMPOSITOR"' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "COMPOSITOR=hypr" ]
}

@test "detect_kde_via_text_probe" {
  # Spec scenario "KDE Plasma Wayland session detected via text probe":
  # hints order kde first; the PATH-shadowed kscreen-doctor answers the
  # frozen doctor TEXT with rc=0. kscreen-doctor -o is human text, NOT JSON
  # (monitor-layout-menu T3), so the validity probe is rc + a text-shape
  # marker — never a jq -e . pipe.
  _setup_fakebin
  export KDE_FULL_SESSION="1" KDE_SESSION_VERSION="6"
  _fake_cli kscreen-doctor "$(_kde_doctor_text)" 0
  _fake_cli hyprctl 'HYPRLAND_INSTANCE_SIGNATURE not set! (is hyprland running?)' 1
  _fake_cli niri 'error connecting to the niri socket' 1
  detect_compositor
  [ "$COMPOSITOR" = "kde" ]
  # The winning probe's TEXT is cached for _monitors_kde (≤1 doctor IPC/run).
  [[ "${_PROBE_TEXT_KDE:-}" == *'Output: '* ]]
}

@test "detect_kde_candidate_order_respects_hints" {
  # All three probes answer validly: with NO kde hints the default tail
  # order (hypr, niri, kde) decides — hypr wins. Adding a KDE hint may only
  # RE-ORDER (kde jumps the queue) — kde's own valid probe then decides.
  _setup_fakebin
  _fake_cli kscreen-doctor "$(_kde_doctor_text)" 0
  _fake_cli hyprctl "$(_hypr_monitors_json)" 0
  _fake_cli niri 'error connecting to the niri socket' 1
  detect_compositor
  [ "$COMPOSITOR" = "hypr" ]
  export KDE_FULL_SESSION="1"
  detect_compositor
  [ "$COMPOSITOR" = "kde" ]
}

@test "kde_hint_does_not_decide" {
  # Spec scenario "Hint never decides alone": XDG_CURRENT_DESKTOP names KDE
  # (kde ordered first) but kscreen-doctor SPYs then answers rc=1 plain
  # text (wrong session). The hint may ORDER kde into the candidate set —
  # the probe must fire (spy log non-empty) — yet the DECISION follows the
  # probes: hypr's valid JSON wins.
  _setup_fakebin
  export XDG_CURRENT_DESKTOP="KDE"
  local spy="${BATS_TEST_TMPDIR}/kscreen.spy"
  : > "$spy"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 1\n' "$spy" \
    > "${FAKEBIN}/kscreen-doctor"
  chmod +x "${FAKEBIN}/kscreen-doctor"
  _fake_cli hyprctl "$(_hypr_monitors_json)" 0
  _fake_cli niri 'error connecting to the niri socket' 1
  run bash -c 'set -euo pipefail
    source "$1"
    detect_compositor
    printf "COMPOSITOR=%s" "$COMPOSITOR"' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "COMPOSITOR=hypr" ]
  [ -s "$spy" ] || fail "kde hint never even ordered kscreen-doctor into the candidate set"
}

@test "kde_probe_failure_no_crash" {
  # Spec scenario "Wrong-session probe failure does not crash strict mode":
  # KDE hints present, kscreen-doctor answers rc=1 plain text (the NORMAL
  # foreign-session state) under set -euo pipefail. The failed probe must
  # neither abort detection nor suppress the remaining candidates; the
  # result follows the probes (none) with EXACTLY one WARN.
  _setup_fakebin
  local spy="${BATS_TEST_TMPDIR}/kscreen.spy"
  : > "$spy"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 1\n' "$spy" \
    > "${FAKEBIN}/kscreen-doctor"
  chmod +x "${FAKEBIN}/kscreen-doctor"
  _fake_cli hyprctl 'HYPRLAND_INSTANCE_SIGNATURE not set! (is hyprland running?)' 1
  _fake_cli niri 'error connecting to the niri socket' 1
  export KDE_FULL_SESSION="1" KDE_SESSION_VERSION="6"
  export MSG_COMPOSITOR_NONE="TEST-MSG-NONE"
  local warn_log="${BATS_TEST_TMPDIR}/warn.log"
  : > "${warn_log}"
  export _WARN_LOG="${warn_log}"
  run bash -c 'set -euo pipefail
    source "$1"
    log_event() { printf "%s\t%s\n" "$1" "$2" >> "${_WARN_LOG}"; }
    detect_compositor
    printf "COMPOSITOR=%s" "$COMPOSITOR"' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "COMPOSITOR=none" ]
  [ "$(grep -c . "${warn_log}")" = "1" ]
  grep -q "$(printf 'WARN\tTEST-MSG-NONE')" "${warn_log}"
  [ -s "$spy" ] || fail "kscreen-doctor was never probed (kde not in the candidate set)"
}

@test "wrong_compositor_cli_warn_degrade_no_abort" {
  # Both directions, set -euo pipefail on (tasks 1.2). A wrong-compositor
  # plain-text rc=1 answer is the NORMAL state of the other CLI and must
  # never abort detection; the winner is decided on JSON evidence only.
  _setup_fakebin
  _fake_cli hyprctl "$(_hypr_monitors_json)" 0
  _fake_cli niri 'error connecting to the niri socket' 1
  run bash -c 'set -euo pipefail
    source "$1"
    detect_compositor
    printf "%s" "$COMPOSITOR"' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "hypr" ]
  _fake_cli niri "$(_niri_outputs_json)" 0
  _fake_cli hyprctl 'HYPRLAND_INSTANCE_SIGNATURE not set! (is hyprland running?)' 1
  run bash -c 'set -euo pipefail
    source "$1"
    detect_compositor
    printf "%s" "$COMPOSITOR"' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "niri" ]
}

# ============================================================================
# Canonical monitor model (spec: compositor-backends::canonical-model +
# ::niri-contract) — function mocks only; adapters call the CLIs without
# timeout, cache-first.
# ============================================================================

@test "hypr_fixture_to_canonical_logical" {
  COMPOSITOR=hypr
  hyprctl() { _hypr_monitors_json; }
  local canon w
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "3" ]
  # Physical→logical applied ONCE, inside the adapter: 3840x2160@2 → 1920x1080.
  [ "$(printf '%s' "$canon" | jq -r '.[0].w')" = "1920" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].h')" = "1080" ]
  [ "$(printf '%s' "$canon" | jq '.[0].scale == 2')" = "true" ]
  # id/desc/x/y/ws_ref semantics: detection-order id, description verbatim,
  # x/y passthrough (hypr already reports logical origins), activeWorkspace.id.
  [ "$(printf '%s' "$canon" | jq -r '.[0].id')" = "0" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].desc')" = "Dell Inc. DELL U2417H XVNNT6BTAPBL" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].x')" = "0" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].y')" = "0" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].ws_ref')" = "6" ]
  # sort_by(.x) verbatim: canonical order is 0 (x=0), 1 (x=1920), 2 (x=4480);
  # the unscaled monitors (scale 1) keep their physical == logical size.
  [ "$(printf '%s' "$canon" | jq -r '[.[].id] | @csv')" = "0,1,2" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].w')" = "2560" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].h')" = "1440" ]
  [ "$(printf '%s' "$canon" | jq '.[1].scale == 1')" = "true" ]
}

@test "niri_fixture_to_canonical" {
  COMPOSITOR=niri
  niri() {
    case "$3" in
      outputs)     _niri_outputs_json ;;
      workspaces)  _niri_workspaces_json ;;
    esac
  }
  local canon
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "3" ]
  # id = output NAME; logical.* passes through UNCONVERTED; x-order 0,1920,4480.
  [ "$(printf '%s' "$canon" | jq -r '[.[].id] | @csv')" = '"DP-3","DP-8","DP-7"' ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].w')" = "1920" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].h')" = "1080" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].w')" = "2560" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].h')" = "1440" ]
  # x-then-y tiebreak (same x, different y → y decides) — inline triangulation
  # so the fixture's distinct-x case doesn't leave the second sort key untested.
  local tie='{"B":{"logical":{"x":0,"y":720}},"A":{"logical":{"x":0,"y":0}}}'
  [ "$(printf '%s' "$tie" | jq -c '[to_entries | sort_by(.value.logical.x, .value.logical.y) | .[].key]')" = '["A","B"]' ]
}

@test "niri_ws_ref_from_workspaces" {
  COMPOSITOR=niri
  niri() {
    case "$3" in
      outputs)     _niri_outputs_json ;;
      workspaces)  _niri_workspaces_json ;;
    esac
  }
  local canon
  canon=$(get_monitors_json)
  # Per-output ACTIVE workspace name (is_active on real outputs — live-probed):
  # DP-3 → silencio, DP-8 → musica (also is_focused), DP-7 → mensajeria.
  [ "$(printf '%s' "$canon" | jq -r '.[0].ws_ref')" = "silencio" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].ws_ref')" = "musica" ]
  [ "$(printf '%s' "$canon" | jq -r '.[2].ws_ref')" = "mensajeria" ]
  # Null tolerance (live 19:23 finding): an output whose workspaces are all
  # inactive reports ws_ref=null (engine degrades to PREFERRED_WS passthrough),
  # and the unmapped named workspace (output:null) is never selected.
  local stripped
  stripped=$(jq '[.[] | (if .output == "DP-3" then .is_active = false else . end)]' \
    "${TESTS_DIR}/fixtures/compositor/niri-workspaces.json")
  niri() {
    case "$3" in
      outputs)     _niri_outputs_json ;;
      workspaces)  printf '%s' "$stripped" ;;
    esac
  }
  _CANON_MONITORS=""
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq -r '.[0].ws_ref')" = "null" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].ws_ref')" = "musica" ]
}

@test "niri_logical_scale_not_configured" {
  COMPOSITOR=niri
  niri() {
    case "$3" in
      outputs)     _niri_outputs_json ;;
      workspaces)  _niri_workspaces_json ;;
    esac
  }
  # Fixture carries top-level scale:null on every output; canonical scale MUST
  # come from logical.scale (effective) — DP-3 has logical.scale=2 → scale=2.
  local canon
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '.[0].scale == 2')" = "true" ]
  [ "$(printf '%s' "$canon" | jq '.[1].scale == 1')" = "true" ]
}

@test "niri_serial_disambiguation" {
  COMPOSITOR=niri
  niri() {
    case "$3" in
      outputs)     _niri_outputs_json ;;
      workspaces)  _niri_workspaces_json ;;
    esac
  }
  # Twin Dell U2417Hs (live hardware) differ ONLY by serial — desc MUST be
  # "make model serial" so the two Dells are distinct tokens.
  local canon dells
  canon=$(get_monitors_json)
  dells=$(printf '%s' "$canon" | jq -r '[.[].desc | select(contains("DELL U2417H"))] | length')
  [ "$dells" = "2" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].desc')" = "Dell Inc. DELL U2417H XVNNT6BTAPBL" ]
  [ "$(printf '%s' "$canon" | jq -r '.[2].desc')" = "Dell Inc. DELL U2417H J75VK884B7ZL" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].desc')" != "$(printf '%s' "$canon" | jq -r '.[2].desc')" ]
}

@test "detect_caches_winning_probe_json" {
  _setup_fakebin
  _fake_cli hyprctl "$(_hypr_monitors_json)" 0
  _fake_cli niri 'error connecting to the niri socket' 1
  detect_compositor
  [ "$COMPOSITOR" = "hypr" ]
  # Flip the fake's answer AFTER detection: canonical must come from the
  # probe cache, proving ≤1 monitor IPC per run (D4).
  _fake_cli hyprctl '[]' 0
  local canon
  canon=$(COMPOSITOR=hypr get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "3" ]
}

@test "kde_fixture_to_canonical_enabled_only" {
  # Spec scenario "Synthetic fixture parses enabled-only to canonical" over
  # the FROZEN doctor text: exactly the enabled outputs (DP-1 + DP-2);
  # disabled eDP-1 excluded although doctor reports its geometry. DP-2's
  # x/y/w/h are the Geometry values VERBATIM (2560,0 1536x960 — already
  # LOGICAL post-scale 1.25; never recomputed from the 1920x1200 mode) and
  # scale passes through as-is. ws_ref=null everywhere (kscreen-doctor
  # cannot report workspaces -> PREFERRED_WS passthrough), desc always
  # non-empty (menu filters (.desc // "") != ""), order = logical x.
  COMPOSITOR=kde
  _PROBE_TEXT_KDE="$(_kde_doctor_text)"
  local canon
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "2" ]
  [ "$(printf '%s' "$canon" | jq -r '[.[].id] | @csv')" = '"DP-1","DP-2"' ]
  [ "$(printf '%s' "$canon" | jq '[.[].id] | index("eDP-1")')" = "null" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].w')" = "2560" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].h')" = "1440" ]
  [ "$(printf '%s' "$canon" | jq '.[0].scale == 1')" = "true" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].x')" = "2560" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].y')" = "0" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].w')" = "1536" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].h')" = "960" ]
  [ "$(printf '%s' "$canon" | jq '.[1].scale == 1.25')" = "true" ]
  [ "$(printf '%s' "$canon" | jq '[.[].ws_ref] | all(. == null)')" = "true" ]
  [ "$(printf '%s' "$canon" | jq '[.[].desc] | all(length > 0)')" = "true" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].id')" = "DP-1" ]
}

@test "kde_unparsable_scale_degrades" {
  # Spec scenario "Unparsable scale degrades instead of aborting": one
  # output's Scale line is garbage; under set -euo pipefail the adapter
  # logs EXACTLY one WARN, keeps that output at scale 1 (100% — the
  # compute_dpi_flags precedent), and leaves the sibling untouched.
  local bad="${BATS_TEST_TMPDIR}/kde-doctor-bad-scale.txt"
  sed 's/Scale: 1.25/Scale: garbage/' \
    "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor.txt" > "$bad"
  local warn_log="${BATS_TEST_TMPDIR}/warn.log"
  : > "${warn_log}"
  export _WARN_LOG="${warn_log}"
  run bash -c 'set -euo pipefail
    source "$1"
    log_event() { printf "%s\t%s\n" "$1" "$2" >> "${_WARN_LOG}"; }
    COMPOSITOR=kde
    _PROBE_TEXT_KDE=$(cat "$2")
    printf "%s" "$(get_monitors_json)"' _ "${LIB_FILE}" "$bad"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq '. | length')" = "2" ]
  [ "$(printf '%s' "$output" | jq '.[1].scale == 1')" = "true" ]
  [ "$(printf '%s' "$output" | jq '.[0].scale == 1')" = "true" ]
  [ "$(printf '%s' "$output" | jq -r '.[1].w')" = "1536" ]
  [ "$(grep -c 'unparsable monitor scale' "${warn_log}")" = "1" ]
}

@test "hypr_disabled_monitor_excluded" {
  # Spec scenario "Disabled hypr monitor excluded": the raw hypr
  # `disabled:true` marker excludes the entry; the frozen fixture (no
  # disabled field anywhere) keeps the established canonical output
  # byte-identical — the filter is defensive, not behavioral (no change).
  COMPOSITOR=hypr
  hyprctl() { _hypr_monitors_json; }
  local canon
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "3" ]
  [ "$(printf '%s' "$canon" | jq -r '[.[].id] | @csv')" = "0,1,2" ]
  local disabled
  disabled=$(jq '[.[] | (if .id == 1 then .disabled = true else . end)]' \
    "${TESTS_DIR}/fixtures/compositor/hypr-monitors.json")
  _CANON_MONITORS=""
  hyprctl() { printf '%s' "$disabled"; }
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq -r '[.[].id] | @csv')" = "0,2" ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].x')" = "4480" ]
}

@test "niri_inactive_output_excluded" {
  # Spec scenario "Inactive niri output excluded": an output entry WITHOUT
  # a logical block (the off/inactive shape) is excluded, and the
  # deterministic logical-(x,y) order of the survivors is intact. Without
  # the defensive filter the raw adapter poisons the WHOLE model (jq
  # "Cannot index null" -> [] for every output), so the frozen fixture is
  # asserted unchanged too.
  COMPOSITOR=niri
  niri() {
    case "$3" in
      outputs)     _niri_outputs_json ;;
      workspaces)  _niri_workspaces_json ;;
    esac
  }
  local canon
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "3" ]
  local stripped
  stripped=$(jq 'del(."DP-7".logical)' \
    "${TESTS_DIR}/fixtures/compositor/niri-outputs.json")
  niri() {
    case "$3" in
      outputs)     printf '%s' "$stripped" ;;
      workspaces)  _niri_workspaces_json ;;
    esac
  }
  _CANON_MONITORS=""
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq -r '[.[].id] | @csv')" = '"DP-3","DP-8"' ]
  [ "$(printf '%s' "$canon" | jq -r '.[1].x')" = "1920" ]
}

# ============================================================================
# Structural (spec: compositor-backends::hypr-owns-/scale; tasks 1.10/2.6)
# — the two structural twins (/scale guard + niri action-form guard) moved
# to tests/niri-api.bats in PR2, where the spec annotations name them.
# ============================================================================

# ============================================================================
# Degraded none backend — engine side (spec: compositor-backends::none-backend
# + engine-robustness::require_cmd; tasks 2.1/2.2). RED until the PR2 engine
# migration lands.
# ============================================================================

@test "none_mode_f_100pct" {
  # Spec scenario "none mode builds /f at 100% DPI": canonical [] → monitor
  # count collapses to one → build_mon_flags → /f; compute_dpi_flags lands
  # in the existing 100% WARN path (get_dpi_scale prints nothing under
  # none) with EXACTLY one WARN.
  COMPOSITOR=none
  unset DISABLE_DPI
  local -a warn_lines=()
  log_event() {
    if [[ "$1" == "WARN" ]]; then warn_lines+=("$2"); fi
  }
  local canon count
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "0" ]
  # Engine-side (D9): count is forced to 1 under none before build_mon_flags.
  count=1
  build_mon_flags "$count" ""
  [ "${MON_FLAGS[*]}" = "/f +dynamic-resolution" ]
  compute_dpi_flags
  [ "${#DPI_FLAGS[@]}" = "0" ]
  [ "$IS_HIDPI" = "0" ]
  [ "$SCALE_PCT" = "100" ]
  [ "${#warn_lines[@]}" = "1" ]
}

@test "none_mode_skips_compositor_require_cmd" {
  # Spec engine-robustness: "No compositor CLI present no longer aborts at
  # preflight" — the engine must not carry an UNCONDITIONAL compositor
  # require_cmd; the compositor CLI check is detection-conditional (D7).
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  # No top-level unconditional compositor require_cmd in CODE.
  run bash -c "grep -vE '^[[:space:]]*#' '$engine' | grep -cE '^[[:space:]]*require_cmd (hyprctl|niri)[[:space:]]'"
  [ "$status" -ne 0 ] || fail "grep rc semantics"
  assert_output "0"
  # The conditional (post-detection) forms exist for all three backends
  # (monitor-layout-menu PR1 added the kde arm).
  grep -qF 'hypr) require_cmd hyprctl hyprland' "$engine" \
    || fail "no detection-conditional require_cmd for hyprctl (D7)"
  grep -qF 'niri) require_cmd niri niri' "$engine" \
    || fail "no detection-conditional require_cmd for niri (D7)"
  grep -qF 'kde) require_cmd kscreen-doctor libkscreen' "$engine" \
    || fail "no detection-conditional require_cmd for kscreen-doctor (kde backend)"
}

@test "none_mode_skips_menu_and_pin" {
  # Spec scenario "none mode skips menu and pinning without abort":
  # structural guards at the pre-connect menu site and the background
  # dispatcher (ws pin) site — both must be none-guarded (D9; twin of the
  # no-wofi skip precedent).
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  # Menu site: the none guard rides the SAME if-condition as the
  # mode-override + picker guards.
  grep -qF 'if [ -z "${MONITOR_MODE_OVERRIDE:-}" ] && [ "${COMPOSITOR:-}" != "none" ]' "$engine" \
    || fail "pre-connect menu is not none-guarded"
  # Background dispatcher (ws pin + geometry): the whole subshell is
  # skipped under none — the guard must exist at least twice in CODE
  # (menu + dispatcher).
  local guards
  guards=$(grep -vE '^[[:space:]]*#' "$engine" | grep -cF '[ "${COMPOSITOR:-}" != "none" ]')
  [ "$guards" -ge 2 ] || fail "expected >=2 none guards in CODE (menu + dispatcher), found $guards"
  # And the dispatcher poll is compositor-neutral (wrapper, not raw hyprctl).
  grep -qF 'compositor_find_window "$WM_CLASS"' "$engine" \
    || fail "dispatcher window poll does not use compositor_find_window"
}

# ============================================================================
# DPI (spec: hidpi::pure-bash-math via the new backend-internal source,
# design D5; tasks 1.8 deltas live here per the orchestrator's PR1a split)
# ============================================================================

@test "hidpi_scale_200_via_canonical" {
  # COMPOSITOR=hypr: compute_dpi_flags sources its scale through get_dpi_scale
  # (detection-order .[0] of the raw hypr array — byte-identical semantics to
  # the legacy direct hyprctl call). Fixture .[0] is scale 2 → 200%.
  COMPOSITOR=hypr
  unset DISABLE_DPI
  local -a warn_lines=()
  hyprctl() { _hypr_monitors_json; }
  log_event() {
    if [[ "$1" == "WARN" ]]; then warn_lines+=("$2"); fi
  }
  compute_dpi_flags
  [ "$IS_HIDPI" = "1" ]
  [ "$SCALE_PCT" = "200" ]
  [ "${DPI_FLAGS[*]}" = "/scale-desktop:200" ]
  [ "${#warn_lines[@]}" = "0" ]
}

@test "niri_logical_scale_same_flags" {
  # COMPOSITOR=niri: the SAME /scale-desktop:200 flags must come out of the
  # niri backend (leftmost canonical monitor = DP-3, logical.scale 2 — the
  # effective scale, never top-level scale:null).
  COMPOSITOR=niri
  unset DISABLE_DPI
  local -a warn_lines=()
  niri() {
    case "$3" in
      outputs)     _niri_outputs_json ;;
      workspaces)  _niri_workspaces_json ;;
    esac
  }
  log_event() {
    if [[ "$1" == "WARN" ]]; then warn_lines+=("$2"); fi
  }
  compute_dpi_flags
  [ "$IS_HIDPI" = "1" ]
  [ "$SCALE_PCT" = "200" ]
  [ "${DPI_FLAGS[*]}" = "/scale-desktop:200" ]
  [ "${#warn_lines[@]}" = "0" ]
}

# ============================================================================
# Dispatch contract (spec: compositor-backends::dispatch-contract — D6).
# The niri argv-capture cases (move_window_to_workspace_uses_window_id_flag
# etc.) are PR2; PR1a proves the hypr forms byte-identical + none no-op +
# failure tolerance.
# ============================================================================

@test "hypr_find_window_poll_matches_class" {
  COMPOSITOR=hypr
  hyprctl() { _hypr_clients_json; }
  compositor_find_window "rdp-demo"
  run compositor_find_window "rdp-absent"
  [ "$status" -ne 0 ]
}

@test "dispatch_golden_argv_hypr_forms" {
  # Byte-identical regression lock: under COMPOSITOR=hypr the wrappers must
  # emit EXACTLY today's engine hyprctl argv (engine:1112/1115/1125/1132/
  # 1133/1140 forms). Args are captured with a unit-separator join so arg
  # boundaries are preserved (an arg containing spaces stays one arg).
  COMPOSITOR=hypr
  WM_CLASS="rdp-test"
  local cap="${BATS_TEST_TMPDIR}/argv.cap"
  : > "${cap}"
  hyprctl() { local IFS=$'\037'; printf '%s\n' "$*" >> "${cap}"; }
  dispatch_move_to_ws "3"
  dispatch_focus
  dispatch_float
  dispatch_fullscreen
  dispatch_resize "2560" "1440"
  dispatch_move "1920" "0"
  [ "$(grep -c '' "${cap}")" = "6" ]
  [ "$(sed -n 1p "${cap}")" = $'dispatch\037movetoworkspacesilent\0373,class:rdp-test' ]
  [ "$(sed -n 2p "${cap}")" = $'dispatch\037focuswindow\037class:rdp-test' ]
  [ "$(sed -n 3p "${cap}")" = $'dispatch\037setfloating\037class:rdp-test' ]
  [ "$(sed -n 4p "${cap}")" = $'dispatch\037fullscreen\0370' ]
  [ "$(sed -n 5p "${cap}")" = $'dispatch\037resizewindowpixel\037exact 2560 1440,class:rdp-test' ]
  [ "$(sed -n 6p "${cap}")" = $'dispatch\037movewindowpixel\037exact 1920 0,class:rdp-test' ]
}

@test "dispatch_noop_warn_under_none" {
  # Spec: under COMPOSITOR=none every wrapper logs WARN, performs NO IPC,
  # and returns success. Tripwire CLIs fail the test if touched.
  COMPOSITOR=none
  WM_CLASS="rdp-test"
  export MSG_DISPATCH_NOOP="TEST-MSG-NOOP"
  local -a warn_lines=()
  local -a ipc_fired=()
  hyprctl() { ipc_fired+=("hyprctl:$*"); return 0; }
  niri()    { ipc_fired+=("niri:$*");    return 0; }
  log_event() {
    if [[ "$1" == "WARN" ]]; then warn_lines+=("$2"); fi
  }
  dispatch_move_to_ws "3"
  dispatch_focus
  dispatch_float
  dispatch_fullscreen
  dispatch_resize "2560" "1440"
  dispatch_move "1920" "0"
  [ "${#warn_lines[@]}" = "6" ]
  local w
  for w in "${warn_lines[@]}"; do
    [ "$w" = "TEST-MSG-NOOP" ]
  done
  [ "${#ipc_fired[@]}" = "0" ]
}

@test "dispatch_failure_does_not_abort" {
  # A failing compositor CLI under set -euo pipefail must not kill the
  # caller (documented-cosmetic dispatch class — engine-robustness policy).
  run bash -c 'set -euo pipefail
    source "$1"
    COMPOSITOR=hypr
    WM_CLASS="rdp-test"
    hyprctl() { return 1; }
    dispatch_move_to_ws "3"
    dispatch_focus
    dispatch_float
    dispatch_fullscreen
    dispatch_resize "2560" "1440"
    dispatch_move "1920" "0"
    printf "SURVIVED"' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "SURVIVED" ]
}

# (niri_action_forms_static_guard moved to tests/niri-api.bats in PR2 — the
# spec annotations name niri-api.bats as the structural-twin home.)

# ============================================================================
# Expand canvas over the canonical model (spec: compositor-backends::
# expand-gate — tasks 3.2/3.3). compute_expand_canvas is PURE over the
# canonical monitor JSON (get_monitors_json): Σ .w / max .h / min .x/.y over
# the SELECTED monitors plus the min-x anchor monitor (tiebreak min y) that
# hosts the canvas origin — under niri positions are monitor-view-local
# (D8 live gate, openspec checklist.md 2026-11-17), so the engine first moves
# the window onto the anchor output and offsets the canvas origin by the
# anchor's own origin. Selector tokens match via (.id | tostring): hypr
# numeric ids AND niri output names both work. The /scale conversion stays
# ONLY in _monitors_hypr (niri-api.bats::scale_conversion_only_in_hypr_adapter).
# ============================================================================

@test "expand_canvas_hypr_fixture_full_selection" {
  # Real adapter chain: hyprctl() fixture mock → _monitors_hypr → canonical
  # (ids 0,1,2; logical 1920x1080/x0 · 2560x1440/x1920 · 1920x1080/x4480 —
  # the /scale rounding happened inside the adapter, NOT here).
  COMPOSITOR=hypr
  hyprctl() { _hypr_monitors_json; }
  local canon
  canon=$(get_monitors_json)
  compute_expand_canvas "$canon" "0,1,2"
  [ "$EXPAND_W" = "6400" ]
  [ "$EXPAND_H" = "1440" ]
  [ "$EXPAND_X" = "0" ]
  [ "$EXPAND_Y" = "0" ]
  [ "$EXPAND_ANCHOR_ID" = "0" ]
  [ "$EXPAND_ANCHOR_X" = "0" ]
  [ "$EXPAND_ANCHOR_Y" = "0" ]
}

@test "expand_canvas_desc_tokens_via_resolve_monitor_order" {
  # The --monitor-order path end to end: desc tokens resolve over canonical
  # preserving selector order ("1,0"), and the ANCHOR is still the min-x
  # monitor (id 0) — independent of the order the selector happened to name.
  COMPOSITOR=hypr
  hyprctl() { _hypr_monitors_json; }
  local canon ids
  canon=$(get_monitors_json)
  ids=$(resolve_monitor_order "$canon" "XG27ACS,XVNNT6BTAPBL")
  [ "$ids" = "1,0" ]
  compute_expand_canvas "$canon" "$ids"
  [ "$EXPAND_W" = "4480" ]
  [ "$EXPAND_X" = "0" ]
  [ "$EXPAND_ANCHOR_ID" = "0" ]
}

@test "expand_canvas_only_requested_ids_contribute_mixed_y" {
  # Inline canonical (backend-agnostic — zero IPC): ids are NAMES (exercises
  # the (.id | tostring) token match), monitor C is NOT selected and must
  # contribute nothing to any coordinate, and y origins are mixed (A sits at
  # y=1080, B at y=0) — canvas Y is the min over SELECTED monitors (0),
  # independent of the anchor's own origin (A anchors at y=1080).
  local canon='[
    {"id":"A","desc":"A","x":0,   "y":1080,"w":2560,"h":1440,"scale":1,"ws_ref":"1"},
    {"id":"B","desc":"B","x":1920,"y":0,   "w":1920,"h":1080,"scale":1,"ws_ref":"2"},
    {"id":"C","desc":"C","x":4480,"y":0,   "w":1920,"h":1080,"scale":1,"ws_ref":"3"}]'
  compute_expand_canvas "$canon" "B,A"
  [ "$EXPAND_W" = "4480" ]
  [ "$EXPAND_H" = "1440" ]
  [ "$EXPAND_X" = "0" ]
  [ "$EXPAND_Y" = "0" ]
  [ "$EXPAND_ANCHOR_ID" = "A" ]
  [ "$EXPAND_ANCHOR_X" = "0" ]
  [ "$EXPAND_ANCHOR_Y" = "1080" ]
}

@test "expand_canvas_rejects_empty_and_unmatched_selections" {
  # rc≠0 with nothing set: empty CSV, and a selector that matches no monitor
  # — the engine prints its existing canvas error and exits 1 (strict-mode
  # safe: the rc must surface as a clean rejection, never an unbound-variable
  # abort). The -ne 127 assertions guard the wrong failure reason (a missing
  # function) so this case cannot pass vacuously before the helper exists.
  local canon='[{"id":0,"desc":"d","x":0,"y":0,"w":1920,"h":1080,"scale":1,"ws_ref":"1"}]'
  run compute_expand_canvas "$canon" ""
  [ "$status" -ne 0 ]
  [ "$status" -ne 127 ]
  run compute_expand_canvas "$canon" "9"
  [ "$status" -ne 0 ]
  [ "$status" -ne 127 ]
  run bash -c 'set -euo pipefail
    source "$1"
    compute_expand_canvas "$2" ""' _ "${LIB_FILE}" \
      '[{"id":0,"x":0,"y":0,"w":1920,"h":1080,"scale":1,"ws_ref":"1"}]'
  # Under strict mode the rejection must surface as exactly rc 1 (set -e
  # propagates the failing command's status) — a missing function (127) or
  # an unbound-variable abort is a different, wrong failure.
  [ "$status" -eq 1 ]
}

