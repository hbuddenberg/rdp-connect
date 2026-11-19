#!/usr/bin/env bats
# tests/fit-geometry.bats — monitor-layout-menu T11-A (S10, L13/L15).
#
# Under niri one window cannot cross monitors (verified visually by the
# user), so "one full monitor" / a fixed RDP resolution is shown as ONE
# window on ONE monitor, scaled. The client has no letterbox/stretch flag,
# so the fit is done with the WINDOW GEOMETRY:
#   bands   = window with the remote aspect ratio, fitted and centered
#   stretch = window that fills the monitor
#
# compute_fit_geometry <mon_w> <mon_h> <rdp_w> <rdp_h> [fit] [margin_top]
#   stdout: "<win_w> <win_h> <x> <y>"  (x,y local to the monitor)
#   fit: bands (default) | stretch ; margin_top reserves the top bar zone.
# Integer math only (floor); rc!=0 and NO stdout on any invalid input.

load test_helper

@test "bands_wide_canvas_is_width_limited_and_centered_vertically" {
  # 5760x1080 into a 2560x1440 monitor: width-limited -> 2560x480, centered.
  run compute_fit_geometry 2560 1440 5760 1080 bands 0
  [ "$status" -eq 0 ]
  [ "$output" = "2560 480 0 480" ]
}

@test "bands_same_aspect_fills_the_monitor_exactly" {
  run compute_fit_geometry 2560 1440 1920 1080 bands 0
  [ "$status" -eq 0 ]
  [ "$output" = "2560 1440 0 0" ]
}

@test "bands_tall_canvas_is_height_limited_and_centered_horizontally" {
  # 1280x1024 (4:3) into 1920x1080: height-limited -> 1350x1080, x centered.
  run compute_fit_geometry 1920 1080 1280 1024 bands 0
  [ "$status" -eq 0 ]
  [ "$output" = "1350 1080 285 0" ]
}

@test "stretch_fills_the_monitor_regardless_of_aspect" {
  run compute_fit_geometry 1920 1080 5760 1080 stretch 0
  [ "$status" -eq 0 ]
  [ "$output" = "1920 1080 0 0" ]
}

@test "bands_respects_the_top_margin_for_the_bar_zone" {
  # 1054 usable rows: height-limited -> 1873x1054 at x=23, y=26.
  run compute_fit_geometry 1920 1080 1920 1080 bands 26
  [ "$status" -eq 0 ]
  [ "$output" = "1873 1054 23 26" ]
}

@test "stretch_respects_the_top_margin" {
  run compute_fit_geometry 1920 1080 1920 1080 stretch 26
  [ "$status" -eq 0 ]
  [ "$output" = "1920 1054 0 26" ]
}

@test "fit_defaults_to_bands_and_margin_to_zero" {
  run compute_fit_geometry 2560 1440 5760 1080
  [ "$status" -eq 0 ]
  [ "$output" = "2560 480 0 480" ]
  run compute_fit_geometry 2560 1440 5760 1080 ""
  [ "$status" -eq 0 ]
  [ "$output" = "2560 480 0 480" ]
}

@test "invalid_input_fails_with_no_stdout" {
  local bad
  for bad in "0 1440 1920 1080" "2560 0 1920 1080" "2560 1440 0 1080" "2560 1440 1920 0" \
             "x 1440 1920 1080" "2560 1440 1920 1o80" "-5 1440 1920 1080" ""; do
    # shellcheck disable=SC2086  # intentional word-splitting of the case
    run compute_fit_geometry $bad bands 0
    [ "$status" -ne 0 ] || { echo "accepted: $bad"; return 1; }
    [ -z "$output" ] || { echo "stdout on invalid: $bad -> $output"; return 1; }
  done
  run compute_fit_geometry 2560 1440 1920 1080 sideways 0
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  run compute_fit_geometry 2560 1440 1920 1080 bands abc
  [ "$status" -ne 0 ]
  # a margin that eats the whole monitor is invalid too
  run compute_fit_geometry 2560 1440 1920 1080 bands 1440
  [ "$status" -ne 0 ]
}

