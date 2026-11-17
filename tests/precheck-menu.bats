#!/usr/bin/env bats
# tests/precheck-menu.bats — covers the pre-connect checkbox menu (monitors +
# audio) that runs after a profile is parsed and before the connection
# pipeline starts.
#
# wofi/walker/rofi are single-selection dmenu tools — none has a native
# checkbox/multi-select (confirmed live: neither `wofi --help` nor
# `walker --help` lists one). The engine emulates one with a LOOP: show the
# monitor list (from hyprctl monitors -j, by description — not id, since
# ids/ports renumber across reboots, see tests/monitor-order-by-description.bats)
# plus an audio toggle plus a "Conectar" line; each selection toggles that
# line's checked marker and re-shows the menu, until Conectar is chosen.
#
# The resulting selection is applied in-memory for this connection AND
# persisted into the profile .env via set_profile_key (tests/profile-key-writer.bats)
# so the NEXT launch pre-checks the same state — the user's explicit ask
# ("que recuerde el ultimo estado").
#
# Behaviorally verified live (not just structurally) via a scripted-picker
# harness during development: default-all-checked -> span; toggling one off
# leaves N-1 checked; unchecking everything leaves MONITOR_MODE/MONITOR_ORDER
# untouched (never launches with zero monitors); a persisted profile's
# MONITOR_ORDER round-trips back to the same checked set on the next run;
# ESC (empty picker output) cancels the whole connection. These scenarios
# aren't re-encoded as bats @test bodies because they'd require mocking
# hyprctl/walker end-to-end (the harness stubbed `command`/`walker` and
# sourced a slice of the engine directly) — the structural checks below
# assert the code paths that made those scenarios pass actually exist.
#
# All greps below scope to the block via `awk '/MENU DE PRECONEXIÓN/,/^fi$/'`
# — the block's own top-level closing `fi` (column 0; the INNER `    fi` that
# closes the confirm-loop is indented and doesn't match `^fi$`).

load test_helper

_precheck_block() {
  awk '/MENU DE PRECONEXIÓN/,/^fi$/' "${REPO_ROOT}/engine/rdp-connect"
}

@test "engine_has_a_precheck_menu_block" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  [ -f "$engine" ] || fail "engine missing at $engine"
  run grep -cF 'MENU DE PRECONEXIÓN' "$engine"
  assert_success
  [ "$output" != "0" ] || fail "no pre-connect checkbox menu block found"
}

@test "engine_precheck_menu_skips_when_monitor_mode_override_is_explicit" {
  # --single-mon/--multi-mon/--span already express intent explicitly — same
  # "CLI flag wins" precedence as MONITOR_ORDER_OVERRIDE elsewhere.
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'MONITOR_MODE_OVERRIDE:-'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "precheck menu does not gate on an empty MONITOR_MODE_OVERRIDE"
}

@test "engine_precheck_menu_degrades_silently_without_a_picker" {
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'command -v walker'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "precheck menu does not check for walker/wofi availability"
}

@test "engine_precheck_menu_excludes_monitors_with_empty_description" {
  # Virtual/headless outputs (e.g. this host's hypr-rdp server output) report
  # description="" and must never appear as a selectable "monitor" line.
  # (compositor-aware PR2: the menu reads the CANONICAL monitor model —
  # `.desc` — from get_monitors_json instead of raw hyprctl JSON.)
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'select((.desc //'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "precheck menu does not filter out empty-description outputs"
}

@test "engine_precheck_menu_resolves_prior_MONITOR_ORDER_for_precheck_state" {
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'resolve_monitor_order'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "precheck menu does not resolve the profile's existing MONITOR_ORDER to pre-check boxes"
}

@test "engine_precheck_menu_cancels_connection_on_empty_selection" {
  # ESC / closing the picker without choosing anything must abort (exit 0),
  # same as the profile selector's own ESC behavior.
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'exit 0'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "empty picker selection does not exit 0"
}

@test "engine_precheck_menu_maps_1_checked_to_single_and_2plus_to_span" {
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'MONITOR_MODE=single'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "1-checked path does not set MONITOR_MODE=single"
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'MONITOR_MODE=span'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "2+-checked path does not set MONITOR_MODE=span"
}

