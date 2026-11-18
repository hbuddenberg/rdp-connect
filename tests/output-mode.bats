#!/usr/bin/env bats
# tests/output-mode.bats — monitor-layout-menu PR3-QS (T5b / S9): Output
# resolution control; L10 correction: the picker sizes the RDP WINDOW (new
# engine flag --set-rdp-size), the monitor modes stay as the picker's
# PRESET data and --set-monitor-mode remains a CLI power feature.
#
# Spec: openspec/changes/monitor-layout-menu/specs/screen-layout-menu/spec.md
#   Requirement: "Output resolution control (S9)"
#
# Scope of this suite: the LIB backend layer + the ENGINE flag surface.
# The QML contract pins live in tests/qs-contract.bats.
#
# PINNED BACKEND SYNTAXES (recorded per the change tasks):
#   - niri — SYNTAX PINNED via READ-ONLY help probes on this machine,
#     2026-11-17 (`niri msg output --help`, `niri msg output DP-1 mode
#     --help`; no IPC, no configuration touched):
#         Usage: niri msg output <OUTPUT> mode <MODE>
#         Arguments: <MODE> "Mode to set, or \"auto\" for automatic
#         selection."
#     → the wrapper emits argv:  msg output <name> mode <WxH[@Hz]>
#   - kde — `kscreen-doctor output.<name>.mode.<idx>`; <idx> is resolved
#     from the output's own parsed `Modes:` line (text probe, ANSI-stripped)
#     by EXACT WxH[@Hz] token match (the engine always passes the resolved
#     full token; the resolution is never guessed). `timeout 5` is MANDATORY
#     on every kscreen-doctor call (it can hang on a null config — same
#     discipline as detection/_monitors_kde).
#   - hypr — `hyprctl keyword monitor <name>,<WxH[@Hz]>,<x>x<y>,<scale>`
#     with position and scale composed from the canonical model
#     (get_monitors_json) so the mode change preserves the layout the map
#     drew. `keyword` is runtime-only: it never persists to hypr.conf
#     (spec S9: no destructive persistence).
#
# Data contract (documented here because this suite pins it):
#   get_output_modes_json → ONE JSON object
#     { "<output-id>": { "current": "<WxH@Hz>"|null,
#                        "modes":    ["<WxH@Hz>", ...] } }
#   - modes are the backend's OWN reported modes, verbatim WxH@Hz strings
#     where the backend reports strings (hypr availableModes, kde Modes:
#     line); niri reports numeric fields, so the string is composed as
#     WxH@<Hz> with Hz rounded at mHz precision (60 → "60"). niri 26.04
#     reports refresh_rate as an INTEGER in mHz (e.g. 60000); older niri
#     (≤25.x) reported Hz f64 (e.g. 60.0) — both compose identically
#     (values ≥1000 are already mHz → divided by 1000; smaller values are
#     Hz f64 → scaled+rounded).
#   - `current` is a member of `modes` when derivable (hypr: WxH-prefix +
#     Hz-numeric match against availableModes, falling back to the first
#     WxH-prefix match; niri 26.04: the TOP-LEVEL per-output `current_mode`
#     INDEX into the modes array — the modes array itself carries NO
#     is_current flag (L9-d, live-capture verified); kde: the `*` marker),
#     else null. niri current marking is INDEX-ONLY: an absent/null or
#     out-of-range index (e.g. a legacy ≤25.x payload) yields null — the
#     modes are still offered, only the picker highlight is lost.
#   - ACTIVE-only (S2): outputs excluded by the same predicate as the
#     monitor adapters (hypr disabled, kde disabled/mirrored) or without
#     modes are absent from the object.
#   - Unparsable/failed fetch → `{}` + rc 0, never an abort (WARN through
#     the normal pipeline where a message exists).
#
# Fixtures: the frozen hypr/niri fixtures do NOT carry modes/availableModes
# (frozen 2026-08-20 from a live probe; shared by other suites — MUST NOT be
# mutated), so this suite uses COPY-variant fixtures that add them:
#   hypr-monitors-modes.json, niri-outputs-modes.json.
# The kde text fixtures already carry the `Modes:` line and are used as-is.
# niri-outputs-modes.json mirrors the REAL niri 26.04 IPC shape (live
# capture 2026-11-17, read-only `niri msg --json outputs`): top-level
# `current_mode` index per output, modes array with width/height/
# refresh_rate(mHz int)/is_preferred and NO is_current, plus the new
# physical_size/is_custom_mode/vrr_* fields; the DP-7 zero-modes edge case
# (and its absent current_mode) is kept synthetic — it is what the fixture
# exists to cover.

