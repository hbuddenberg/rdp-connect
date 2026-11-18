#!/usr/bin/env bats
# tests/sdl-monitors.bats — monitor-layout-menu T10-G (L11).
#
# Why: with the SDL client, native multi-monitor (`/multimon` without
# `/monitors:`) auto-detects ALL monitors, so selecting 1-2 screens in the
# selector still opened windows on all 3 (live evidence 2026-11-18: engine
# log "Modo multi-monitor (SDL): /multimon (auto-detect)" then SDL
# "Update size to 6400x1440"). sdl-freerdp3 has its OWN 1-based monitor ids,
# listed by `sdl-freerdp3 /list:monitor`:
#
#   listing 3 monitors:
#        * [1] [DP-3 24"] 1920x1080	+0+0
#          [2] [DP-8 27"] 2560x1440	+1920+0
#          [3] [DP-7 24"] 1920x1080	+4480+0
#
# sdl_monitor_ids_for <canonical_json> <ids_csv> maps the SELECTED canonical
# monitors to those SDL ids (by output name, falling back to origin x,y) so
# the engine can pass `/monitors:<ids>` and use ONLY the selected screens.

load test_helper

setup() {
  unset _PROBE_TEXT_SDL _SDL_MON_RAW
  _canon() {
    printf '%s' '[{"id":"DP-3","desc":"Dell Inc. DELL U2417H XVNNT6BTAPBL","x":0,"y":0,"w":1920,"h":1080},{"id":"DP-8","desc":"ASUSTek COMPUTER INC XG27ACS T6LMTF111342","x":1920,"y":0,"w":2560,"h":1440},{"id":"DP-7","desc":"Dell Inc. DELL U2417H J75VK884B7ZL","x":4480,"y":0,"w":1920,"h":1080}]'
  }
  _sdl_list() {
    printf 'listing 3 monitors:\n     * [1] [DP-3 24"] 1920x1080\t+0+0\n       [2] [DP-8 27"] 2560x1440\t+1920+0\n       [3] [DP-7 24"] 1920x1080\t+4480+0\n'
  }
}

@test "sdl_monitor_ids_for_maps_a_single_selection_by_name" {
  _PROBE_TEXT_SDL="$(_sdl_list)"
  run sdl_monitor_ids_for "$(_canon)" "DP-8"
  [ "$status" -eq 0 ]
  [ "$output" = "2" ]
}

@test "sdl_monitor_ids_for_maps_two_screens_in_x_order_not_selection_order" {
  _PROBE_TEXT_SDL="$(_sdl_list)"
  # Selection order DP-8,DP-3 — the SDL ids come back ordered by x position.
  run sdl_monitor_ids_for "$(_canon)" "DP-8,DP-3"
  [ "$status" -eq 0 ]
  [ "$output" = "1,2" ]
}

@test "sdl_monitor_ids_for_never_includes_a_monitor_that_was_not_selected" {
  _PROBE_TEXT_SDL="$(_sdl_list)"
  run sdl_monitor_ids_for "$(_canon)" "DP-3,DP-7"
  [ "$status" -eq 0 ]
  [ "$output" = "1,3" ]
  [[ ",$output," != *",2,"* ]]
}

@test "sdl_monitor_ids_for_falls_back_to_origin_when_names_differ" {
  # SDL reports its own label; match by the logical origin when the name is
  # not the canonical id.
  _PROBE_TEXT_SDL=$'listing 2 monitors:\n  * [1] [Foo 24"] 1920x1080\t+0+0\n    [2] [Bar 27"] 2560x1440\t+1920+0\n'
  run sdl_monitor_ids_for "$(_canon)" "DP-8"
  [ "$status" -eq 0 ]
  [ "$output" = "2" ]
}

@test "sdl_monitor_ids_for_fails_when_a_selected_monitor_has_no_sdl_match" {
  _PROBE_TEXT_SDL=$'listing 1 monitors:\n  * [1] [DP-3 24"] 1920x1080\t+0+0\n'
  run sdl_monitor_ids_for "$(_canon)" "DP-3,DP-8"
  [ "$status" -ne 0 ]
}

@test "sdl_monitor_ids_for_fails_cleanly_on_empty_or_unparsable_input" {
  _PROBE_TEXT_SDL="garbage"
  run sdl_monitor_ids_for "$(_canon)" "DP-3"
  [ "$status" -ne 0 ]
  run sdl_monitor_ids_for "$(_canon)" ""
  [ "$status" -ne 0 ]
  run sdl_monitor_ids_for "" "DP-3"
  [ "$status" -ne 0 ]
}

