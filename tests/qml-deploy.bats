#!/usr/bin/env bats
# tests/qml-deploy.bats — monitor-layout-menu PR2b (T6): the installer must
# deliver the Quickshell UI.
#
# Spec: openspec/changes/monitor-layout-menu/specs/screen-layout-menu/spec.md
# Requirement "Installer deploys the Quickshell UI":
#   - "Deploy plus manifest entry" → ~/.config/rdp/ui/shell.qml exists with
#     mode 644 and the SHA-256 manifest lists it.
#   - "Smoke exercises the QML deployment" → the post-install smoke contains
#     a deployed-shell.qml presence check.
# (The spec's @test annotations name installer-backends.bats; this slice's
# delegated edit surfaces put the installer tests here instead — the scenario
# ids are preserved verbatim.)
#
# Two layers, mirroring the established patterns:
#   - STRUCTURAL greps on the installer's function bodies, awk-extracted the
#     same way precheck-menu extracts the engine's pre-connect block.
#   - One END-TO-END mini-check (spec scenario qml_deployed_and_manifest_listed):
#     deploy_files + run_smoke_test + write_manifest in a throwaway HOME
#     (setup_test_home discipline — no test touches the real HOME), asserting
#     the deployed tree, its mode, the manifest line, and the smoke output.
#     No package manager runs on this path, so no sudo spy is needed.

load test_helper

# _installer_fn <name> — print the body of function <name> from the installer
# (column-0 `<name>() {` up to the first column-0 `}`).
_installer_fn() {
  awk -v fn="$1" 'index($0, fn"() {") == 1, /^\}/' "${REPO_ROOT}/install-rdp-framework.sh"
}

SANDBOX_HOME=""

teardown() {
  if [ -n "${SANDBOX_HOME:-}" ] && [ -d "${SANDBOX_HOME}" ]; then
    rm -rf "${SANDBOX_HOME}"
  fi
  SANDBOX_HOME=""
}

# ============================================================================
# Structural: the deploy / manifest / smoke sections reference the QML
# ============================================================================

@test "installer_deploys_shellqml_to_config_ui_mode_644" {
  run bash -c "$(declare -f _installer_fn); REPO_ROOT='${REPO_ROOT}' _installer_fn deploy_files | grep -cE '^[[:space:]]+install -D -m 644 .*ui/shell\.qml.*/\.config/rdp/ui/shell\.qml$'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 1 ] || fail "deploy_files does not install ui/shell.qml → ~/.config/rdp/ui/shell.qml with mode 644"
  run bash -c "$(declare -f _installer_fn); REPO_ROOT='${REPO_ROOT}' _installer_fn deploy_files | grep -cF 'mkdir -p ~/.config/rdp/ui'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 1 ] || fail "deploy_files does not create ~/.config/rdp/ui"
}

@test "installer_manifest_lists_shellqml" {
  run bash -c "$(declare -f _installer_fn); REPO_ROOT='${REPO_ROOT}' _installer_fn write_manifest | grep -cF '.config/rdp/ui/shell.qml'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 1 ] || fail "write_manifest does not list .config/rdp/ui/shell.qml"
}

@test "installer_smoke_checks_deployed_shellqml" {
  run bash -c "$(declare -f _installer_fn); REPO_ROOT='${REPO_ROOT}' _installer_fn run_smoke_test | grep -cF '.config/rdp/ui/shell.qml'"
  [ "$status" -eq 0 ] || fail "grep failed"
  [ "$output" -ge 1 ] || fail "run_smoke_test has no deployed-shell.qml presence check"
}

# ============================================================================
# End-to-end: a real deploy+smoke+manifest run in a throwaway HOME
# ============================================================================

@test "qml_deployed_and_manifest_listed" {
  SANDBOX_HOME="$(mktemp -d "${BATS_TMPDIR}/qml-deploy.XXXXXX")"
  run bash -c '
    set -euo pipefail
    export HOME="'"${SANDBOX_HOME}"'"
    # shellcheck source=/dev/null
    source "'"${REPO_ROOT}"'/install-rdp-framework.sh"
    deploy_files
    run_smoke_test
    write_manifest
  '
  assert_success
  # Snapshot the child output NOW — every later `run` reassigns $output.
  local smoke_output="$output"
  [ -f "${SANDBOX_HOME}/.config/rdp/ui/shell.qml" ] || fail "deployed tree has no ui/shell.qml"
  [ "$(stat -c %a "${SANDBOX_HOME}/.config/rdp/ui/shell.qml")" = "644" ] \
    || fail "deployed shell.qml is not mode 644"
  run grep -cF '.config/rdp/ui/shell.qml' "${SANDBOX_HOME}/.local/state/rdp/manifest.sha256"
  [ "$status" -eq 0 ] || fail "manifest does not list the deployed shell.qml"
  [ "$output" = "1" ] || fail "manifest lists shell.qml ${output} times (expected 1)"
  [[ "$smoke_output" == *"ui/shell.qml"* ]] || fail "smoke output did not exercise the QML presence check"
}
