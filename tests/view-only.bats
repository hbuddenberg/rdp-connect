#!/usr/bin/env bats
# tests/view-only.bats — coverage for View-Only (Solo Ver) input shield and flag handling

load test_helper

setup() {
  setup_test_home
  mkdir -p "${HOME}/.config/rdp/i18n" "${HOME}/.config/rdp/profiles"
  cp "${REPO_ROOT}/i18n"/*.env "${HOME}/.config/rdp/i18n/"
}

@test "parse_env_safe_accepts_VIEW_ONLY" {
  local tmp _rc
  tmp="$(mktemp)"
  printf 'VIEW_ONLY=1\n' > "$tmp"
  parse_env_safe "$tmp" profile && _rc=0 || _rc=$?
  rm -f "$tmp"
  [ "$_rc" -eq 0 ] || fail "parse_env_safe rejected VIEW_ONLY=1 (rc=$_rc)"
  [ "${VIEW_ONLY:-}" = "1" ] || fail "VIEW_ONLY not assigned to '1'"
}

@test "engine_documents_view_only_options_in_help" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  run "$engine" --help
  assert_success
  assert_output --partial "--toggle-view-only"
  assert_output --partial "--view-only"
}

@test "compositor_get_focused_window_niri" {
  COMPOSITOR=niri
  niri() {
    printf '{"id": 42, "app_id": "rdp-test-session", "title": "FreeRDP"}'
  }
  local out
  out="$(compositor_get_focused_window)"
  [ "$out" = "rdp-test-session" ] || fail "expected rdp-test-session, got '$out'"
}

@test "compositor_get_focused_window_hypr" {
  COMPOSITOR=hypr
  hyprctl() {
    printf '{"class": "rdp-smartbots", "title": "FreeRDP"}'
  }
  local out
  out="$(compositor_get_focused_window)"
  [ "$out" = "rdp-smartbots" ] || fail "expected rdp-smartbots, got '$out'"
}

@test "compositor_get_focused_window_none" {
  COMPOSITOR=none
  local out
  out="$(compositor_get_focused_window)"
  [ -z "$out" ] || fail "expected empty string under none, got '$out'"
}

@test "toggle_view_only_handles_no_active_session_without_aborting" {
  local engine="${REPO_ROOT}/engine/rdp-connect"
  COMPOSITOR=none
  notify-send() { :; }
  run "$engine" --toggle-view-only
  assert_success
}