@test "engine_precheck_menu_never_persists_a_zero_monitor_selection" {
  # Unchecking every monitor must NOT call set_profile_key for MONITOR_MODE/
  # MONITOR_ORDER (would otherwise persist an unlaunchable state) — the code
  # only reaches those calls inside the _pm_n -eq 1 / -gt 1 branches.
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF '\"\$_pm_n\" -gt 1'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "no explicit _pm_n -gt 1 branch guarding the span persist"
}

@test "engine_precheck_menu_persists_selection_via_set_profile_key" {
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'set_profile_key \"\$ENV_FILE\"'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 6 ] || fail "expected at least 6 set_profile_key calls (mode/order-or-id, audio, usb, drive, clipboard), found $output"
}

@test "engine_precheck_menu_toggles_audio_independently_of_monitors" {
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'AUDIO_REDIRECT=\"\$_pm_audio\"'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "audio selection is not applied to AUDIO_REDIRECT in-memory"
}

# ============================================================================
# Peripheral toggle rows (usb-redirect-clipboard-windowrules change)
# ============================================================================

@test "engine_precheck_menu_has_usb_redirect_toggle_row" {
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF '_pm_uline'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "USB redirect toggle row missing"
}

@test "engine_precheck_menu_has_drive_redirect_toggle_row" {
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF '_pm_dline'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "drive redirect toggle row missing"
}

@test "engine_precheck_menu_has_clipboard_sync_toggle_row" {
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF '_pm_cline'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "clipboard sync toggle row missing"
}

@test "engine_precheck_menu_persists_peripheral_selections" {
  # USB_REDIRECT, DRIVE_REDIRECT, CLIPBOARD_SYNC must be persisted via
  # set_profile_key (same pattern as AUDIO_REDIRECT).
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'set_profile_key \"\$ENV_FILE\" USB_REDIRECT'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "USB_REDIRECT not persisted"
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'set_profile_key \"\$ENV_FILE\" DRIVE_REDIRECT'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "DRIVE_REDIRECT not persisted"
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'set_profile_key \"\$ENV_FILE\" CLIPBOARD_SYNC'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" != "0" ] || fail "CLIPBOARD_SYNC not persisted"
}

# ============================================================================
# monitor-layout-menu PR2b (S3, S6): annotated fallback menu lines
#
# Spec: openspec/changes/monitor-layout-menu/specs/screen-layout-menu/spec.md
# Requirement "Disposition visualization (S3, S6, S8)" — scenario "Fallback
# lines are annotated and inert": each wofi/walker monitor line carries its
# REAL spatial disposition (relative position word + coordinates), derived
# from the canonical model only, and selecting a line still toggles that
# monitor (mapping keyed off the composed line — byte-compatibility).
# ============================================================================

@test "engine_precheck_menu_annotates_lines_with_relative_position_and_coordinates" {
  # The loop must call the lib's pure position annotator, render the origin
  # as @(x,y), and render the resolution from the canonical w/h.
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF 'annotate_monitor_position \"\$_pm_json\"'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 1 ] || fail "menu loop does not call annotate_monitor_position on the canonical model"
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF '· \${_pm_mw}x\${_pm_mh} @('"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 1 ] || fail "monitor lines do not render resolution + origin @(x,y)"
}

@test "engine_precheck_menu_maps_position_key_through_msg_dictionaries" {
  # The position word must come from MSG_POS_* keys (i18n dictionaries are
  # the only text source) — 8 qualifier keys + center.
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -c 'MSG_POS_'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 9 ] || fail "expected MSG_POS_* mapping for all 9 position keys, found $output"
}

@test "engine_precheck_menu_keeps_line_to_id_mapping_on_annotated_line" {
  # Byte-compatibility invariant: selection maps the COMPOSED (annotated)
  # line back to its monitor id — only the rendered text changes; the
  # single/span decision code downstream is untouched.
  run bash -c "$(declare -f _precheck_block); REPO_ROOT='${REPO_ROOT}' _precheck_block | grep -cF '_pm_line_id[\"\$_pm_line\"]=\"\$_pm_id\"'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 1 ] || fail "_pm_line_id no longer keyed off the composed (annotated) line"
}