@test "sdl_monitor_ids_for_survives_strict_mode_and_a_missing_binary" {
  # No cache, no sdl-freerdp3 on PATH -> rc!=0, never aborts the caller.
  run bash -c 'set -euo pipefail
    source "$1"
    PATH=/nonexistent
    if sdl_monitor_ids_for "[]" "DP-3"; then echo FOUND; else echo DEGRADED; fi' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "DEGRADED" ]
}

@test "sdl_monitor_ids_for_uses_the_listing_even_when_the_client_exits_nonzero" {
  # LIVE evidence 2026-11-18: `sdl-freerdp3 /list:monitor` prints a valid
  # listing and then exits 255. The first implementation discarded the
  # output on rc!=0 (|| raw='') and returned nothing for every selection.
  # Exercise the REAL fetch path (no _PROBE_TEXT_SDL) through a fake binary
  # that mimics that exit code.
  local fb="${BATS_TEST_TMPDIR}/fakebin"
  mkdir -p "$fb"
  cat > "$fb/sdl-freerdp3" << 'FAKE'
#!/usr/bin/env bash
printf 'listing 3 monitors:\n     * [1] [DP-3 24"] 1920x1080\t+0+0\n       [2] [DP-8 27"] 2560x1440\t+1920+0\n       [3] [DP-7 24"] 1920x1080\t+4480+0\n'
exit 255
FAKE
  chmod +x "$fb/sdl-freerdp3"
  unset _PROBE_TEXT_SDL _SDL_MON_RAW
  PATH="$fb:$PATH" run sdl_monitor_ids_for "$(_canon)" "DP-8,DP-3"
  [ "$status" -eq 0 ]
  [ "$output" = "1,2" ]
}

@test "sdl_monitor_ids_for_parses_the_wayland_backend_listing_format" {
  # LIVE (2026-11-18, SDL_VIDEODRIVER=wayland): the bracket holds
  # `Make - Model - <output>` and the ids are 3,4,5 (NOT the x11 1,2,3).
  _PROBE_TEXT_SDL=$'listing 3 monitors:\n     * [3] [ASUSTek COMPUTER INC - XG27ACS - DP-8] 2560x1440\t+1920+0\n       [4] [Dell Inc. - DELL U2417H - DP-3] 1920x1080\t+0+0\n       [5] [Dell Inc. - DELL U2417H - DP-7] 1920x1080\t+4480+0\n'
  run sdl_monitor_ids_for "$(_canon)" "DP-8,DP-3"
  [ "$status" -eq 0 ]
  [ "$output" = "4,3" ]
}

@test "sdl_monitor_ids_for_matches_the_output_name_not_a_substring_of_another" {
  # DP-1 must not match a `... - DP-10` label (name match is whole-segment).
  _PROBE_TEXT_SDL=$'listing 2 monitors:\n  * [1] [A - B - DP-10] 1920x1080\t+0+0\n    [2] [A - B - DP-1] 1920x1080\t+1920+0\n'
  local canon='[{"id":"DP-1","desc":"x","x":1920,"y":0,"w":1920,"h":1080}]'
  run sdl_monitor_ids_for "$canon" "DP-1"
  [ "$status" -eq 0 ]
  [ "$output" = "2" ]
}

@test "sdl_monitor_ids_for_lists_with_the_wayland_backend_the_client_uses" {
  # The ids are per VIDEO BACKEND. The launched client runs with
  # SDL_VIDEODRIVER=wayland, so the listing must use it by default even when
  # DISPLAY is set (which would make SDL pick x11 and number differently).
  local fb="${BATS_TEST_TMPDIR}/fakebin2"
  mkdir -p "$fb"
  cat > "$fb/sdl-freerdp3" << 'FAKE'
#!/usr/bin/env bash
if [ "${SDL_VIDEODRIVER:-}" = "wayland" ]; then
  printf 'listing 1 monitors:\n  * [7] [Dell Inc. - DELL U2417H - DP-3] 1920x1080\t+0+0\n'
else
  printf 'listing 1 monitors:\n  * [1] [DP-3 24"] 1920x1080\t+0+0\n'
fi
exit 255
FAKE
  chmod +x "$fb/sdl-freerdp3"
  local canon='[{"id":"DP-3","desc":"x","x":0,"y":0,"w":1920,"h":1080}]'
  unset _PROBE_TEXT_SDL _SDL_MON_RAW SDL_VIDEODRIVER
  DISPLAY=:0 PATH="$fb:$PATH" run sdl_monitor_ids_for "$canon" "DP-3"
  [ "$status" -eq 0 ]
  [ "$output" = "7" ]
}