load test_helper

setup() {
  # Scrub compositor state + caches + session hints (same discipline as
  # compositor-backends.bats — these tests may run on a live compositor
  # host).
  unset COMPOSITOR _PROBE_JSON_HYPR _PROBE_JSON_NIRI _PROBE_TEXT_KDE \
        _CANON_MONITORS _CANON_MODES _KDE_MODE_TSV _WIN_TOKEN
  unset NIRI_SOCKET HYPRLAND_INSTANCE_SIGNATURE XDG_CURRENT_DESKTOP
  unset KDE_FULL_SESSION KDE_SESSION_VERSION
}

# ---------------------------------------------------------------------------
# Fixture helpers
# ---------------------------------------------------------------------------

_hypr_modes_fixture()      { cat "${TESTS_DIR}/fixtures/compositor/hypr-monitors-modes.json"; }
_niri_modes_fixture()      { cat "${TESTS_DIR}/fixtures/compositor/niri-outputs-modes.json"; }
_kde_doctor_text()         { cat "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor.txt"; }
_kde_doctor_text_ansi()    { cat "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor-ansi.txt"; }

# Canonical single-monitor array for the hypr geometry-composition test
# (same shape _monitors_hypr emits; the dispatch reads get_monitors_json).
_canon_single_dp1() {
    printf '%s' '[{"id":"DP-1","desc":"Dell Inc. DELL U2417H","x":1920,"y":0,"w":2560,"h":1440,"scale":1.25,"ws_ref":null}]'
}

# _fakebin_setup — fake-binary dir on PATH (timeout(1) must exec a real
# file; function mocks are unusable on the `timeout 5 kscreen-doctor …`
# path). The fake kscreen-doctor serves the frozen fixture on `-o` and
# argv-captures every other invocation to setmode.cap (one arg per line is
# unnecessary: the emitted command is a single token).
_fakebin_setup() {
    FAKEBIN="${BATS_TEST_TMPDIR}/fakebin"
    mkdir -p "${FAKEBIN}"
    cat > "${FAKEBIN}/kscreen-doctor" <<FAKE_EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "-o" ]; then
  cat "${TESTS_DIR}/fixtures/compositor/kde-outputs-doctor.txt"
  exit 0
fi
printf '%s\n' "\$*" >> "${FAKEBIN}/setmode.cap"
exit 0
FAKE_EOF
    chmod +x "${FAKEBIN}/kscreen-doctor"
    export PATH="${FAKEBIN}:${PATH}"
    export TESTS_DIR FAKEBIN
}

# ============================================================================
# get_output_modes_json — data layer (S9: modes come from backend data)
# ============================================================================

@test "modes_hypr_lists_availableModes_with_current_marked" {
    COMPOSITOR=hypr
    _PROBE_JSON_HYPR="$(_hypr_modes_fixture)"
    run get_output_modes_json
    assert_success
    local modes_json="$output"   # each run below would clobber $output
    # Exactly the three ACTIVE outputs (DP-9 is disabled → excluded, S2).
    run jq -r 'keys | join(",")' <<< "$modes_json"
    [ "$output" = "DP-3,DP-7,DP-8" ]
    # Current mode: WxH-prefix + Hz-numeric match against availableModes
    # (3840x2160@59.94 vs refreshRate 59.939 → within tolerance).
    run jq -r '.["DP-3"].current' <<< "$modes_json"
    [ "$output" = "3840x2160@59.94" ]
    # Multi-candidate WxH (two 2560x1440@Hz entries) — Hz match wins
    # (119.998 → 119.99, NOT the 59.94 sibling).
    run jq -r '.["DP-8"].current' <<< "$modes_json"
    [ "$output" = "2560x1440@119.99" ]
    # Fallback: no Hz-numeric match (refreshRate 59.939 vs only 60.00 at
    # this WxH) → first WxH-prefix entry (documented degrade, still a real
    # backend mode).
    run jq -r '.["DP-7"].current' <<< "$modes_json"
    [ "$output" = "1920x1080@60.00" ]
    # Modes are the backend's verbatim availableModes (never invented).
    run jq -rc '.["DP-3"].modes' <<< "$modes_json"
    [ "$output" = '["3840x2160@59.94","2560x1440@59.94","1920x1080@60.00"]' ]
}