@test "i18n_dictionaries_define_identical_msg_key_sets" {
  # Both dictionaries must stay in lockstep — a missing pair blanks the
  # menu word (the engine falls back to its English default only when the
  # VARIABLE is unset, not when one dictionary drifts).
  run bash -c "diff <(grep -oE '^MSG_[A-Z_0-9]+' '${REPO_ROOT}/i18n/es.env') <(grep -oE '^MSG_[A-Z_0-9]+' '${REPO_ROOT}/i18n/en.env')"
  assert_success
}

@test "i18n_dictionaries_define_the_position_word_keys" {
  # monitor-layout-menu PR2b: the 9 MSG_POS_* pairs must exist in BOTH
  # dictionaries, exactly once each.
  local key
  for key in MSG_POS_LEFT MSG_POS_RIGHT MSG_POS_TOP MSG_POS_BOTTOM MSG_POS_CENTER \
             MSG_POS_TOP_LEFT MSG_POS_TOP_RIGHT MSG_POS_BOTTOM_LEFT MSG_POS_BOTTOM_RIGHT; do
    run grep -c "^${key}=" "${REPO_ROOT}/i18n/es.env"
    [ "$status" -eq 0 ] && [ "$output" = "1" ] || fail "es.env missing or duplicated: ${key}"
    run grep -c "^${key}=" "${REPO_ROOT}/i18n/en.env"
    [ "$status" -eq 0 ] && [ "$output" = "1" ] || fail "en.env missing or duplicated: ${key}"
  done
}

# ----------------------------------------------------------------------------
# Lib unit tests: annotate_monitor_position (pure — JSON + id in, position
# KEY + coordinates out, rc≠0 on absent id / unparsable geometry).
# ----------------------------------------------------------------------------

# Canonical-model fixtures (same shape get_monitors_json emits).
_anno_two_up() {
  printf '%s' '[{"id":"DP-5","desc":"DisplayPort DP-5","x":0,"y":0,"w":2560,"h":1440},{"id":"DP-6","desc":"DisplayPort DP-6","x":1920,"y":0,"w":1920,"h":1200}]'
}
_anno_three_across() {
  printf '%s' '[{"id":"A","desc":"A","x":0,"y":0,"w":1920,"h":1080},{"id":"B","desc":"B","x":1920,"y":0,"w":1920,"h":1080},{"id":"C","desc":"C","x":3840,"y":0,"w":1920,"h":1080}]'
}
_anno_single() {
  printf '%s' '[{"id":"DP-1","desc":"Panel DP-1","x":1920,"y":0,"w":2560,"h":1440}]'
}
_anno_l_shape() {
  printf '%s' '[{"id":"A","desc":"A","x":0,"y":0,"w":2560,"h":1440},{"id":"B","desc":"B","x":0,"y":1440,"w":2560,"h":1440},{"id":"C","desc":"C","x":1920,"y":0,"w":1920,"h":1080}]'
}
_anno_grid_2x2() {
  printf '%s' '[{"id":"A","desc":"A","x":0,"y":0,"w":1920,"h":1080},{"id":"B","desc":"B","x":0,"y":1080,"w":1920,"h":1080},{"id":"C","desc":"C","x":1920,"y":0,"w":1920,"h":1080},{"id":"D","desc":"D","x":1920,"y":1080,"w":1920,"h":1080}]'
}
_anno_middle_tie() {
  printf '%s' '[{"id":"A","desc":"A","x":0,"y":0,"w":1920,"h":1080},{"id":"B","desc":"B","x":1920,"y":0,"w":1920,"h":1080},{"id":"C","desc":"C","x":1920,"y":1080,"w":1920,"h":1080},{"id":"D","desc":"D","x":3840,"y":0,"w":1920,"h":1080}]'
}
_anno_stacked_pair() {
  printf '%s' '[{"id":"A","desc":"A","x":1920,"y":0,"w":1920,"h":1080},{"id":"B","desc":"B","x":1920,"y":1080,"w":1920,"h":1080}]'
}

