# tests/kde-api.bats — monitor-layout-menu PR1: kde backend contract extras
#
# Spec scenarios (detect_kde_via_text_probe, kde_fixture_to_canonical_enabled_only,
# kde_unparsable_scale_degrades, hypr_disabled_monitor_excluded,
# niri_inactive_output_excluded) live in compositor-backends.bats — their spec
# @test annotations name that file. This file pins the kde-specific parse
# contract details:
#   - ANSI strip parity (doctor.cpp emits color escapes UNCONDITIONALLY —
#     no isatty check; monitor-layout-menu T3 research, libkscreen sources)
#   - Geometry VERBATIM (already LOGICAL post-scale; never recomputed from
#     mode/scale — KWin rounds its own way: 1280x800@0.9 -> 1423x889)
#   - mirrored outputs (replication source:N, N>0 = clone) excluded
#   - unparsable geometry -> exactly one WARN + skip, never abort
#   - the fresh-fetch path (`timeout 5 kscreen-doctor -o`) with a
#     PATH-shadowed fake binary — timeout(1) must exec a real file, so the
#     function-mock pattern (compositor-backends.bats header) is unusable
#     here exactly like on the detection probe path.
#
# Fixture: tests/fixtures/compositor/kde-outputs-doctor.txt (frozen,
# verified against doctor.cpp) + kde-outputs-doctor-ansi.txt (derived: the
# escapes wrap ONLY the enabled/disabled/connected tokens — the observed
# coloring sites; the parser must strip ESC [ 0-9;* m before anchoring).

load test_helper

setup() {
  # Scrub compositor state + session hints (see compositor-backends.bats
  # setup: this host's exported session hints must never leak into tests).
  unset COMPOSITOR _PROBE_JSON_HYPR _PROBE_JSON_NIRI _PROBE_TEXT_KDE _CANON_MONITORS _WIN_TOKEN
  unset NIRI_SOCKET HYPRLAND_INSTANCE_SIGNATURE XDG_CURRENT_DESKTOP
  unset KDE_FULL_SESSION KDE_SESSION_VERSION
}

_kde_doctor_text()      { cat "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor.txt"; }
_kde_doctor_text_ansi() { cat "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor-ansi.txt"; }

_setup_fakebin() {
  FAKEBIN="${BATS_TEST_TMPDIR}/fakebin"
  mkdir -p "${FAKEBIN}"
  export PATH="${FAKEBIN}:${PATH}"
}

_fake_cli() {
  printf '#!/usr/bin/env bash\nprintf %%s %q\nexit %s\n' "$2" "$3" > "${FAKEBIN}/$1"
  chmod +x "${FAKEBIN}/$1"
}

@test "kde_ansi_variant_parses_identical_to_clean" {
  # doctor.cpp colors enabled/disabled/connected on EVERY invocation: the
  # ansi-variant fixture must canonically EQUAL the clean fixture, proving
  # the ESC[m strip happens before any anchoring. The clean-vs-ansi pair
  # must both parse to the same 2 enabled outputs.
  COMPOSITOR=kde
  _PROBE_TEXT_KDE="$(_kde_doctor_text_ansi)"
  local canon_ansi
  canon_ansi=$(get_monitors_json)
  [ "$(printf '%s' "$canon_ansi" | jq '. | length')" = "2" ]
  _CANON_MONITORS=""
  _PROBE_TEXT_KDE="$(_kde_doctor_text)"
  local canon_clean
  canon_clean=$(get_monitors_json)
  [ "$(printf '%s' "$canon_ansi" | jq -c .)" = "$(printf '%s' "$canon_clean" | jq -c .)" ]
  # Non-vacuity: the variant fixture really carries escape bytes (the strip
  # is exercised, not skipped because the fixture was accidentally clean).
  grep -q $'\033\[' "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor-ansi.txt"
}

@test "kde_geometry_verbatim_never_recomputed" {
  # KWin rounds its own way: 1280x800 at scale 0.9 reports Geometry
  # 1423x889 (T3, doctor.cpp — recomputing 1280/0.9=1422 would be WRONG).
  # The adapter stores geometry VERBATIM — no scale division anywhere in
  # the kde path (structural twin:
  # niri-api.bats::scale_conversion_only_in_hypr_adapter).
  COMPOSITOR=kde
  _PROBE_TEXT_KDE='Output: 1 DP-1 99999999-9999-9999-9999-999999999999 enabled connected priority 1 DisplayPort
	replication source:0
	Modes: 0:1280x800@60.00*!
	Custom modes: None
	Geometry: 0,0 1423x889
	Scale: 0.9
	Rotation: 1'
  local canon
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "1" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].w')" = "1423" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].h')" = "889" ]
  [ "$(printf '%s' "$canon" | jq '.[0].scale == 0.9')" = "true" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].x')" = "0" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].y')" = "0" ]
}

@test "kde_mirrored_output_excluded" {
  # replication source:N with N>0 = mirror of another output (clone
  # geometry): excluded from the canonical model (S2: ACTIVE outputs only).
  # The frozen fixture's source:0 lines are NOT mirrors and must stay.
  COMPOSITOR=kde
  local mirrored
  # line 20 = DP-2's replication line in the FROZEN fixture (line 19 is the
  # `Output: 2 DP-2 ...` anchor) — only DP-2 becomes a mirror.
  mirrored=$(sed '20s/replication source:0/replication source:2/' \
    "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor.txt")
  _PROBE_TEXT_KDE="$mirrored"
  local canon
  canon=$(get_monitors_json)
  [ "$(printf '%s' "$canon" | jq '. | length')" = "1" ]
  [ "$(printf '%s' "$canon" | jq -r '.[0].id')" = "DP-1" ]
  [ "$(printf '%s' "$canon" | jq '[.[].id] | index("DP-2")')" = "null" ]
}

@test "kde_unparsable_geometry_skips_with_one_warn" {
  # DP-2's Geometry line is garbage: that output is WARN+skipped (it cannot
  # participate in placement math with unknown geometry), the rest of the
  # model survives, and strict mode never aborts.
  local bad="${BATS_TEST_TMPDIR}/kde-doctor-bad-geo.txt"
  sed 's/Geometry: 2560,0 1536x960/Geometry: nonsense/' \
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
  [ "$(printf '%s' "$output" | jq '. | length')" = "1" ]
  [ "$(printf '%s' "$output" | jq -r '.[0].id')" = "DP-1" ]
  [ "$(grep -c 'unparsable kscreen-doctor geometry' "${warn_log}")" = "1" ]
}

@test "kde_fetch_path_via_fake_binary" {
  # Fresh-fetch path (no probe cache): _monitors_kde calls
  # `timeout 5 kscreen-doctor -o` — timeout(1) execs a REAL file, hence the
  # PATH-shadowed fake binary (compositor-backends.bats header explains why
  # function mocks cannot serve this path). rc-capture under
  # set -euo pipefail must not abort; the canonical model parses.
  _setup_fakebin
  _fake_cli kscreen-doctor "$(_kde_doctor_text)" 0
  run bash -c 'set -euo pipefail
    export PATH="'"${FAKEBIN}"':$PATH"
    source "$1"
    COMPOSITOR=kde
    printf "%s" "$(get_monitors_json)"' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$(printf '%s' "$output" | jq '. | length')" = "2" ]
  [ "$(printf '%s' "$output" | jq -r '.[1].id')" = "DP-2" ]
}