@test "modes_niri_composes_wxh_hz_from_numeric_modes" {
    COMPOSITOR=niri
    _PROBE_JSON_NIRI="$(_niri_modes_fixture)"
    run get_output_modes_json
    assert_success
    local modes_json="$output"   # each run below would clobber $output
    # DP-7 has zero modes → absent from the object (nothing to offer).
    run jq -r 'keys | join(",")' <<< "$modes_json"
    [ "$output" = "DP-3,DP-8" ]
    # Composition: WxH@Hz with Hz rounded at mHz precision (60.0 → "60",
    # 119.999 → "119.999", 59.94 → "59.94").
    run jq -rc '.["DP-3"].modes' <<< "$modes_json"
    [ "$output" = '["1920x1080@60","1280x720@59.94"]' ]
    run jq -rc '.["DP-8"].modes' <<< "$modes_json"
    [ "$output" = '["2560x1440@165","2560x1440@119.999"]' ]
    # Current marked via the TOP-LEVEL current_mode INDEX (L9-d: this niri
    # 26.04 carries NO per-mode is_current — the flag is gone from the IPC),
    # string-identical to a modes entry (picker highlight compares strings).
    # DP-3: current_mode 0 (first mode).
    run jq -r '.["DP-3"].current' <<< "$modes_json"
    [ "$output" = "1920x1080@60" ]
    # DP-8: current_mode 1 — a NON-ZERO index whose mode is not the
    # preferred one (mirrors the live capture: DP-2/DP-4 report preferred
    # mode 0 with current_mode 2).
    run jq -r '.["DP-8"].current' <<< "$modes_json"
    [ "$output" = "2560x1440@119.999" ]
}

@test "modes_niri_dedupes_collapsed_tokens_preserving_first_occurrence" {
    # L10 live finding: a real niri payload can carry mode objects that
    # compose to the SAME token (the live picker showed 3× "1920x1080@60")
    # — after the mHz rounding the entries collapse. The composed mode list
    # must be DEDUPED preserving FIRST-OCCURRENCE order; the current-mode
    # marker still resolves from the RAW index (its token string survives
    # the dedupe because the first occurrence of every distinct token is
    # kept).
    COMPOSITOR=niri
    _PROBE_JSON_NIRI='{ "DP-1": {
      "name": "DP-1", "make": "Dell Inc.", "model": "DELL U2417H", "serial": "X",
      "current_mode": 2,
      "modes": [
        { "width": 1920, "height": 1080, "refresh_rate": 60000, "is_preferred": true },
        { "width": 1280, "height": 720, "refresh_rate": 60000, "is_preferred": false },
        { "width": 1920, "height": 1080, "refresh_rate": 60000, "is_preferred": false },
        { "width": 1920, "height": 1080, "refresh_rate": 60000, "is_preferred": false }
      ],
      "logical": { "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1.0, "transform": "Normal" }
    } }'
    run get_output_modes_json
    assert_success
    local modes_json="$output"   # each run below would clobber $output
    # Deduped, first-occurrence order (the 3× "1920x1080@60" collapse to one).
    run jq -rc '.["DP-1"].modes' <<< "$modes_json"
    [ "$output" = '["1920x1080@60","1280x720@60"]' ]
    # current_mode 2 indexes the RAW array (a deduped-away duplicate); the
    # marker still resolves to its token string, which survives at the
    # first occurrence.
    run jq -r '.["DP-1"].current' <<< "$modes_json"
    [ "$output" = "1920x1080@60" ]
}

@test "modes_niri_legacy_hz_f64_shape_still_composes" {
    # Older niri (≤25.x IPC): refresh_rate as Hz f64 + per-mode is_current,
    # NO top-level current_mode. Modes must still compose (unit tolerance:
    # f64 < 1000 → Hz → scaled+rounded), but current marking is INDEX-ONLY
    # (L9-d) → null on this shape: the picker keeps its mode list and loses
    # only the highlight.
    COMPOSITOR=niri
    _PROBE_JSON_NIRI='{ "DP-1": {
      "name": "DP-1", "make": "Dell Inc.", "model": "DELL U2417H", "serial": "X",
      "modes": [
        { "width": 1920, "height": 1080, "refresh_rate": 60.0, "is_preferred": true, "is_current": true },
        { "width": 1280, "height": 720, "refresh_rate": 59.94, "is_preferred": false, "is_current": false }
      ],
      "logical": { "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1.0, "transform": "Normal" }
    } }'
    run get_output_modes_json
    assert_success
    local modes_json="$output"   # each run below would clobber $output
    run jq -rc '.["DP-1"].modes' <<< "$modes_json"
    [ "$output" = '["1920x1080@60","1280x720@59.94"]' ]
    # Index-only marking: no current_mode on a legacy payload → null
    # (the old is_current scan is gone — directed by L9-d).
    run jq -r '.["DP-1"].current' <<< "$modes_json"
    [ "$output" = "null" ]
}