@test "annotate_monitor_position_returns_left_right_for_side_by_side_set" {
  run annotate_monitor_position "$(_anno_two_up)" "DP-5"
  assert_success
  assert_output "left 0 0"
  run annotate_monitor_position "$(_anno_two_up)" "DP-6"
  assert_success
  assert_output "right 1920 0"
}

@test "annotate_monitor_position_returns_center_for_middle_of_three_across" {
  run annotate_monitor_position "$(_anno_three_across)" "B"
  assert_success
  assert_output "center 1920 0"
}

@test "annotate_monitor_position_returns_center_for_single_monitor" {
  run annotate_monitor_position "$(_anno_single)" "DP-1"
  assert_success
  assert_output "center 1920 0"
}

@test "annotate_monitor_position_returns_top_bottom_for_stacked_x_tie" {
  run annotate_monitor_position "$(_anno_stacked_pair)" "A"
  assert_success
  assert_output "top 1920 0"
  run annotate_monitor_position "$(_anno_stacked_pair)" "B"
  assert_success
  assert_output "bottom 1920 1080"
}

@test "annotate_monitor_position_combines_qualifiers_for_l_shape" {
  run annotate_monitor_position "$(_anno_l_shape)" "A"
  assert_success
  assert_output "top-left 0 0"
  run annotate_monitor_position "$(_anno_l_shape)" "B"
  assert_success
  assert_output "bottom-left 0 1440"
  run annotate_monitor_position "$(_anno_l_shape)" "C"
  assert_success
  assert_output "right 1920 0"
}

@test "annotate_monitor_position_names_all_four_corners_for_2x2_grid" {
  run annotate_monitor_position "$(_anno_grid_2x2)" "A"
  assert_success
  assert_output "top-left 0 0"
  run annotate_monitor_position "$(_anno_grid_2x2)" "B"
  assert_success
  assert_output "bottom-left 0 1080"
  run annotate_monitor_position "$(_anno_grid_2x2)" "C"
  assert_success
  assert_output "top-right 1920 0"
  run annotate_monitor_position "$(_anno_grid_2x2)" "D"
  assert_success
  assert_output "bottom-right 1920 1080"
}

@test "annotate_monitor_position_qualifies_middle_x_tie_as_top_bottom_only" {
  # B/C share a middle x (no left/right qualifier) but are stacked — the
  # bare top/bottom keys must still fire (x-tie rule).
  run annotate_monitor_position "$(_anno_middle_tie)" "B"
  assert_success
  assert_output "top 1920 0"
  run annotate_monitor_position "$(_anno_middle_tie)" "C"
  assert_success
  assert_output "bottom 1920 1080"
}

@test "annotate_monitor_position_fails_on_absent_id" {
  run annotate_monitor_position "$(_anno_two_up)" "DP-99"
  assert_failure
  [ -z "$output" ] || fail "expected no stdout on failure, got: $output"
  run annotate_monitor_position "$(_anno_single)" "DP-5"
  assert_failure
}

@test "annotate_monitor_position_fails_on_unparsable_or_ambiguous_geometry" {
  # Non-numeric geometry must not render garbage in the menu.
  run annotate_monitor_position '[{"id":"X","desc":"X","x":"zero","y":0,"w":1920,"h":1080}]' "X"
  assert_failure
  # Non-positive dimensions are unparsable for placement purposes.
  run annotate_monitor_position '[{"id":"X","desc":"X","x":0,"y":0,"w":0,"h":1080}]' "X"
  assert_failure
  # A duplicate id is ambiguous — refuse rather than guess.
  run annotate_monitor_position '[{"id":"X","desc":"X","x":0,"y":0,"w":1,"h":1},{"id":"X","desc":"X","x":1,"y":0,"w":1,"h":1}]' "X"
  assert_failure
  # Unparsable JSON (not an array) must fail, not crash.
  run annotate_monitor_position 'not-json' "X"
  assert_failure
}

@test "annotate_monitor_position_output_is_deterministic" {
  local first
  run annotate_monitor_position "$(_anno_grid_2x2)" "D"
  first="$output"
  run annotate_monitor_position "$(_anno_grid_2x2)" "D"
  assert_success
  assert_equal "$first" "$output"
}