@test "result_is_always_inside_the_monitor_and_never_zero_sized" {
  local w h x y out m
  for m in "1920 1080 3840 2160" "2560 1440 5760 1080" "1920 1080 800 600" "1366 768 1920 1200"; do
    # shellcheck disable=SC2086
    out=$(compute_fit_geometry ${m% * *} ${m#* * } bands 26) || { echo "failed: $m"; return 1; }
    read -r w h x y <<< "$out"
    [ "$w" -gt 0 ] && [ "$h" -gt 0 ] || { echo "zero size: $m -> $out"; return 1; }
    [ "$x" -ge 0 ] && [ "$y" -ge 26 ] || { echo "outside: $m -> $out"; return 1; }
    set -- $m
    [ $((x + w)) -le "$1" ] && [ $((y + h)) -le "$2" ] || { echo "overflow: $m -> $out"; return 1; }
  done
}

@test "compute_fit_geometry_is_strict_mode_safe" {
  run bash -c 'set -euo pipefail
    source "$1"
    if compute_fit_geometry 0 0 0 0 bands 0 >/dev/null; then echo ACCEPTED; else echo REJECTED; fi' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "REJECTED" ]
}

# ---------------------------------------------------------------------------
# parse_rdp_size <value> — validate the RDP_SIZE profile value.
#   stdout "<w> <h>" and rc 0 for a clean WxH with both parts > 0;
#   rc != 0 and NO stdout otherwise (the engine WARNs and stays dynamic).
# ---------------------------------------------------------------------------

@test "parse_rdp_size_accepts_a_clean_WxH" {
  run parse_rdp_size "5760x1080"
  [ "$status" -eq 0 ]
  [ "$output" = "5760 1080" ]
  run parse_rdp_size "1920x1080"
  [ "$status" -eq 0 ]
  [ "$output" = "1920 1080" ]
}

@test "parse_rdp_size_rejects_everything_else_with_no_stdout" {
  local bad
  for bad in "" "0x1080" "1920x0" "00x00" "1920X1080" "1920*1080" "1920x" "x1080" \
             "1920x1080x2" " 1920x1080" "1920x1080 " "-1920x1080" "1.5x1080" "abc" "1920 1080"; do
    run parse_rdp_size "$bad"
    [ "$status" -ne 0 ] || { echo "accepted: [$bad]"; return 1; }
    [ -z "$output" ] || { echo "stdout on invalid [$bad]: $output"; return 1; }
  done
}

@test "parse_rdp_size_treats_leading_zeros_as_decimal_not_octal" {
  # bash arithmetic would read 0108 as an invalid octal literal — the value
  # must be normalized to a plain decimal.
  run parse_rdp_size "01920x01080"
  [ "$status" -eq 0 ]
  [ "$output" = "1920 1080" ]
}

@test "parse_rdp_size_is_strict_mode_safe" {
  run bash -c 'set -euo pipefail
    source "$1"
    if parse_rdp_size "garbage" >/dev/null; then echo ACCEPTED; else echo REJECTED; fi' _ "${LIB_FILE}"
  [ "$status" -eq 0 ]
  [ "$output" = "REJECTED" ]
}

@test "parse_rdp_size_rejects_absurd_sizes_and_never_overflows_bash_arithmetic" {
  # RDP desktops top out at 32766 per side; a longer digit run would wrap
  # bash's 64-bit arithmetic silently, so it must be rejected BEFORE any math.
  local bad
  for bad in "32767x1080" "1920x32767" "40000x1080" "99999999999999999999x1" \
             "1x99999999999999999999" "9223372036854775808x1"; do
    run parse_rdp_size "$bad"
    [ "$status" -ne 0 ] || { echo "accepted: [$bad]"; return 1; }
    [ -z "$output" ] || { echo "stdout on invalid [$bad]: $output"; return 1; }
  done
  run parse_rdp_size "32766x32766"
  [ "$status" -eq 0 ]
  [ "$output" = "32766 32766" ]
}

@test "margin_with_leading_zeros_is_decimal_not_octal" {
  # RDP_BAR_MARGIN comes from the environment: "08" is an invalid octal
  # literal and "026" would silently mean 22 in bash arithmetic. Both must be
  # read as plain decimals (8 and 26).
  run compute_fit_geometry 1920 1080 1920 1080 stretch 08
  [ "$status" -eq 0 ]
  [ "$output" = "1920 1072 0 8" ]
  run compute_fit_geometry 1920 1080 1920 1080 stretch 026
  [ "$status" -eq 0 ]
  [ "$output" = "1920 1054 0 26" ]
}

@test "dimensions_with_leading_zeros_are_decimal_not_octal" {
  run compute_fit_geometry 01920 01080 01920 01080 stretch 0
  [ "$status" -eq 0 ]
  [ "$output" = "1920 1080 0 0" ]
}