@test "modes_kde_parses_frozen_modes_line_with_current_marker" {
    COMPOSITOR=kde
    _PROBE_TEXT_KDE="$(_kde_doctor_text)"
    run get_output_modes_json
    assert_success
    local modes_json="$output"   # each run below would clobber $output
    # Disabled eDP-1 excluded (S2 active-only); enabled DP-1/DP-2 present.
    run jq -r 'keys | join(",")' <<< "$modes_json"
    [ "$output" = "DP-1,DP-2" ]
    # Modes verbatim from the Modes: line (idx prefix and *!/markers
    # stripped); current = the *-marked token.
    run jq -rc '.["DP-1"].modes' <<< "$modes_json"
    [ "$output" = '["2560x1440@60.00","1920x1080@60.00"]' ]
    run jq -r '.["DP-1"].current' <<< "$modes_json"
    [ "$output" = "2560x1440@60.00" ]
    run jq -rc '.["DP-2"].modes' <<< "$modes_json"
    [ "$output" = '["1920x1200@60.00","1680x1050@60.00"]' ]
    run jq -r '.["DP-2"].current' <<< "$modes_json"
    [ "$output" = "1920x1200@60.00" ]
}

@test "modes_kde_parses_ansi_variant_via_strip_discipline" {
    COMPOSITOR=kde
    _PROBE_TEXT_KDE="$(_kde_doctor_text_ansi)"
    run get_output_modes_json
    assert_success
    local modes_json="$output"   # each run below would clobber $output
    run jq -r '.["DP-1"].current' <<< "$modes_json"
    [ "$output" = "2560x1440@60.00" ]
    run jq -rc '.["DP-1"].modes' <<< "$modes_json"
    [ "$output" = '["2560x1440@60.00","1920x1080@60.00"]' ]
}

@test "modes_degrade_to_empty_object_on_unparsable_data" {
    # Unparsable probe payload → `{}` + rc 0 under strict mode; never an
    # abort (same value-fallback discipline as the monitor adapters).
    run bash -c 'set -euo pipefail
        source "$1"
        COMPOSITOR=hypr
        hyprctl() { printf "not json at all"; }
        get_output_modes_json
        printf "|SURVIVED"' _ "${LIB_FILE}"
    [ "$status" -eq 0 ]
    [ "$output" = "{}|SURVIVED" ]
}

@test "modes_result_is_cached_like_canon_monitors" {
    # Cache-first (≤1 IPC per query type per run): a warm _CANON_MODES is
    # returned verbatim and NO CLI is consulted (tripwire CLIs fail hard).
    COMPOSITOR=hypr
    _CANON_MODES='{"SENTINEL":{"current":null,"modes":["1x1@1"]}}'
    hyprctl() { return 1; }
    niri()    { return 1; }
    run get_output_modes_json
    assert_success
    [ "$output" = '{"SENTINEL":{"current":null,"modes":["1x1@1"]}}' ]
}

@test "modes_absent_under_none_backend" {
    COMPOSITOR=none
    hyprctl() { return 1; }
    niri()    { return 1; }
    run get_output_modes_json
    assert_success
    [ "$output" = "{}" ]
}

# ============================================================================
# resolve_output_mode — pure validation (engine flag's stderr+exit-1 checks
# are structural pins in this suite; the LOGIC is exercised here, lib-level)
# ============================================================================

_modes_minimal() {
    printf '%s' '{"DP-1":{"current":"2560x1440@60.00","modes":["2560x1440@60.00","1920x1080@60.00","1920x1080@59.94"]}}'
}

@test "resolve_output_mode_exact_token_verbatim" {
    run resolve_output_mode "$(_modes_minimal)" "DP-1" "1920x1080@60.00"
    assert_success
    [ "$output" = "1920x1080@60.00" ]
}

@test "resolve_output_mode_unique_wxh_only_expands_to_full_token" {
    # No "@" → WxH-only match; exactly one candidate → the full token.
    run resolve_output_mode '{"DP-1":{"current":null,"modes":["2560x1440@60.00","1920x1080@60.00"]}}' "DP-1" "2560x1440"
    assert_success
    [ "$output" = "2560x1440@60.00" ]
}

@test "resolve_output_mode_rejects_ambiguous_wxh" {
    # Two Hz variants share the WxH → ambiguous → rc≠0, nothing printed.
    # ([ -z … ] instead of bats-assert's assert_empty — NOT in every
    # distro's bats-assert build; tests must not assume it.)
    run resolve_output_mode "$(_modes_minimal)" "DP-1" "1920x1080"
    assert_failure
    [ -z "$output" ]
}

@test "resolve_output_mode_rejects_unknown_output" {
    run resolve_output_mode "$(_modes_minimal)" "DP-9" "2560x1440@60.00"
    assert_failure
    [ -z "$output" ]
}

@test "resolve_output_mode_rejects_unknown_mode" {
    run resolve_output_mode "$(_modes_minimal)" "DP-1" "640x480@60.00"
    assert_failure
    [ -z "$output" ]
}

@test "resolve_output_mode_rejects_partial_hz_token" {
    # A token carrying "@" must match EXACTLY (no prefix guessing across Hz).
    run resolve_output_mode "$(_modes_minimal)" "DP-1" "1920x1080@59"
    assert_failure
    [ -z "$output" ]
}

@test "resolve_output_mode_rejects_empty_args" {
    run resolve_output_mode "" "DP-1" "2560x1440@60.00"
    assert_failure
    run resolve_output_mode "$(_modes_minimal)" "" "2560x1440@60.00"
    assert_failure
    run resolve_output_mode "$(_modes_minimal)" "DP-1" ""
    assert_failure
}

# ============================================================================
# dispatch_set_output_mode — per-backend argv capture + none noop
# ============================================================================

@test "set_mode_niri_argv_matches_pinned_syntax" {
    # Pinned (see header): niri msg output <OUTPUT> mode <MODE>
    COMPOSITOR=niri
    local cap="${BATS_TEST_TMPDIR}/argv.cap"
    : > "${cap}"
    niri() { local IFS=$'\037'; printf '%s\n' "$*" >> "${cap}"; }
    run dispatch_set_output_mode "DP-1" "1920x1080@60"
    assert_success
    [ "$(cat "${cap}")" = $'msg\037output\037DP-1\037mode\0371920x1080@60' ]
}

@test "set_mode_hypr_composes_keyword_with_canonical_geometry" {
    # hyprctl keyword monitor <name>,<mode>,<x>x<y>,<scale> — position and
    # scale come from the canonical model, never invented.
    COMPOSITOR=hypr
    _CANON_MONITORS="$(_canon_single_dp1)"
    local cap="${BATS_TEST_TMPDIR}/argv.cap"
    : > "${cap}"
    hyprctl() { local IFS=$'\037'; printf '%s\n' "$*" >> "${cap}"; }
    run dispatch_set_output_mode "DP-1" "2560x1440@60.00"
    assert_success
    [ "$(cat "${cap}")" = $'keyword\037monitor\037DP-1,2560x1440@60.00,1920x0,1.25' ]
}

@test "set_mode_hypr_warns_and_skips_when_output_absent_from_canonical" {
    COMPOSITOR=hypr
    _CANON_MONITORS='[]'
    local -a warn_lines=()
    local -a ipc_fired=()
    hyprctl() { ipc_fired+=("hyprctl:$*"); return 0; }
    log_event() { [[ "$1" == "WARN" ]] && warn_lines+=("$2"); return 0; }
    # Direct invocation (NOT bats `run`): the log_event mock mutates an
    # array, and `run` captures in a subshell where that state is lost
    # (same pattern as compositor-backends.bats::dispatch_noop_warn_under_none).
    # The dispatch is rc-0 by contract, so the direct call cannot trip set -e.
    dispatch_set_output_mode "DP-9" "640x480@60.00"
    [ "$?" = "0" ]
    [ "${#ipc_fired[@]}" = "0" ]
    [ "${#warn_lines[@]}" = "1" ]
}

@test "set_mode_kde_resolves_index_from_frozen_fixture" {
    # kscreen-doctor output.<name>.mode.<idx>; idx resolved by EXACT
    # WxH@Hz match against the output's parsed Modes: line (DP-1 mode
    # 1 = 1920x1080@60.00 in the fixture). The fake binary serves the -o
    # probe payload and argv-captures the SET invocation (timeout(1) must
    # exec a real file — see _fakebin_setup).
    COMPOSITOR=kde
    _fakebin_setup
    run dispatch_set_output_mode "DP-1" "1920x1080@60.00"
    assert_success
    [ -f "${FAKEBIN}/setmode.cap" ]
    [ "$(cat "${FAKEBIN}/setmode.cap")" = "output.DP-1.mode.1" ]
}

@test "set_mode_kde_resolves_index_from_wxh_only_token" {
    # The engine always passes a resolved full token; a direct WxH-only
    # caller still resolves (unique WxH in DP-2's list → mode 1).
    COMPOSITOR=kde
    _fakebin_setup
    run dispatch_set_output_mode "DP-2" "1680x1050"
    assert_success
    [ "$(cat "${FAKEBIN}/setmode.cap")" = "output.DP-2.mode.1" ]
}

@test "set_mode_kde_skips_when_mode_not_in_fixture" {
    # Unknown mode → WARN, NO kscreen-doctor SET invocation, rc 0
    # (spec S9: nothing destructive; the compositor is never asked).
    # Direct invocation (NOT bats `run`) — see the array-mock note above.
    COMPOSITOR=kde
    _fakebin_setup
    rm -f "${FAKEBIN}/setmode.cap"
    local -a warn_lines=()
    log_event() { [[ "$1" == "WARN" ]] && warn_lines+=("$2"); return 0; }
    dispatch_set_output_mode "DP-1" "640x480@60.00"
    [ "$?" = "0" ]
    [ ! -f "${FAKEBIN}/setmode.cap" ]
    [ "${#warn_lines[@]}" = "1" ]
}

@test "set_mode_none_noop_warns_without_ipc" {
    # Under COMPOSITOR=none: one WARN through the MSG pipeline, zero IPC,
    # rc 0 (dispatch-contract parity with the window-operation wrappers).
    # Direct invocation (NOT bats `run`) — see the array-mock note above.
    COMPOSITOR=none
    export MSG_DISPATCH_NOOP="TEST-MSG-MODE-NOOP"
    local -a warn_lines=()
    local -a ipc_fired=()
    hyprctl() { ipc_fired+=("hyprctl:$*"); return 0; }
    niri()    { ipc_fired+=("niri:$*");    return 0; }
    log_event() { [[ "$1" == "WARN" ]] && warn_lines+=("$2"); return 0; }
    dispatch_set_output_mode "DP-1" "2560x1440@60.00"
    [ "$?" = "0" ]
    [ "${#warn_lines[@]}" = "1" ]
    [ "${warn_lines[0]}" = "TEST-MSG-MODE-NOOP" ]
    [ "${#ipc_fired[@]}" = "0" ]
}

@test "set_mode_compositor_failure_does_not_abort" {
    # Documented-cosmetic dispatch class: a failing compositor CLI under
    # set -euo pipefail must not kill the caller (the compositor itself
    # rejects invalid modes and keeps the previous one — spec S9 degrade).
    run bash -c 'set -euo pipefail
        source "$1"
        COMPOSITOR=niri
        niri() { return 1; }
        dispatch_set_output_mode "DP-1" "1920x1080@60"
        printf "SURVIVED"' _ "${LIB_FILE}"
    [ "$status" -eq 0 ]
    [ "$output" = "SURVIVED" ]
}

# ============================================================================
# i18n — S9 warning pair (spec: "i18n warning key present in es/en")
# ============================================================================

@test "i18n_mode_set_failed_pair_present_in_es_and_en" {
    grep -qF 'MSG_MODE_SET_FAILED=' "${REPO_ROOT}/i18n/es.env" \
        || fail "MSG_MODE_SET_FAILED missing from i18n/es.env"
    grep -qF 'MSG_MODE_SET_FAILED=' "${REPO_ROOT}/i18n/en.env" \
        || fail "MSG_MODE_SET_FAILED missing from i18n/en.env"
    # Both dictionaries must carry a non-empty value for the key.
    grep -F 'MSG_MODE_SET_FAILED=' "${REPO_ROOT}/i18n/es.env" | grep -qv '=""'
    grep -F 'MSG_MODE_SET_FAILED=' "${REPO_ROOT}/i18n/en.env" | grep -qv '=""'
}

# ============================================================================
# Engine — structural anchors ONLY (the engine never executes in bats; the
# validation logic itself is pinned lib-level above)
# ============================================================================

ENGINE="${REPO_ROOT}/engine/rdp-connect"

# Slice the --set-monitor-mode early-exit block: from the `if` line to the
# first standalone `fi`. The start pattern (== "--set-monitor-mode") matches
# ONLY the block guard, never the --help line.
_setmon_block() {
    awk 'index($0, "== \"--set-monitor-mode\"") { inblk = 1 }
         inblk { print; if ($0 == "fi") exit }' "$ENGINE"
}

@test "engine_set_monitor_mode_block_validates_then_dispatches" {
    [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
    local block
    block="$(_setmon_block)"
    [ -n "$block" ] || fail "--set-monitor-mode early-exit block not found"
    # Usage error (no args) → stderr + exit 1 (--expand error style).
    grep -qF -- '--set-monitor-mode <pantalla> <WxH>[@<Hz>]' <<< "$block" \
        || fail "usage error line missing"
    grep -qF 'exit 1' <<< "$block" || fail "validation exit 1 missing"
    # Validation against the backend's REAL modes: unknown output and
    # unknown mode are distinct stderr errors, both exit 1.
    grep -qF 'pantalla desconocida' <<< "$block" || fail "unknown-output error missing"
    grep -qF 'modo desconocido' <<< "$block" || fail "unknown-mode error missing"
    grep -qF 'get_output_modes_json' <<< "$block" || fail "block does not source the backend modes"
    grep -qF 'resolve_output_mode' <<< "$block" || fail "block does not validate via resolve_output_mode"
    # Apply via the lib wrapper, then confirm + exit WITHOUT touching the
    # launch pipeline.
    grep -qF 'dispatch_set_output_mode' <<< "$block" || fail "block does not dispatch via the lib wrapper"
    grep -qF 'exit 0' <<< "$block" || fail "block does not exit 0 after dispatch"
    # Password-path isolation: NOTHING between validation and exit may sit
    # near the xfreerdp3 argv, and the block performs zero raw compositor
    # IPC (niri-api.bats::no_raw_compositor_ipc_in_engine enforces the
    # engine-wide invariant; these are block-local tripwires).
    grep -qF 'xfreerdp3' <<< "$block" && fail "xfreerdp3 referenced in the set-mode block"
    grep -qF 'hyprctl' <<< "$block" && fail "raw hyprctl in the set-mode block"
    grep -qF 'niri msg' <<< "$block" && fail "raw niri msg in the set-mode block"
    grep -qF 'kscreen-doctor' <<< "$block" && fail "raw kscreen-doctor in the set-mode block"
    return 0
}

@test "engine_data_file_extends_with_per_output_modes" {
    [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
    # The selector data file gains "modes" from get_output_modes_json, only
    # when a compositor backend is live (degraded none → {}).
    grep -qF 'get_output_modes_json' "$ENGINE" \
        || fail "engine never calls get_output_modes_json"
    grep -qF 'modes: $modes' "$ENGINE" \
        || fail "data-file jq write does not include the modes key"
    # Exactly ONE data-build call site (run_quickshell_selector) and exactly
    # ONE flag-validation call site (the --set-monitor-mode early block).
    # (Counted per assignment form: the raw name also appears in comments.)
    local n_data n_flag
    n_data=$(grep -cF 'modes_json=$(get_output_modes_json' "$ENGINE" || true)
    [ "$n_data" = "1" ] || fail "selector data build calls get_output_modes_json $n_data times (want exactly 1)"
    n_flag=$(grep -cF '_setmon_modes=$(get_output_modes_json' "$ENGINE" || true)
    [ "$n_flag" = "1" ] || fail "--set-monitor-mode block calls get_output_modes_json $n_flag times (want exactly 1)"
}

@test "engine_help_documents_set_monitor_mode" {
    [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
    # Documented in --help with the other monitor flags (styled flag token
    # from the help heredoc).
    grep -qF -- '--set-monitor-mode' "$ENGINE" \
        || fail "--set-monitor-mode absent from the engine"
    grep -qF '${C_FLAG}--set-monitor-mode${C_R}' "$ENGINE" \
        || fail "--set-monitor-mode not documented in the --help heredoc"
}

# ---------------------------------------------------------------------------
# L10 — engine --set-rdp-size flag surface (structural anchors ONLY, same
# style as the --set-monitor-mode anchors above; the window resolution
# logic itself rides the lib wrappers, unchanged here)
# ---------------------------------------------------------------------------

# Slice the --set-rdp-size early-exit block: from the `if` line to the
# first standalone `fi`. The start pattern (== "--set-rdp-size") matches
# ONLY the block guard, never the --help line.
_setsize_block() {
    awk 'index($0, "== \"--set-rdp-size\"") { inblk = 1 }
         inblk { print; if ($0 == "fi") exit }' "$ENGINE"
}

@test "engine_set_rdp_size_block_validates_then_resizes_window" {
    [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
    local block
    block="$(_setsize_block)"
    [ -n "$block" ] || fail "--set-rdp-size early-exit block not found"
    # Usage error (missing/bad WxH) → stderr + exit 1 (--expand error style).
    grep -qF -- 'Uso: rdp-connect --set-rdp-size <WxH> [perfil]' <<< "$block" \
        || fail "usage error line missing"
    # WxH integer allowlist (compute_expand_canvas spirit); plain WxH ONLY —
    # no @Hz (the RDP window size has no refresh rate).
    grep -qE '\^\[0-9\]\+x\[0-9\]\+\$' <<< "$block" \
        || fail "WxH integer-allowlist regex missing"
    grep -qF 'exit 1' <<< "$block" || fail "validation exit 1 missing"
    # Degraded backend: no compositor → distinct stderr error + exit 1
    # (no backend to place with).
    grep -qF '"${COMPOSITOR:-}" = "none"' <<< "$block" \
        || fail "COMPOSITOR=none guard missing"
    grep -qF 'sin compositor' <<< "$block" || fail "none-backend error missing"
    # Window resolution via the lib wrapper ONLY (compositor_find_window
    # matches app_id EQUALITY): the <perfil> path composes rdp-<perfil>;
    # the no-perfil path runs the exactly-one scan over the CANONICAL
    # profile names (window class = rdp-<profile>; zero matches → error,
    # several → error pointing at the <perfil> arg).
    grep -qF 'compositor_find_window' <<< "$block" \
        || fail "block does not resolve the window via compositor_find_window"
    grep -qF 'rdp-${SETSIZE_PROFILE}' <<< "$block" \
        || fail "perfil path does not compose the rdp-<perfil> class"
    grep -qF '$PROFILES_DIR' <<< "$block" \
        || fail "no-perfil path does not scan the canonical profile names"
    grep -qF 'ninguna ventana rdp-' <<< "$block" \
        || fail "no-active-session error missing"
    grep -qF 'varias sesiones RDP activas' <<< "$block" \
        || fail "ambiguous-session error missing"
    grep -qF 'no hay sesión activa para' <<< "$block" \
        || fail "perfil-not-found error missing"
    # Apply: WM_CLASS for the wrappers, float → resize with the parsed WxH
    # (NO move — resize happens in place), confirm + exit 0 WITHOUT touching
    # the launch pipeline.
    grep -qF 'WM_CLASS="$RDP_SIZE_CLASS"' <<< "$block" \
        || fail "WM_CLASS not set for the dispatch wrappers"
    grep -qF 'dispatch_float' <<< "$block" || fail "block does not dispatch_float"
    grep -qF 'dispatch_resize "$RDP_SIZE_W" "$RDP_SIZE_H"' <<< "$block" \
        || fail "block does not dispatch_resize with the parsed WxH"
    grep -qF 'exit 0' <<< "$block" || fail "block does not exit 0 after dispatch"
    if grep -qF 'dispatch_move' <<< "$block"; then
        fail "block must NOT move the window (L10: resize in place, position kept)"
    fi
    # Password-path isolation + zero raw compositor IPC (block-local
    # tripwires; the engine-wide invariant lives in niri-api.bats).
    if grep -qF 'xfreerdp3' <<< "$block"; then fail "xfreerdp3 referenced in the set-rdp-size block"; fi
    if grep -qF 'hyprctl' <<< "$block"; then fail "raw hyprctl in the set-rdp-size block"; fi
    if grep -qF 'niri msg' <<< "$block"; then fail "raw niri msg in the set-rdp-size block"; fi
    if grep -qF 'kscreen-doctor' <<< "$block"; then fail "raw kscreen-doctor in the set-rdp-size block"; fi
}

@test "engine_help_documents_set_rdp_size_next_to_set_monitor_mode" {
    [ -f "$ENGINE" ] || fail "engine/rdp-connect missing"
    grep -qF -- '--set-rdp-size' "$ENGINE" \
        || fail "--set-rdp-size absent from the engine"
    grep -qF '${C_FLAG}--set-rdp-size${C_R}' "$ENGINE" \
        || fail "--set-rdp-size not documented in the --help heredoc"
    # Adjacency: the new flag's help line follows --set-monitor-mode's
    # (documented "next to" the sibling power feature, L10).
    local line_mon line_size
    line_mon=$(grep -nF '${C_FLAG}--set-monitor-mode${C_R}' "$ENGINE" | head -n1 | cut -d: -f1)
    line_size=$(grep -nF '${C_FLAG}--set-rdp-size${C_R}' "$ENGINE" | head -n1 | cut -d: -f1)
    [ -n "$line_mon" ] && [ -n "$line_size" ] \
        || fail "help heredoc lines not found"
    [ "$line_size" -eq "$((line_mon + 1))" ] \
        || fail "--set-rdp-size help line is not adjacent to --set-monitor-mode (mon=$line_mon size=$line_size)"
}
