# shellcheck shell=bash
# rdp-common.bash — pure-function library sourced by engine/rdp-connect
# and by the install-time smoke test (parser probe).
#
# This file is sourced, not executed. Functions are added incrementally per
# the baseline-hardening plan (see openspec/changes/baseline-hardening/):
#
#   parse_env_safe      — T1.2 (F3 hardened profile/i18n parser with allowlist)
#   compute_pid_path    — T1.4 (F5 uid-private PID path under XDG_RUNTIME_DIR)
#   compute_dpi_flags   — T2.1 (F1 jq-native HiDPI scale math)
#   build_mon_flags     — T2.2 (F8 array-based monitor flags)
#   require_cmd         — T2.2 (F6 startup dependency preflight)
#
# T1.1 ships ONLY the allowlist declaration, the _reject error reporter,
# and stub functions. The engine in T1.1 still defines its inline parse_env_safe
# (verbatim extraction); the lib is deployed but not yet sourced by the engine.
# T1.2 implements parse_env_safe in this file and flips the engine to source it.

# ---------------------------------------------------------------------------
# F3 — Profile key allowlist
# ---------------------------------------------------------------------------
# Keys accepted in profile files (~/.config/rdp/profiles/*.env). Any key
# outside this set is rejected by parse_env_safe before any assignment.
# Mode 'i18n' accepts keys matching the MSG_* prefix instead.
#
# `declare -gA` (global associative array) instead of `declare -A`: when this
# file is sourced at top level (engine L45) the two forms are equivalent.
# When sourced inside a function context (bats `load` chains: every tests/*.bats
# `load test_helper` -> test_helper.bash `source "$LIB_FILE"` happens inside a
# bats-injected function frame), plain `declare -A` would scope the array
# LOCALLY to that frame and the allowlist would be empty by the time @test
# bodies run. `-g` forces global scope regardless of the source depth.
declare -gA _PROFILE_KEYS=(
  [HOST]=1
  [USER_RDP]=1
  [PASS_RDP]=1
  [DOMAIN]=1
  [VPN_CHECK]=1
  [PREFERRED_WS]=1
  [LANG_OVERRIDE]=1
  [AUDIO_REDIRECT]=1
  [MONITOR_MODE]=1
  [MONITOR_ID]=1
  [MONITORS]=1
  [MONITOR_ORDER]=1
  [DYNAMIC_RESOLUTION]=1
  [CLIENT]=1
  [USB_REDIRECT]=1
  [USB_DEVICE_IDS]=1
  [DRIVE_REDIRECT]=1
  [SHARE_DIR]=1
  [CLIPBOARD_SYNC]=1
  [WEBCAM_REDIRECT]=1
  [DISABLE_DPI]=1
  [FULLSCREEN]=1
  [SMART_SIZING]=1
  [RDP_SIZE]=1
  [RDP_FIT]=1
  [VIEW_ONLY]=1
  [IGNORE_SUPER]=1
)

# ---------------------------------------------------------------------------
# F3 — Error reporter for parse_env_safe
# ---------------------------------------------------------------------------
# Emits 'parse_env_safe: <file>:<lineno>: <reason>' to stderr so callers and
# users can locate the offending line in the source profile/i18n file.
_reject() {
  printf 'parse_env_safe: %s:%d: %s\n' "$1" "$2" "$3" >&2
}

# ---------------------------------------------------------------------------
# F3 — Hardened profile/i18n parser
# ---------------------------------------------------------------------------
# parse_env_safe <file> [profile|i18n]
#
# Parses a KEY=value env file line-by-line and assigns allowlisted keys via
# `printf -v`. Never sources, evals, or execs file content. Returns 0 on
# success, 1 on the first rejected line (with a 'parse_env_safe: <file>:<line>:
# <reason>' diagnostic on stderr).
#
# Mode 'profile' (default): only the seven keys in _PROFILE_KEYS are accepted.
# Mode 'i18n': only keys matching the MSG_* prefix are accepted.
#
# Value normalization by leading character:
#   double-quote  → strip outer quotes; interior '#' preserved verbatim;
#                   tolerate trailing whitespace + optional `# comment` after
#                   the closing quote (T2.4: also tolerates CRLF line endings).
#   single-quote  → same as double-quote.
#   unquoted      → strip trailing ' # comment' (whitespace-then-#), trim ws.
#
# CRLF tolerance (T2.4): a trailing `\r` left by Windows-style `\r\n` line
# endings is stripped at the top of the loop, BEFORE any value inspection.
# Without this, `VPN_CHECK=""\r` was misreported as "unterminated quote".
#
# Augmentation beyond design.md (per task T1.2 prompt): an unquoted value
# containing '#' WITHOUT preceding whitespace (e.g. `KEY=value# x`) is
# rejected — it is ambiguous (typo'ed comment delimiter or leaky quote) and
# silently truncating it to `value#` would corrupt the data. Forces the user
# to be explicit. See apply-progress T1.2 deviations note.
#
# T2.4 diagnostic improvement: unterminated quotes and unexpected trailing
# content both include a 40-char sanitized preview of the offending raw value
# so users can see invisible whitespace / CRLF / stray characters.
parse_env_safe() {
  local file="$1" mode="${2:-profile}" line key raw value lineno=0 q rest closing_part tail
  # shellcheck disable=SC2094  # _reject writes stderr only; $file is read-only input
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno+1))
    # T2.4: strip a trailing CR left by CRLF line endings (Windows-edited or
    # clipboard-mangled profiles). `read -r` on Linux splits on LF only, so a
    # CRLF file leaves a literal \r at the end of `line`. Without this strip,
    # `VPN_CHECK=""\r` failed the old "raw ends with quote" check and was
    # misreported as "unterminated quote".
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"              # trim leading whitespace
    [[ -z "$line" || "$line" == \#* ]] && continue       # blank / full-line comment
    [[ "$line" != *=* ]] && { _reject "$file" "$lineno" "no '=' delimiter"; return 1; }
    key="${line%%=*}"; raw="${line#*=}"                  # split on FIRST '=' → preserves '=' in passwords
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || { _reject "$file" "$lineno" "invalid key '$key'"; return 1; }
    # allowlist BEFORE any assignment (spec: "no printf -v on unknown keys")
    # NOTE: `-v` (is-set) test, NOT `${arr[$k]}` — under `set -u` a missing assoc
    # key raises "unbound variable" before `[[ -n ]]` can return false. Verified
    # in design and re-verified by tests/parser-probe.sh (runs under `set -u`).
    case "$mode" in
      profile) [[ -v _PROFILE_KEYS[$key] || "$key" =~ ^MONITOR_[0-9]+$ ]] || { _reject "$file" "$lineno" "rejected key '$key'"; return 1; } ;;
      i18n)    [[ "$key" == MSG_* ]]         || { _reject "$file" "$lineno" "rejected i18n key '$key'"; return 1; } ;;
      *)        _reject "$file" "$lineno" "unknown mode '$mode'"; return 1 ;;
    esac
    # value normalization by leading char
    if   [[ "$raw" == \"* ]]; then q=\"                  # double-quoted
    elif [[ "$raw" == \'* ]]; then q=\'                  # single-quoted
    else q=                                              # unquoted
    fi
    if [[ -n "$q" ]]; then
      # T2.4: quoted-value handling. The OLD logic required `raw` to END with
      # the quote char, which misrejected legitimately-terminated values that
      # had trailing whitespace, a CRLF, or an inline `# comment` after the
      # closing quote — all reported as the misleading "unterminated quote".
      #
      # New approach: find the FIRST closing quote (so a '#' inside the quoted
      # value like PASS_RDP="p# x" is preserved verbatim), then validate that
      # whatever FOLLOWS the closing quote is empty, whitespace-only, or
      # whitespace + `# comment`. Anything else is rejected with a clearer
      # message naming the offending tail.
      rest="${raw:1}"                                    # raw minus the leading quote
      closing_part="${rest%%"$q"*}"                      # text before the first closing quote
      if [[ "$closing_part" == "$rest" ]]; then
        # No closing quote anywhere on the line → genuinely unterminated.
        # Include a 40-char sanitized preview of the raw value so the user can
        # SEE what's wrong (invisible whitespace / CRLF is otherwise hidden).
        _reject "$file" "$lineno" "unterminated quote (raw: '${raw:0:40}')"
        return 1
      fi
      value="$closing_part"
      tail="${rest#*"$q"}"                               # what follows the first closing quote
      # tail MUST be empty, whitespace-only, or whitespace + `# comment`.
      if [[ -n "$tail" && ! "$tail" =~ ^[[:space:]]*(#.*)?$ ]]; then
        _reject "$file" "$lineno" "unexpected content after closing quote: '${tail:0:40}'"
        return 1
      fi
    else
      # augmentation: reject unquoted '#' without preceding whitespace
      if [[ "$raw" == *#* && "$raw" != *[[:space:]]#* ]]; then
        _reject "$file" "$lineno" "unquoted value contains '#' without preceding whitespace (quote the value or add whitespace before the comment)"
        return 1
      fi
      value="${raw%%[[:space:]]#*}"                      # strip unquoted inline comment (ws + '#')
      value="${value%"${value##*[![:space:]]}"}"         # trim trailing whitespace
    fi
    printf -v "$key" '%s' "$value"                       # key is charset+allowlist validated; format is literal %s → no execution of profile content
  done < "$file"
}

# ---------------------------------------------------------------------------
# T2.1 — Post-parse whitespace trim for network-identifier fields
# ---------------------------------------------------------------------------
# trim_profile_fields
#
# Mutates the 5 network-identifier fields IN PLACE via printf -v: HOST,
# VPN_CHECK, DOMAIN, PREFERRED_WS, LANG_OVERRIDE. Uses the parameter-expansion
# trim idiom (no subshell, no set -e trap). NEVER touches PASS_RDP or
# USER_RDP — credentials MAY legally contain surrounding whitespace; the
# allowlist (5 trimmed, 2 excluded) is enforced by the loop list, NOT by
# conditional logic, so an accidental widening is impossible without editing
# this function (security-critical invariant — see engine-security spec).
#
# Caller contract: the 5 globals MUST already be set (by parse_env_safe or
# pre-init). The function does NOT take arguments and returns nothing.
#
# Extraction provenance: verbatim lift of engine/rdp-connect L178-186 (the
# `for _field in HOST VPN_CHECK DOMAIN PREFERRED_WS LANG_OVERRIDE` block).
# Parity is reverified by tests/vpn-trim.bats::trim_profile_fields_byte_identical_on_fixtures
# and by tests/engine-security.bats::trim_allowlist_is_five_trimmed_two_excluded.
trim_profile_fields() {
  local _field _val
  for _field in HOST VPN_CHECK DOMAIN PREFERRED_WS LANG_OVERRIDE; do
    # shellcheck disable=SC2229  # dynamic var name; values come from parse_env_safe allowlist
    _val="${!_field}"
    _val="${_val#"${_val%%[![:space:]]*}"}"   # strip leading whitespace
    _val="${_val%"${_val##*[![:space:]]}"}"   # strip trailing whitespace
    # shellcheck disable=SC2229  # see above
    printf -v "$_field" '%s' "$_val"          # indirect write to global
  done
}

# ---------------------------------------------------------------------------
# T3.1 — Per-session error extractor (lifted from engine cleanup() trap)
# ---------------------------------------------------------------------------
# extract_session_error <log_file> <pid>
#
# Outputs the LAST line written by <pid>'s session that matches
# /error|failed|status|connect/ (case-insensitive), scanning FORWARD from
# <pid>'s SESSION_START marker. Empty output if no marker exists for <pid>
# (legacy log), no matching line exists in this session, or <log_file> is
# missing/unreadable. PID matching is prefix-safe: pid=222 does NOT match a
# marker for pid=2222 (the `([^0-9]|$)` anchor demands a non-digit or EOL
# immediately after the pid digits).
#
# Pure text transformation over a file — NO external state, NO side effects,
# NO notify-send, NO exit. Safe to unit-test directly.
#
# Caller contract (engine cleanup trap):
#   LAST_ERROR="$(extract_session_error "$LOG_FILE" "$$")"
# The caller is responsible for the empty-output fallback message; this fn
# just returns the matched line (or empty).
#
# Extraction provenance: verbatim lift of engine/rdp-connect cleanup() awk
# extractor (engine L249-253 pre-T3.1). The file-existence guard moved INTO
# this fn; the engine's old `[ -n "${START_TIME:-}" ]` defensive guard is
# dropped at the call site (the EXIT trap registers AFTER START_TIME is
# assigned at engine L192, so the guard is statically true at every cleanup
# invocation). Parity is reverified by
# tests/cleanup-session.bats::extract_session_error_byte_identical_on_fixtures
# and the 4 fixture-driven @test blocks in that file.
#
# No associative arrays are declared here — the T2.5 `declare -gA` fix does
# NOT apply (only `local` scalars). Sourcing this fn from both top-level
# (engine) and function-context (bats `load` chain) is safe by construction.
extract_session_error() {
  local log_file="$1" pid="$2"
  [[ -f "$log_file" ]] || return 0
  # shellcheck disable=SC2012  # awk is the canonical line-scan here; $(<file) does not stream
  awk -v pid="$pid" '
    $0 ~ /\[SESSION_START\]/ && $0 ~ "pid="pid"([^0-9]|$)" { found=1; next }
    found && tolower($0) ~ /error|failed|status|connect/ { last=$0 }
    END { if (last) print last }
  ' "$log_file" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# F5 — uid-private PID path under XDG_RUNTIME_DIR
# ---------------------------------------------------------------------------
# compute_pid_path <profile>
#
# Returns the per-profile, uid-private lockfile path. Resolves to
#   /run/user/<uid>/rdp-<profile>-<uid>.pid   when XDG_RUNTIME_DIR is set
#   /tmp/rdp-<profile>-<uid>.pid              on the fallback (uid suffix
#                                              STILL present so two users on
#                                              the same host cannot collide).
# XDG_RUNTIME_DIR is 0700 and per-user on systemd distros; using it removes
# the symlink/DoS vector the legacy /tmp/rdp-<profile>.pid path exposed.
compute_pid_path() {
  printf '%s/rdp-%s-%s.pid' "${XDG_RUNTIME_DIR:-/tmp}" "$1" "$(id -u)"
}

# ---------------------------------------------------------------------------
# F1 — jq-native HiDPI scale math (replaces bc + python3)
# ---------------------------------------------------------------------------
# compute_dpi_flags
#
# Reads `.[0].scale` from `hyprctl monitors -j` via a SINGLE jq invocation and
# sets three globals:
#   DPI_FLAGS   — bash array, empty under 100%, else (/scale-desktop:N)
#   IS_HIDPI    — "1" if scale > 1, else "0"
#   SCALE_PCT   — integer percentage (e.g. 150 for scale 1.5)
#
# Null / missing / non-numeric / malformed-JSON scale → IS_HIDPI=0 SCALE_PCT=100
# with a WARN log line naming the unparsable value. The engine MUST NOT abort
# on a scale-parse failure (spec: "Safe fallback when scale cannot be determined").
#
# jq notes:
#   - `tonumber` on null/missing/non-numeric throws → caught by `try/catch` →
#     lands in the WARN fallback branch. This is deliberately NOT using jq's `//`
#     alternative operator, which would silently substitute for null/missing and
#     mask the very "unparsable" case the spec requires to emit a WARN.
#   - `$n*100|round` produces the integer percentage without bc or python3.
compute_dpi_flags() {
  local raw scale_valid out
  IS_HIDPI=0
  SCALE_PCT=100
  DPI_FLAGS=()
  
  # Respect DISABLE_DPI profile option
  if [[ "${DISABLE_DPI:-0}" == "1" ]]; then
    log_event "INFO" "DPI scaling disabled by profile (DISABLE_DPI=1)"
    return 0
  fi
  
  out=$(get_dpi_scale | jq -r '
      .[0].scale as $raw
    | (try ($raw | tonumber) catch null) as $n
    | if $n == null then "0\t100\tinvalid\t\($raw)"
      else (if $n > 1 then "1" else "0" end)
        + "\t" + (($n * 100) | round | tostring)
        + "\tvalid\t\($raw)"
      end
  ' 2>/dev/null) || out=""
  IFS=$'\t' read -r IS_HIDPI SCALE_PCT scale_valid raw <<<"$out"
  if [[ "$scale_valid" != "valid" ]]; then
    IS_HIDPI=0
    SCALE_PCT=100
    log_event "WARN" "unparsable monitor scale '${raw:-<missing>}'; defaulting to 100%"
  elif [[ "$IS_HIDPI" == "1" ]]; then
    # shellcheck disable=SC2034  # DPI_FLAGS consumed by engine/rdp-connect (sourced lib pattern)
    DPI_FLAGS=("/scale-desktop:${SCALE_PCT}")
    log_event "INFO" "HiDPI scale ${raw} -> /scale-desktop:${SCALE_PCT}."
  fi
}

# ---------------------------------------------------------------------------
# compute_expand_canvas — expand-mode canvas over the canonical monitor model
# (compositor-aware PR3, tasks 3.2/3.3)
# ---------------------------------------------------------------------------
# compute_expand_canvas <canonical_monitors_json> <selected_ids_csv>
#
# Pure: no IPC — the canonical JSON arrives already LOGICAL (span-mode math
# shared with --span; the /scale physical→logical conversion lives ONLY in
# _monitors_hypr). Sets globals consumed by the engine's --expand block:
#   EXPAND_W / EXPAND_H    Σ .w / max .h over the SELECTED monitors
#   EXPAND_X / EXPAND_Y    min .x / min .y over the SELECTED monitors
#   EXPAND_ANCHOR_ID/X/Y   the selected monitor with min x (tiebreak min y)
#                          — it hosts the canvas origin: under niri positions
#                          are monitor-view-local (D8 live gate, openspec
#                          compositor-aware checklist.md), so the engine moves
#                          the window onto this output first and then offsets
#                          the origin by this monitor's own origin; under hypr
#                          movewindowpixel is global-logical and the engine
#                          uses EXPAND_X/Y directly.
# Selector tokens match via (.id | tostring): hypr numeric ids AND niri
# output names (strings) both work. One jq invocation emits the 7 values
# tab-separated; a single read parses them.
# rc≠0 (globals untouched) on: empty CSV, no token matching a monitor, or
# null/unparsable geometry — the caller prints its existing canvas error.
# Strict-mode safe (set -euo pipefail): jq's rc is captured with || return 1,
# never masked with a cosmetic guard; nothing here is ever interpreted as
# shell code (argv tokens and jq --arg only).
compute_expand_canvas() {
  local mon_json="$1" ids_csv="$2" row
  row=$(printf '%s' "$mon_json" | jq -r --arg ids "$ids_csv" '
    [ $ids | split(",") | map(gsub("^\\s+|\\s+$"; ""))[] | select(length > 0) ] as $sel
    | if ($sel | length) == 0 then error("expand: empty monitor selection") else . end
    | [ .[] | select((.id | tostring) as $i | $sel | index($i)) ] as $m
    | if ($m | length) == 0 then error("expand: no monitor matches the selection") else . end
    | ($m | sort_by(.x, .y) | .[0]) as $a
    | [ ($m | map(.w) | add),
        ($m | map(.h) | max),
        ($m | map(.x) | min),
        ($m | map(.y) | min),
        ($a.id | tostring),
        ($a.x),
        ($a.y) ]
    | @tsv' 2>/dev/null) || return 1
  [ -n "$row" ] || return 1
  local w h x y anchor_id anchor_x anchor_y v
  IFS=$'\t' read -r w h x y anchor_id anchor_x anchor_y <<< "$row" || return 1
  # "null" (or any non-integer) geometry from jq must REJECT, never fall
  # through as a bogus coordinate: a strict allowlist, same spirit as
  # parse_env_safe — only clean integers reach the globals.
  for v in "$w" "$h" "$x" "$y" "$anchor_x" "$anchor_y"; do
    [[ "$v" =~ ^-?[0-9]+$ ]] || return 1
  done
  [[ -n "$anchor_id" && "$anchor_id" != "null" ]] || return 1
  # shellcheck disable=SC2034  # EXPAND_* consumed by engine/rdp-connect --expand (sourced lib pattern)
  EXPAND_W="$w" EXPAND_H="$h" EXPAND_X="$x" EXPAND_Y="$y" \
    EXPAND_ANCHOR_ID="$anchor_id" EXPAND_ANCHOR_X="$anchor_x" EXPAND_ANCHOR_Y="$anchor_y"
  return 0
}

# ---------------------------------------------------------------------------
# F6 — require_cmd: startup dependency preflight
# ---------------------------------------------------------------------------
# require_cmd <name> [pkg_hint]
#
# Exits 127 with a clear message if <name> is not on PATH. The optional
# pkg_hint names the package the user should install. Called by the engine
# at startup — before any profile is loaded — so a missing binary never
# reaches a credential-adjacent code path.
require_cmd() {
  local cmd="$1" pkg="${2:-$1}"
  if ! command -v "$cmd" &>/dev/null; then
    printf 'missing required command: %s (install via your package manager, e.g. %s)\n' \
      "$cmd" "$pkg" >&2
    exit 127
  fi
}

# ---------------------------------------------------------------------------
# F8 — build_mon_flags: array-based monitor flags
# ---------------------------------------------------------------------------
# build_mon_flags <count> <ids>
#
# Sets MON_FLAGS[] as a bash array:
#   count > 1 → ("/multimon" "/monitors:<ids>")
#   count ≤ 1 → ("/f")
# Always initializes the array (never unset) so "${MON_FLAGS[@]-}" expands
# cleanly under set -u.
build_mon_flags() {
  local count="$1" ids="$2"
  MON_FLAGS=()
  local fs_flag=()
  [ "${FULLSCREEN:-1}" = "1" ] && fs_flag=("/f")
  if [ "$count" -gt 1 ]; then
    MON_FLAGS=("/multimon" "/monitors:$ids" "${fs_flag[@]}" "+dynamic-resolution")
  else
    # shellcheck disable=SC2034  # MON_FLAGS consumed by engine/rdp-connect (sourced lib pattern)
    MON_FLAGS=("${fs_flag[@]}" "+dynamic-resolution")
  fi
}

# ---------------------------------------------------------------------------
# apply_smart_sizing_anchor — single-mode smart-sizing canvas anchor
# ---------------------------------------------------------------------------
# apply_smart_sizing_anchor <mode> <canonical_monitors_json> [target_token]
#
# FreeRDP 3 (SDL and X11 clients) skips its "update size to monitor" step
# while SmartSizing is on and the launch carries no /size: — the session
# stays at the client's default 1024x768 stretched to the fullscreen window.
# In single mode with smart-sizing active and no explicit canvas
# (MONITOR_<id> cap, niri RDP_SIZE), this anchors /size:<WxH> to the TARGET
# monitor's NATIVE PHYSICAL resolution: logical w/h multiplied by the
# monitor's scale. Multiplication only — the physical->logical /scale
# conversion lives ONLY in _monitors_hypr (spec compositor-backends,
# guarded by niri-api.bats::scale_conversion_only_in_hypr_adapter).
#
# Globals read:  MON_FLAGS, EXTRA_FLAGS (engine-populated arrays)
# Globals set:   MON_FLAGS (success: "/size:<WxH>" prepended, rest kept in
#                order) or EXTRA_FLAGS (degrade: every /smart-sizing element
#                removed, others kept in order)
#
# No-op (rc 0, arrays untouched, nothing logged) unless ALL hold:
#   mode == "single"
#   EXTRA_FLAGS has an element matching ^/smart-sizing(:|$)
#   MON_FLAGS has no element matching ^/size:
#
# Target selection over the canonical model
# ([{id,desc,x,y,w,h,scale,ws_ref}], LOGICAL px) — same precedence as the
# engine's single-mode lookup: (.id|tostring)==token, then .desc==token,
# then case-insensitive desc substring; token empty or unmatched -> .[0]
# (the monitor compute_dpi_flags reads its scale from).
#
# Degrade (empty/invalid JSON, no usable w/h, unparsable answer): one WARN
# (smart-sizing omitted, +dynamic-resolution kept), /smart-sizing removed
# from EXTRA_FLAGS, MON_FLAGS untouched, rc 0. Safe under set -euo pipefail
# — never aborts the launch.
#
# Behavioral coverage: tests/smart-sizing-anchor.bats (anchor + degrade +
# preservation + engine wiring structural test).
apply_smart_sizing_anchor() {
  local mode="$1" mon_json="$2" token="${3:-}" f row
  [ "$mode" = "single" ] || return 0
  # Guard: smart-sizing must be active and no /size: anchor may exist yet
  # (an explicit MONITOR_<id> cap or the niri RDP_SIZE branch already won).
  local has_ss=0 has_size=0
  for f in "${EXTRA_FLAGS[@]}"; do
    if [[ "$f" =~ ^/smart-sizing(:|$) ]]; then has_ss=1; fi
  done
  if [ "$has_ss" = "0" ]; then return 0; fi
  for f in "${MON_FLAGS[@]}"; do
    if [[ "$f" =~ ^/size: ]]; then has_size=1; fi
  done
  if [ "$has_size" = "1" ]; then return 0; fi
  # One jq pass: resolve the target row (id -> desc -> desc substring, then
  # .[0]) and compute the native WxH. Scale null/non-numeric/<=0 -> 1;
  # multiply only (never divide by .scale — see the structural guard).
  row=$(printf '%s' "$mon_json" | jq -r --arg token "$token" '
    . as $mons
    | (if $token == "" then null
       else ([ $mons[] | select((.id | tostring) == $token) ][0]
          // [ $mons[] | select(((.desc // "") == $token)) ][0]
          // [ $mons[] | select(((.desc // "") | ascii_downcase)
                               | contains($token | ascii_downcase)) ][0])
       end) // ($mons[0] // null)
    | if . == null then "no_anchor"
      else (try (.scale | tonumber) catch null) as $s
        | (if ($s == null) or ($s <= 0) then 1 else $s end) as $s
        | if (((.w // null) | type) == "number")
             and (((.h // null) | type) == "number")
             and (.w > 0) and (.h > 0)
          # ONE "WxH<TAB>id" line — WxH must travel as a single field so the
          # bash-side tab split yields size and id (not W and H).
          then "\(((.w * $s) | round))x\(((.h * $s) | round))\t\((.id | tostring))"
          else "no_anchor"
          end
      end' 2>/dev/null) || row=""
  # Validate the jq answer; anything unusable lands in the degrade branch.
  local size="" target_id=""
  if [ -n "$row" ] && [ "$row" != "no_anchor" ]; then
    IFS=$'\t' read -r size target_id <<< "$row"
  fi
  if ! [[ "$size" =~ ^[0-9]+x[0-9]+$ ]] || [ -z "$target_id" ]; then
    log_event "WARN" "Smart sizing sin canvas: no hay monitor con resolución conocida; se omite /smart-sizing y se mantiene +dynamic-resolution."
    local -a kept=()
    for f in "${EXTRA_FLAGS[@]}"; do
      if ! [[ "$f" =~ ^/smart-sizing(:|$) ]]; then kept+=("$f"); fi
    done
    # shellcheck disable=SC2034  # EXTRA_FLAGS consumed by engine/rdp-connect (sourced lib pattern)
    EXTRA_FLAGS=("${kept[@]}")
    return 0
  fi
  # Success: prepend the anchor, keep the rest in order. +dynamic-resolution
  # is NOT removed here — the engine's /smart-sizing vs +dynamic-resolution
  # exclusion stays the single place that decides that flag set.
  # shellcheck disable=SC2034  # MON_FLAGS consumed by engine/rdp-connect (sourced lib pattern)
  MON_FLAGS=("/size:${size}" "${MON_FLAGS[@]}")
  log_event "INFO" "Smart sizing sin /size: canvas anclado a la resolución nativa ${size} del monitor ${target_id}."
  return 0
}

# ---------------------------------------------------------------------------
# Peripheral flag builders (usb-redirect-clipboard-windowrules change)
# ---------------------------------------------------------------------------
# build_usb_flags / build_drive_flags / build_clipboard_flags — pure fns that
# read profile globals (set by parse_env_safe) and set a FLAGS array each.
# Mirror the build_mon_flags / compute_dpi_flags pattern: no args, read
# globals at call time, set a global array. Arrays are ALWAYS initialized
# (never unset) so "${ARR[@]}" expands cleanly under set -u without the
# phantom-empty-arg gotcha ("${ARR[@]-}" yields a single '' token).
#
# Capability gate globals (_HAS_USB / _HAS_DRIVE / _HAS_CLIPBOARD) are set
# by the engine's xfreerdp3 /help probes; the fns read them via ${var:-0}
# so unit tests can set them directly without the engine present.

# build_usb_flags — USB_REDIRECT=1 + USB_DEVICE_IDS=vid:pid[#vid:pid]
#   OFF (default)            → USB_FLAGS=()
#   ON + valid ids           → USB_FLAGS=("/usb:id:<vid:pid>#...")
#   ON + invalid ids         → return 1 (loud reject, never reaches xfreerdp3)
#   ON + build without /usb: → USB_FLAGS=() + log WARN (silent-skip)
build_usb_flags() {
  USB_FLAGS=()
  [ "${USB_REDIRECT:-0}" = "1" ] || return 0
  if [ "${_HAS_USB:-0}" != "1" ]; then
    log_event "WARN" "USB redirect requested but xfreerdp3 lacks /usb: (omitted)"
    return 0
  fi
  local val="${USB_DEVICE_IDS:-}"
  if [ -z "$val" ]; then
    log_event "WARN" "USB redirect requested but USB_DEVICE_IDS not set (omitted)"
    return 0
  fi
  if ! [[ "$val" =~ ^([0-9A-Fa-f]{4}):([0-9A-Fa-f]{4})(#([0-9A-Fa-f]{4}):([0-9A-Fa-f]{4}))*$ ]]; then
    log_event "ERROR" "USB_DEVICE_IDS invalid: '$val' (expected vid:pid[#vid:pid])"
    return 1
  fi
  # shellcheck disable=SC2034  # USB_FLAGS consumed by engine/rdp-connect (sourced lib pattern)
  USB_FLAGS=("/usb:id:$val")
}

# build_drive_flags — DRIVE_REDIRECT (default 1), SHARE_DIR (default $HOME/Compartido)
#   ON  (default) → DRIVE_FLAGS=("/drive:compartido,<SHARE_DIR>")
#   OFF           → DRIVE_FLAGS=()
build_drive_flags() {
  DRIVE_FLAGS=()
  [ "${DRIVE_REDIRECT:-1}" = "1" ] || return 0
  # shellcheck disable=SC2034  # DRIVE_FLAGS consumed by engine/rdp-connect (sourced lib pattern)
  DRIVE_FLAGS=("/drive:compartido,${SHARE_DIR:-$HOME/Compartido}")
}

# build_webcam_flags — WEBCAM_REDIRECT=1
#   OFF (default)            → WEBCAM_FLAGS=()
#   ON + detected camera     → WEBCAM_FLAGS=("/usb:id:<vid:pid>")
#   ON + no camera found     → WEBCAM_FLAGS=() + log WARN
#   ON + build without /usb: → WEBCAM_FLAGS=() + log WARN
build_webcam_flags() {
  WEBCAM_FLAGS=()
  [ "${WEBCAM_REDIRECT:-0}" = "1" ] || return 0
  if [ "${_HAS_USB:-0}" != "1" ]; then
    log_event "WARN" "Webcam redirect requested but xfreerdp3 lacks /usb: (omitted)"
    return 0
  fi
  # Auto-detect camera via lsusb (look for common webcam vendors)
  local camera_id=""
  if command -v lsusb &>/dev/null; then
    # Try to find known webcam vendors: EMEET, Logitech, Microsoft, etc.
    camera_id=$(lsusb 2>/dev/null | grep -iE "emeet|logitech|microsoft.*camera|webcam|video" | head -1 | awk '{print $6}' || true)
    if [ -n "$camera_id" ]; then
      # shellcheck disable=SC2034  # WEBCAM_FLAGS consumed by engine/rdp-connect
      WEBCAM_FLAGS=("/usb:id:$camera_id")
      log_event "INFO" "Webcam detected: $camera_id"
    else
      log_event "WARN" "Webcam redirect requested but no camera detected (omitted)"
    fi
  else
    log_event "WARN" "Webcam redirect requested but lsusb not available (omitted)"
  fi
}

# build_clipboard_flags — CLIPBOARD_SYNC (default 1)
#   ON  → CLIPBOARD_FLAGS=("+clipboard")
#   OFF → CLIPBOARD_FLAGS=()
build_clipboard_flags() {
  CLIPBOARD_FLAGS=()
  [ "${CLIPBOARD_SYNC:-1}" = "1" ] || return 0
  # shellcheck disable=SC2034  # CLIPBOARD_FLAGS consumed by engine/rdp-connect (sourced lib pattern)
  CLIPBOARD_FLAGS=("+clipboard")
}

# ---------------------------------------------------------------------------
# F9 — resolve_monitor_order: MONITOR_ORDER by stable id token OR description
# ---------------------------------------------------------------------------
# resolve_monitor_order <monitors_json> <selector>
#
# <selector> is a comma-separated list of tokens, same shape as
# MONITOR_ORDER/--monitor-order. Each token is EITHER a stable monitor id
# token (numeric for hypr — passed through unchanged; an output NAME for
# niri, e.g. "DP-2") OR a case-insensitive substring matched against each
# monitor's description field — port names/ids renumber across a reboot or
# replug (confirmed on real hardware: the same 3 monitors enumerated as
# DP-4/DP-9/DP-8 one session and DP-3/DP-5/DP-6 the next), description
# does not.
#
# Input shape (compositor-aware PR2): <monitors_json> is normally the
# CANONICAL monitor model from get_monitors_json() — description lives in
# `.desc`. The `.description` fallback keeps raw `hyprctl monitors -j`
# callers working (the engine's --expand block stays raw until PR3; its
# call site is allowlisted by niri-api.bats::no_raw_compositor_ipc_in_engine
# and PR3 drops this fallback).
#
# Prints the resolved comma-separated id list on stdout, preserving the
# selector's original token order. Returns 1 (diagnostic on stderr, no
# stdout) if any description token matches zero or more than one monitor —
# an ambiguous/missing selector must hard-fail, not silently drop a monitor
# out of the canvas or resolve to the wrong physical output.
resolve_monitor_order() {
  local mon_json="$1" selector="$2"
  local -a tokens=() resolved=()
  local tok id_matches count
  IFS=',' read -ra tokens <<< "$selector"
  for tok in "${tokens[@]}"; do
    tok="${tok#"${tok%%[![:space:]]*}"}"   # trim leading whitespace
    tok="${tok%"${tok##*[![:space:]]}"}"   # trim trailing whitespace
    [ -z "$tok" ] && continue
    if [[ "$tok" =~ ^[0-9]+$ ]]; then
      # Hypr numeric id: verbatim passthrough (unchanged hypr semantics —
      # spec compositor-backends::hypr-owns-/scale).
      resolved+=("$tok")
      continue
    fi
    # D3 token match: EXACT id equality first (string compare — niri output
    # names like "DP-2" resolve to themselves; a numeric-looking hypr id in
    # a mixed selector was already handled above), then description
    # substring as the fallback.
    id_matches=$(printf '%s' "$mon_json" | jq -r --arg q "$tok" '
      [.[] | select((.id | tostring) == $q) | .id] as $exact
      | if ($exact | length) > 0 then $exact[]
        else [.[] | select(((.desc // .description) // "") != "" and (((.desc // .description) | ascii_downcase) | contains($q | ascii_downcase))) | .id][]
        end' 2>/dev/null)
    count=$(printf '%s' "$id_matches" | grep -c . || true)
    if [ "$count" -ne 1 ]; then
      return 1
    fi
    resolved+=("$id_matches")
  done
  ( IFS=,; printf '%s\n' "${resolved[*]}" )
}

# ---------------------------------------------------------------------------
# log_event — timestamped log line + optional stderr tee (verbose mode)
# ---------------------------------------------------------------------------
# log_event <level> <message>
#
# Appends "[YYYY-MM-DD HH:MM:SS] [LEVEL] message" to LOG_FILE (caller-set
# global). When VERBOSE=1 (set by the engine's -v/--verbose flag), ALSO writes
# the same line to stderr so the user gets real-time terminal feedback instead
# of a silent run that only surfaces the opaque `setsid: child did not exit
# normally` message on failure.
#
# Reads globals at CALL time (LOG_FILE, VERBOSE): the engine sources the lib
# early (L67) and assigns LOG_FILE/VERBOSE later, so the function resolves them
# when invoked, not when defined — standard sourced-lib pattern.
#
# Extraction provenance: lifted from engine/rdp-connect (the 3-line log_event)
# with the verbose tee added. Same Extract-Before-Mock pattern as
# trim_profile_fields / extract_session_error: pure logic over globals → lib →
# unit-testable. See tests/verbose-mode.bats for the behavioral coverage.
log_event() {
  local line
  line="[$(date '+%Y-%m-%d %H:%M:%S')] [$1] $2"
  printf '%s\n' "$line" >> "${LOG_FILE:-/dev/null}"
  # if/then/fi (not `[ ] && printf`): the function MUST return 0 regardless of
  # VERBOSE — a non-zero return here would, under the engine's `set -e`, abort
  # on the very first log_event call. Caught by tests/verbose-mode.bats.
  if [ "${VERBOSE:-0}" = "1" ]; then
    printf '%s\n' "$line" >&2
  fi
}

# ---------------------------------------------------------------------------
# setup_colors — ANSI color globals for the colored --help (rich-like)
# ---------------------------------------------------------------------------
# Populates C_* globals. Colorize ONLY when:
#   - NO_COLOR is unset (respects https://no-color.org), AND
#   - stdout is a TTY, OR RDP_FORCE_COLOR=1 (lets tests/force force it).
# When disabled, every C_* is empty so callers can interpolate unconditionally
# ($C_TITLE text $C_R) and the output is plain. Pure logic over globals ->
# unit-testable (tests/ui-helpers.bats).
setup_colors() {
  if [ -z "${NO_COLOR:-}" ] && { [ -t 1 ] || [ "${RDP_FORCE_COLOR:-0}" = "1" ]; }; then
    # shellcheck disable=SC2034  # C_* consumed by engine/rdp-connect (sourced-lib pattern)
    C_TITLE=$'\033[1;36m'   # bold cyan   — section titles
    C_CMD=$'\033[1;32m'     # bold green  — the rdp-connect command
    C_FLAG=$'\033[1;33m'    # bold yellow — CLI flags
    C_KEY=$'\033[1;35m'     # bold magenta— profile keys
    C_DIM=$'\033[2m'        # dim         — descriptions/paths
    C_BOLD=$'\033[1m'
    C_R=$'\033[0m'          # reset
  else
    # shellcheck disable=SC2034  # see above
    C_TITLE="" C_CMD="" C_FLAG="" C_KEY="" C_DIM="" C_BOLD="" C_R=""
  fi
}

# ---------------------------------------------------------------------------
# Profile migrator helpers (used by `rdp-connect --update-profiles`)
# ---------------------------------------------------------------------------
# Idempotently append a documented block listing EVERY tunable key (audio +
# monitor mode + monitor layout) to a profile, so profiles created before these
# features learn the full set as commented options. Never overwrites real
# values — keys are commented out, the user uncomments what they want.
PROFILE_TUNABLES_MARKER='# --- rdp-connect tunables'

profile_has_tunables_block() {
  [ -f "$1" ] || return 1
  grep -qF "$PROFILE_TUNABLES_MARKER" "$1" 2>/dev/null
}

# ---------------------------------------------------------------------------
# set_profile_key — idempotent single-key rewrite for a profile .env
# ---------------------------------------------------------------------------
# set_profile_key <file> <key> <value>
#
# Rewrites the first line whose TRIMMED start is exactly "<key>=" to
# `key="value"`, preserving every other line byte-for-byte (including
# commented-out example lines like `# MONITOR_ORDER=1,3,2` in the tunables
# block — the "<key>=" match requires the trimmed line to start with the key
# itself, so a leading `#` never matches). Appends `key="value"` at EOF if no
# such line exists. Returns 1 if <file> does not exist.
#
# Used by the engine's pre-connect checkbox menu to persist the user's
# monitor/audio selection so the NEXT launch pre-checks the same state
# ("recordar el ultimo estado"). Deliberately NOT built on parse_env_safe —
# this is a raw line rewrite, not a value read; it never sources/evals the
# file either way. Values are wrapped in double quotes verbatim: callers pass
# only the fixed, script-generated values this engine writes back
# (MONITOR_MODE/MONITOR_ORDER/MONITOR_ID/AUDIO_REDIRECT) — never raw user
# free text — so no quote-escaping is implemented.
set_profile_key() {
  local file="$1" key="$2" value="$3"
  [ -f "$file" ] || return 1
  local tmp found=0 line trimmed
  tmp="$(mktemp)"
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    if [ "$found" -eq 0 ] && [[ "$trimmed" == "${key}="* ]]; then
      printf '%s="%s"\n' "$key" "$value" >> "$tmp"
      found=1
    else
      printf '%s\n' "$line" >> "$tmp"
    fi
  done < "$file"
  [ "$found" -eq 0 ] && printf '%s="%s"\n' "$key" "$value" >> "$tmp"
  mv "$tmp" "$file"
}

append_tunables_block() {
  # Returns 0 whether the block was already present or just added, so the caller
  # treats any non-failure as success. Non-zero only on missing file.
  [ -f "$1" ] || return 1
  profile_has_tunables_block "$1" && return 0
  cat >> "$1" <<'EOF_TUNABLES_BLOCK'

# --- rdp-connect tunables (added by `rdp-connect --update-profiles`; all optional) ---
# Precedence: CLI flag > these > computed default. Uncomment & set what you need.
# Monitor/workspace tokens are compositor-dependent (compositor-aware change):
#   Hyprland: MONITOR_ID/MONITOR_ORDER numeric ids are 0-based `hyprctl
#             monitors` DETECTION-order ids — they renumber across reboots;
#             prefer a description substring (identical models disambiguate
#             ONLY by serial).
#   Niri:     the monitor token is the output NAME (e.g. DP-2 — stable
#             across reboots); desc is "make model serial". PREFERRED_WS:
#             named workspaces are the niri-idiomatic value (numeric indexes
#             are per-output and ambiguous).
# AUDIO_REDIRECT=1            # 1=redirect audio to client (default); 0=play on remote
# MONITOR_MODE=multi          # multi (default) | single
# MONITOR_ID=0                # single: which monitor (hypr: 0-based id · niri: output name, e.g. DP-2)
# MONITORS=3                  # multi: use first N detected monitors
# MONITOR_ORDER=1,3,2         # multi/span/expand: IDs in this order (-> /monitors:).
#                             # Tokens may also be a description substring
#                             # (hypr: monitors -j .description · niri: make
#                             # model serial — e.g. "ASUS" or a serial to
#                             # disambiguate identical models) — survives
#                             # port/id renumbering across reboots, unlike
#                             # numeric IDs. Mix freely: "ASUS,0".
# MONITOR_0=1920x1080         # single: resolution for monitor id 0
# MONITOR_1=1920x1080
# MONITOR_2=2560x1440
# DYNAMIC_RESOLUTION=1        # single: windowed, res follows window (Win8.1+ server)
# PREFERRED_WS=3              # workspace to pin the window to (niri: named ws idiomatic)
# USB_REDIRECT=0              # 1=redirect USB device (opt-in); 0=off (default)
# USB_DEVICE_IDS=0781:5580    # vid:pid[#vid:pid] hex (required when USB_REDIRECT=1)
# DRIVE_REDIRECT=1            # 1=shared drive (default); 0=off
# SHARE_DIR=$HOME/Compartido  # local path shared to remote (default: $HOME/Compartido)
# CLIPBOARD_SYNC=1            # 1=clipboard sync (default); 0=off
EOF_TUNABLES_BLOCK
}

# ---------------------------------------------------------------------------
# Compositor backend layer — compositor-aware change (design D1–D6)
# ---------------------------------------------------------------------------
# One canonical monitor model + dispatch wrappers for hyprland / niri / kde
# and a degraded `none` backend, so the engine can run under either
# compositor (or Plasma Wayland via kscreen-doctor; monitor-layout-menu).
# Invariants (spec compositor-backends + engine-security):
#   - detection is PROBE-decided (env hints only ORDER candidates) and never
#     aborts the engine; every compositor query degrades with WARN;
#   - compositor-controlled strings enter jq ONLY via --arg; no eval;
#   - this layer NEVER interposes between the password pipe and the
#     xfreerdp3 argv (it is not part of the connection pipeline at all).

# detect_compositor (D4)
#
# Sets COMPOSITOR ∈ {hypr, niri, kde, none} and caches the winning probe's
# payload in _PROBE_JSON_HYPR / _PROBE_JSON_NIRI (JSON) and _PROBE_TEXT_KDE
# (text — consumed by the monitor adapters and get_dpi_scale — ≤1 IPC per
# query type per run).
#
# Candidates are hint-ORDERED but probe-DECIDED: exit code alone never
# decides, because BOTH CLIs answer rc=1 with plain text on the wrong
# compositor (live-probed). The probe is connectivity + validity:
#   timeout 2 hyprctl monitors -j | jq -e .          (JSON validity)
#   timeout 2 niri msg --json outputs  | jq -e .     (JSON validity)
#   timeout 5 kscreen-doctor -o + text-shape marker  (rc=0 + an 'Output: '
#     marker — kscreen-doctor -o is human TEXT, never JSON (monitor-layout-
#     menu T3 research); `timeout` is MANDATORY here, the binary can hang
#     on a null config. The marker survives doctor.cpp's unconditional ANSI
#     coloring: the escapes wrap only the value tokens, not the anchor.)
# `timeout 2` bounds a hung socket; `jq -e .` rejects plain text; the rc is
# captured in an `if` (pipefail-safe, no `|| true` on the probe). A missing
# CLI is skipped via command -v.
#
# none → exactly ONE WARN naming the degraded mode, then return 0 — the
# engine continues (spec: detection MUST NOT abort). The message text comes
# from MSG_COMPOSITOR_NONE through the normal log_event pipeline (decision
# (b) in tasks.md: detection runs after load_language); the `:-` default
# only keeps `set -u` from aborting if i18n was never loaded.
detect_compositor() {
  local c _out='' _seen=''
  local -a _cands=() _ordered=()
  # env hints (ORDER only — never decide): strongest socket/signature hints
  # first, then the KDE session markers (non-empty check — KDE_FULL_SESSION
  # is not always "true"), then the desktop-name hint, then all defaults.
  [ -n "${NIRI_SOCKET:-}" ] && _cands+=(niri)
  [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] && _cands+=(hypr)
  [ -n "${KDE_FULL_SESSION:-}" ] && _cands+=(kde)
  [ -n "${KDE_SESSION_VERSION:-}" ] && _cands+=(kde)
  case "${XDG_CURRENT_DESKTOP:-}" in
    *[Nn]iri*) _cands+=(niri) ;;
    *[Hh]ypr*) _cands+=(hypr) ;;
    *[Kk][Dd][Ee]*|*[Pp]lasma*) _cands+=(kde) ;;
  esac
  _cands+=(hypr niri kde)
  for c in "${_cands[@]}"; do
    # dedupe, preserving hint order
    [[ ";${_seen};" == *";$c;"* ]] || { _ordered+=("$c"); _seen="${_seen};$c"; }
  done
  COMPOSITOR=none
  for c in "${_ordered[@]}"; do
    case "$c" in
      hypr)
        command -v hyprctl &>/dev/null || continue
        if _out=$(timeout 2 hyprctl monitors -j 2>/dev/null | jq -e . 2>/dev/null); then
          COMPOSITOR=hypr
          # shellcheck disable=SC2034  # probe cache read by _monitors_hypr / get_dpi_scale
          _PROBE_JSON_HYPR="$_out"
          return 0
        fi
        ;;
      niri)
        command -v niri &>/dev/null || continue
        if _out=$(timeout 2 niri msg --json outputs 2>/dev/null | jq -e . 2>/dev/null); then
          # shellcheck disable=SC2034  # COMPOSITOR is the engine/test-facing contract var
          COMPOSITOR=niri
          # shellcheck disable=SC2034  # probe cache read by _monitors_niri
          _PROBE_JSON_NIRI="$_out"
          return 0
        fi
        ;;
      kde)
        command -v kscreen-doctor &>/dev/null || continue
        # rc captured in the `if` (strict-mode safe); the text-shape marker
        # is the validity check (the kde probe is NEVER a jq -e . pipe).
        # Bash string match, no pipe: no SIGPIPE early-exit flakiness, and
        # ANSI escapes cannot hide the anchor.
        if _out=$(timeout 5 kscreen-doctor -o 2>/dev/null) \
           && [[ "$_out" == *'Output: '* ]]; then
          COMPOSITOR=kde
          # shellcheck disable=SC2034  # probe cache read by _monitors_kde
          _PROBE_TEXT_KDE="$_out"
          return 0
        fi
        ;;
    esac
  done
  log_event "WARN" "${MSG_COMPOSITOR_NONE:-No compositor responded (Hyprland/Niri/KDE). Degraded mode: /f, DPI 100%, no workspace pinning or monitor menu.}"
  return 0
}

# _monitors_hypr — canonical model from hypr raw JSON (D2)
#
# Input: `hyprctl monitors -j` array (probe cache if warm, else a plain
# fetch — the plain form keeps pre-migration callers and function-mock unit
# tests byte-compatible with the legacy compute_dpi_flags source). Output:
# canonical array [{id,desc,x,y,w,h,scale,ws_ref}] in LOGICAL px.
#
# The physical→logical `/scale` division lives HERE AND ONLY HERE (spec
# compositor-backends::hypr-owns-/scale; guarded structurally by
# compositor-backends.bats::scale_conversion_only_in_hypr_adapter). x/y pass
# through unconverted — hypr reports logical origins already. `sort_by(.x)`
# is verbatim engine semantics (detection-order ids are NOT left-to-right;
# see engine comments). Malformed input → jq fails → `[]` (value fallback,
# the engine's established monitor-query degrade — never an abort).
_monitors_hypr() {
  local raw
  if [ -n "${_PROBE_JSON_HYPR:-}" ]; then
    raw="$_PROBE_JSON_HYPR"
  else
    raw=$(hyprctl monitors -j 2>/dev/null) || raw=''
  fi
  printf '%s' "$raw" | jq -c '
    [ .[]
      | select((.disabled // false) | not)
      | { id:   .id,
          desc: .description,
          x:    .x,
          y:    .y,
          w:    (.width  / .scale | round),
          h:    (.height / .scale | round),
          scale: .scale,
          ws_ref: .activeWorkspace.id } ]
    | sort_by(.x)
  ' 2>/dev/null || printf '[]'
}

# _monitors_niri — canonical model from niri object-keyed outputs (D2)
#
# Input: `niri msg --json outputs` (object keyed by output NAME — probe cache
# if warm, else plain fetch) joined with `niri msg --json workspaces`.
# Output: canonical array in LOGICAL px — niri's logical.* is already logical
# and passes through UNCONVERTED (no /scale anywhere). Mapping per D2:
#   id   = output name (stable selection token, e.g. "DP-2")
#   desc = "make model serial" (identical models disambiguate by serial)
#   scale = logical.scale (effective) — NEVER top-level `scale`, which is the
#          *configured* scale and MAY be null (live-probed)
#   ws_ref = name of the output's active workspace
#          (.output==$key and (.is_active // .is_focused) — resolved decision
#          (a) in tasks.md; null-tolerant: no active ws → null, unmapped
#          workspaces (output:null) never match)
# Ordering: sort_by(logical.x, logical.y) — the documented deterministic
# order for niri's object-keyed shape.
_monitors_niri() {
  local out_raw ws_raw
  if [ -n "${_PROBE_JSON_NIRI:-}" ]; then
    out_raw="$_PROBE_JSON_NIRI"
  else
    out_raw=$(niri msg --json outputs 2>/dev/null) || out_raw=''
  fi
  ws_raw=$(niri msg --json workspaces 2>/dev/null) || ws_raw='[]'
  printf '%s' "$out_raw" | jq -c --arg ws "$ws_raw" '
    ($ws | fromjson) as $wsj
    | [ to_entries[]
        | select((.value.logical // null) != null)
        | . as $e
        | { id:   $e.key,
            desc: (($e.value.make   // "")
                 + " " + ($e.value.model  // "")
                 + " " + ($e.value.serial // "")),
            x: $e.value.logical.x,
            y: $e.value.logical.y,
            w: $e.value.logical.width,
            h: $e.value.logical.height,
            scale: $e.value.logical.scale,
            ws_ref: ( [ $wsj[]
                        | select(.output == $e.key
                                 and ((.is_active // .is_focused) // false)) ]
                      | .[0].name // null ) } ]
    | sort_by(.x, .y)
  ' 2>/dev/null || printf '[]'
}

# _monitors_kde — canonical model from the kscreen-doctor -o TEXT
# (monitor-layout-menu PR1; KDE Plasma Wayland, T3 research — libkscreen
# doctor.cpp sources + frozen synthetic fixtures; the LIVE Plasma gate is
# deferred as an MV and must not block this parse contract).
#
# Input: the DETECTION probe's cached text (_PROBE_TEXT_KDE) or a fresh
# fetch — `timeout 5 kscreen-doctor -o`, timeout MANDATORY on EVERY
# kscreen-doctor call (it can hang on a null config).
#
# doctor.cpp emits ANSI color escapes UNCONDITIONALLY (no isatty check), so
# the parser strips ESC [ 0-9;* m FIRST, then anchors each block on
#   ^Output: <n> <name> <uuid> enabled|disabled connected priority <n> <type>
# Mapping (spec compositor-backends::kde backend):
#   id      = output NAME (stable selection token, like niri — e.g. "DP-2")
#   desc    = "<type> <name>" (deterministic, never empty — the menu filters
#             (.desc // "") != "")
#   x/y/w/h = the Geometry: values VERBATIM — already LOGICAL post-scale,
#             post-rotation (KWin rounds its own way: 1280x800@0.9 →
#             1423x889). NEVER recomputed from the mode — structurally
#             guarded by niri-api.bats::scale_conversion_only_in_hypr_adapter.
#   scale   = the Scale: float AS-IS; unparsable → one WARN + 1 (100%, the
#             compute_dpi_flags precedent) — degrades, never aborts.
#   ws_ref  = null — kscreen-doctor cannot report workspaces; null degrades
#             to the existing PREFERRED_WS passthrough.
# EXCLUDED: disabled outputs (doctor still reports their geometry, but it
#   is meaningless for placement) and mirrored outputs (replication
#   source:N with N>0 — a clone sharing another output's geometry; S2:
#   active outputs only).
# Ordering: sort_by(.x, .y) — the documented deterministic logical order.
# Malformed input → [] (value fallback, same as the other adapters); ONE
# output with unparsable geometry is WARN+skipped so a single bad entry
# cannot blank the whole model (and never aborts under strict mode).
_monitors_kde() {
  local raw rows entry
  if [ -n "${_PROBE_TEXT_KDE:-}" ]; then
    raw="$_PROBE_TEXT_KDE"
  else
    raw=$(timeout 5 kscreen-doctor -o 2>/dev/null) || raw=''
  fi
  # Strip the unconditional ANSI coloring before any anchoring.
  raw=$(printf '%s' "$raw" | sed $'s/\033\[[0-9;]*m//g') || raw=''
  # One TSV row per ENABLED, non-mirrored output:
  #   name <TAB> type <TAB> x <TAB> y <TAB> w <TAB> h <TAB> scale_raw
  # (scale_raw may be empty — validated on the bash side below).
  rows=$(printf '%s' "$raw" | awk '
    function flush() {
      if (name != "" && status == "enabled" && repl == 0)
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", name, otype, gx, gy, gw, gh, sc
      name=""; status=""; otype=""; repl=0; gx=""; gy=""; gw=""; gh=""; sc=""
    }
    /^Output: / {
      flush()
      name=$3; status=$5; otype=$NF
      next
    }
    /replication[[:space:]]+source:[0-9]/ {
      match($0, /source:[0-9]+/)
      repl = substr($0, RSTART+7, RLENGTH-7) + 0
      next
    }
    /^[[:space:]]*Geometry:/ {
      if (match($0, /-?[0-9]+,-?[0-9]+[[:space:]]+[0-9]+x[0-9]+/)) {
        s = substr($0, RSTART, RLENGTH)
        split(s, a, /[[:space:]]+/)
        split(a[1], p, /,/)
        split(a[2], q, /x/)
        gx=p[1]; gy=p[2]; gw=q[1]; gh=q[2]
      }
      next
    }
    /^[[:space:]]*Scale:/ {
      if (match($0, /[0-9]+([.][0-9]+)?/)) sc = substr($0, RSTART, RLENGTH)
      next
    }
    END { flush() }
  ') || rows=''
  local -a entries=()
  local name otype x y w h sc sc_out desc
  while IFS=$'\t' read -r name otype x y w h sc; do
    [ -n "$name" ] || continue
    # Geometry must be clean integers (origins may be negative): a bad
    # entry is WARN+skipped — an output with unknown geometry must never
    # reach the placement math.
    if ! [[ "$x" =~ ^-?[0-9]+$ && "$y" =~ ^-?[0-9]+$ && "$w" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ ]]; then
      log_event "WARN" "unparsable kscreen-doctor geometry for output '${name}'; skipping it"
      continue
    fi
    # Scale: float as-is; unparsable → one WARN + 1 (100% — spec degrade,
    # never an abort under strict mode).
    sc_out=1
    if [[ "$sc" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
      sc_out="$sc"
    else
      log_event "WARN" "unparsable monitor scale '${sc:-<missing>}'; defaulting to 100%"
    fi
    if [ -n "$otype" ]; then desc="${otype} ${name}"; else desc="$name"; fi
    # Strings via --arg; numerics via --argjson ONLY after the strict
    # regex allowlist above (parse_env_safe spirit — nothing here is ever
    # interpreted as shell or jq code).
    entry=$(jq -cn --arg id "$name" --arg desc "$desc" \
      --argjson x "$x" --argjson y "$y" --argjson w "$w" --argjson h "$h" \
      --argjson scale "$sc_out" \
      '{id:$id,desc:$desc,x:$x,y:$y,w:$w,h:$h,scale:$scale,ws_ref:null}') || entry=''
    # if/then/fi (not `[ ] && append`): the loop body must return rc 0 even
    # on the skip path — a trailing rc 1 under set -e would abort the
    # caller (same trap tests/verbose-mode.bats pins for log_event).
    if [ -n "$entry" ]; then entries+=("$entry"); fi
  done <<< "$rows"
  if [ "${#entries[@]}" -gt 0 ]; then
    printf '%s\n' "${entries[@]}" | jq -cs 'sort_by(.x, .y)' || printf '[]'
  else
    printf '[]'
  fi
}

# get_monitors_json (D1) — ONE canonical logical array, any backend
#
# Prints the canonical array and caches it in _CANON_MONITORS (lazy — D4:
# ≤1 IPC per query type per run). COMPOSITOR='' (unset) behaves as hypr so
# pre-migration engine callers and unit tests keep legacy byte-parity.
get_monitors_json() {
  if [ -n "${_CANON_MONITORS:-}" ]; then
    printf '%s' "$_CANON_MONITORS"
    return 0
  fi
  local canon=''
  case "${COMPOSITOR:-}" in
    niri)    canon=$(_monitors_niri) || canon='' ;;
    kde)     canon=$(_monitors_kde)  || canon='' ;;
    none)    canon='[]' ;;
    ''|hypr) canon=$(_monitors_hypr) || canon='' ;;
    *)       canon='[]' ;;
  esac
  # shellcheck disable=SC2034  # canonical cache read on every later call
  _CANON_MONITORS="${canon:-[]}"
  printf '%s' "$_CANON_MONITORS"
}

# ---------------------------------------------------------------------------
# annotate_monitor_position — relative-position KEY for one canonical monitor
# ---------------------------------------------------------------------------
# monitor-layout-menu PR2b (S3/S6): the fallback wofi/walker menu annotates
# each monitor line with its REAL spatial disposition — never an invented
# arrangement. This helper derives the disposition from the canonical model
# ONLY (get_monitors_json output: [{id,desc,x,y,w,h,...}]): pure
# JSON + id in → "<key> <x> <y>" out, no compositor IPC, no globals.
#
#   $1  canonical monitor JSON array (the ACTIVE/enabled set)
#   $2  target monitor id (exact string match against .id)
#
# Prints "<key> <x> <y>" (e.g. "left 0 0", "center 1920 0") and returns 0.
# Returns 1 (prints nothing) when the id is absent or ambiguous, the JSON is
# unparsable, or the target geometry is not clean data (x/y integers,
# w/h > 0) — an adapter regression must fail HERE, never render garbage in
# the menu.
#
# The key is a STABLE TOKEN, not prose: the ENGINE maps it to localized text
# via the MSG_POS_* i18n keys, so the dictionaries stay the only text source
# (same split as the canonical model itself: keys here, words in i18n).
#
# Derivation — simple and deterministic, exactly as implemented:
#   n == 1                    → center (a lone monitor has no relative place)
#   x == set-min x            → left   (only when min-x ≠ max-x)
#   x == set-max x            → right  (only when min-x ≠ max-x)
#   x strictly between        → no horizontal qualifier
#   In the target's x-tie group (rows sharing the target's x): when the
#   group holds >1 DISTINCT y, y == group-min → top, y == group-max →
#   bottom. Stacked rows qualify top/bottom ONLY through an x-tie — plain
#   side-by-side rows never do.
#   Both qualifiers compose as "<v>-<h>" (top-left … bottom-right); with no
#   qualifier at all → center (also covers the degenerate identical-x set).
annotate_monitor_position() {
  local mon_json="$1" target_id="$2"
  local n row_data x y min_x max_x g_ymin g_ymax g_distinct hkey vkey stats
  # Set size; unparsable JSON (or a non-numeric length) → rc 1.
  n=$(printf '%s' "$mon_json" | jq 'length' 2>/dev/null) || return 1
  [[ "$n" =~ ^[0-9]+$ ]] || return 1
  # Resolve the target row: EXACTLY one id match, with clean geometry —
  # strings via --arg, comparisons on JSON-number types only.
  row_data=$(printf '%s' "$mon_json" | jq -re --arg id "$target_id" '
    [ .[] | select((.id | tostring) == $id) ] as $rows
    | if ($rows | length) == 1 then $rows[0] else null end
    | if . == null then null
      elif (.x | type) == "number" and (.y | type) == "number"
       and (.w | type) == "number" and (.h | type) == "number"
       and (.x | floor) == .x and (.y | floor) == .y
       and .w > 0 and .h > 0
      then "\(.x)|\(.y)"
      else null
      end' 2>/dev/null) || return 1
  # jq -e already fails on the null outputs above; the explicit check keeps
  # the contract local to this function (defense against -e flag drift).
  if [ -z "$row_data" ] || [ "$row_data" = "null" ]; then return 1; fi
  IFS='|' read -r x y <<< "$row_data"
  if [ "$n" -eq 1 ]; then
    printf 'center %s %s\n' "$x" "$y"
    return 0
  fi
  # Set-wide min/max x + the target's x-tie group stats, one jq pass.
  stats=$(printf '%s' "$mon_json" | jq -r --argjson tx "$x" '
    (map(.x) | min) as $mn | (map(.x) | max) as $mx
    | [ .[] | select(.x == $tx) ] as $grp
    | "\($mn) \($mx) \($grp | map(.y) | min) \($grp | map(.y) | max) \($grp | map(.y) | unique | length)"' 2>/dev/null) || return 1
  # shellcheck disable=SC2086  # intentional word split of 5 integer fields
  read -r min_x max_x g_ymin g_ymax g_distinct <<< "$stats"
  if ! [[ "$min_x" =~ ^-?[0-9]+$ && "$max_x" =~ ^-?[0-9]+$ \
       && "$g_ymin" =~ ^-?[0-9]+$ && "$g_ymax" =~ ^-?[0-9]+$ \
       && "$g_distinct" =~ ^[0-9]+$ ]]; then return 1; fi
  hkey=''
  vkey=''
  if [ "$min_x" -ne "$max_x" ]; then
    if [ "$x" -eq "$min_x" ]; then
      hkey='left'
    elif [ "$x" -eq "$max_x" ]; then
      hkey='right'
    fi
  fi
  if [ "$g_distinct" -gt 1 ]; then
    if [ "$y" -eq "$g_ymin" ]; then
      vkey='top'
    elif [ "$y" -eq "$g_ymax" ]; then
      vkey='bottom'
    fi
  fi
  if [ -n "$hkey" ] && [ -n "$vkey" ]; then
    printf '%s-%s %s %s\n' "$vkey" "$hkey" "$x" "$y"
  elif [ -n "$hkey" ]; then
    printf '%s %s %s\n' "$hkey" "$x" "$y"
  elif [ -n "$vkey" ]; then
    printf '%s %s %s\n' "$vkey" "$x" "$y"
  else
    printf 'center %s %s\n' "$x" "$y"
  fi
  return 0
}

# get_dpi_scale (D5) — backend-internal DPI scale source
#
# Prints a monitors JSON ARRAY whose .[0].scale is the DPI scale, so the
# consumer jq program stays byte-identical across backends:
#   hypr (or unset — pre-migration legacy parity) → the RAW hyprctl monitors
#     array, probe cache if warm (detection ORDER .[0], exactly what the
#     engine read before this layer existed);
#   niri → the canonical array (leftmost = sort_by x,y; scale is the
#     effective logical.scale);
#   none → empty output (consumer lands in the existing 100% WARN path).
# The empty/failed fetch case propagates rc to the caller's `|| out=""`
# guard (compute_dpi_flags) — this fn adds no cosmetic guards of its own.
get_dpi_scale() {
  case "${COMPOSITOR:-}" in
    niri) get_monitors_json ;;
    kde)  get_monitors_json ;;
    none) printf '' ;;
    ''|hypr)
      if [ -n "${_PROBE_JSON_HYPR:-}" ]; then
        printf '%s' "$_PROBE_JSON_HYPR"
      else
        hyprctl monitors -j 2>/dev/null
      fi
      ;;
  esac
}

# compositor_find_window <class> (D6) — window-existence poll / token lookup
#
# hypr: byte-identical to the engine's poll (engine:1094) — `clients -j`
# piped through `jq -e any(.[]; .class==$c)`; rc decides, args travel via
# --arg, the whole call sits in the caller's poll `if` (no cosmetic guards).
# niri: looks the window up in `niri msg --json windows` by app_id and
# caches its numeric id in _WIN_TOKEN (the --window-id token the dispatch
# wrappers need). XWayland app_id↔/wm-class mapping is D8-gated (PR3).
# none: rc 1 (window can never appear — the engine's expand path already
# fails with its existing "no active session" message, D9).
compositor_find_window() {
  local class="$1" id
  case "${COMPOSITOR:-}" in
    niri)
      id=$(niri msg --json windows 2>/dev/null | jq -r --arg c "$class" \
        '[.[] | select(.app_id == $c) | .id][0] // empty' 2>/dev/null) || id=''
      if [ -n "$id" ]; then
        # shellcheck disable=SC2034  # token read by the niri dispatch wrappers
        _WIN_TOKEN="$id"
        return 0
      fi
      return 1
      ;;
    ''|hypr)
      hyprctl clients -j 2>/dev/null | jq -e --arg c "$class" 'any(.[]; .class==$c)' >/dev/null 2>&1
      ;;
    *)
      return 1
      ;;
  esac
}

# compositor_get_focused_window — returns class/app_id of the currently focused window
compositor_get_focused_window() {
  case "${COMPOSITOR:-}" in
    niri)
      niri msg --json focused-window 2>/dev/null | jq -r '.app_id // empty' 2>/dev/null || true
      ;;
    ''|hypr)
      hyprctl activewindow -j 2>/dev/null | jq -r '.class // empty' 2>/dev/null || true
      ;;
    *)
      printf ''
      ;;
  esac
}

# _hypr_dispatch / _niri_dispatch — argv emission for compositor mutations
#
# `&>/dev/null || true` is the documented-cosmetic class (engine-robustness
# spec: hyprctl/niri DISPATCH calls only — a lost cosmetic dispatch must
# never abort the launch pipeline). The engine-robustness invariant holds:
# NO cosmetic guard is ever added around jq, file tests, or anything
# security-relevant — those live in the callers above.
_hypr_dispatch() {
  hyprctl "$@" &>/dev/null || true
}

_niri_dispatch() {
  niri "$@" &>/dev/null || true
}

# _dispatch_noop — COMPOSITOR=none behavior (D6/D9): one WARN through the
# normal MSG pipeline, zero IPC, rc 0.
_dispatch_noop() {
  log_event "WARN" "${MSG_DISPATCH_NOOP:-No compositor available: window operation skipped (degraded mode).}"
  return 0
}

# _niri_window_id — ensure _WIN_TOKEN is set (auto-lookup via WM_CLASS so
# wrappers stay callable without an explicit find-window poll first).
_niri_window_id() {
  if [ -z "${_WIN_TOKEN:-}" ]; then
    compositor_find_window "${WM_CLASS:-}" || return 1
  fi
  return 0
}

# --- Dispatch wrappers (D6) — window ref via WM_CLASS global + LOGICAL px ---
# hypr argv is byte-identical to today's engine forms (regression-locked by
# compositor-backends.bats::dispatch_golden_argv_hypr_forms); niri mappings
# per design D6 (`--window-id` flag — verified live, NOT `--id`; workspace
# moves also focus the target workspace). Resize/move positioning semantics
# under niri are gated on the D8 live verification (PR3).

dispatch_move_to_ws() {
  local ws="$1"
  case "${COMPOSITOR:-}" in
    niri)
      _niri_window_id || { _dispatch_noop; return 0; }
      _niri_dispatch msg action move-window-to-workspace "$ws" --window-id "$_WIN_TOKEN"
      _niri_dispatch msg action focus-workspace "$ws"
      ;;
    none)
      _dispatch_noop
      ;;
    ''|hypr)
      _hypr_dispatch dispatch movetoworkspacesilent "${ws},class:${WM_CLASS:-}"
      ;;
  esac
  return 0
}

dispatch_focus() {
  case "${COMPOSITOR:-}" in
    niri)
      _niri_window_id || { _dispatch_noop; return 0; }
      _niri_dispatch msg action focus-window --id "$_WIN_TOKEN"
      ;;
    none)
      _dispatch_noop
      ;;
    ''|hypr)
      _hypr_dispatch dispatch focuswindow "class:${WM_CLASS:-}"
      ;;
  esac
  return 0
}

dispatch_float() {
  case "${COMPOSITOR:-}" in
    niri)
      _niri_window_id || { _dispatch_noop; return 0; }
      _niri_dispatch msg action move-window-to-floating --id "$_WIN_TOKEN"
      ;;
    none)
      _dispatch_noop
      ;;
    ''|hypr)
      _hypr_dispatch dispatch setfloating "class:${WM_CLASS:-}"
      ;;
  esac
  return 0
}

dispatch_fullscreen() {
  case "${COMPOSITOR:-}" in
    niri)
      _niri_window_id || { _dispatch_noop; return 0; }
      _niri_dispatch msg action fullscreen-window --id "$_WIN_TOKEN"
      ;;
    none)
      _dispatch_noop
      ;;
    ''|hypr)
      # mode "0" = true edge-to-edge fullscreen; no window arg — acts on the
      # focused window, which is why dispatch_focus runs first (engine:1121).
      _hypr_dispatch dispatch fullscreen "0"
      ;;
  esac
  return 0
}

dispatch_resize() {
  local w="$1" h="$2"
  case "${COMPOSITOR:-}" in
    niri)
      _niri_window_id || { _dispatch_noop; return 0; }
      _niri_dispatch msg action set-window-width --id "$_WIN_TOKEN" "$w"
      _niri_dispatch msg action set-window-height --id "$_WIN_TOKEN" "$h"
      ;;
    none)
      _dispatch_noop
      ;;
    ''|hypr)
      _hypr_dispatch dispatch resizewindowpixel "exact ${w} ${h},class:${WM_CLASS:-}"
      ;;
  esac
  return 0
}

dispatch_move() {
  local x="$1" y="$2"
  case "${COMPOSITOR:-}" in
    niri)
      _niri_window_id || { _dispatch_noop; return 0; }
      _niri_dispatch msg action move-floating-window --id "$_WIN_TOKEN" -x "$x" -y "$y"
      ;;
    none)
      _dispatch_noop
      ;;
    ''|hypr)
      _hypr_dispatch dispatch movewindowpixel "exact ${x} ${y},class:${WM_CLASS:-}"
      ;;
  esac
  return 0
}

dispatch_move_to_output() {
  local output="$1"
  case "${COMPOSITOR:-}" in
    niri)
      _niri_window_id || { _dispatch_noop; return 0; }
      # D8 live gate (openspec compositor-aware checklist.md, 2026-11-17):
      # this niri build has NO move-window-to-output action — the action is
      # move-window-to-monitor, and THIS action takes --id (--window-id is
      # rejected for it; only move-window-to-workspace accepts --window-id).
      _niri_dispatch msg action move-window-to-monitor --id "$_WIN_TOKEN" "$output"
      ;;
    none)
      _dispatch_noop
      ;;
    ''|hypr)
      _hypr_dispatch dispatch movetoworkspacesilent "mon:${output},class:${WM_CLASS:-}"
      ;;
  esac
  return 0
}

# resolve_trailing_workspace (S7) — niri trailing-workspace REF for an output
# -------------------------------------------------------------------------
# monitor-layout-menu PR3 (S7, T7): under niri the RDP window must land in a
# FRESH trailing workspace of the selected output, isolated from the
# user's working workspaces. LIVE-VERIFIED 2026-11-17 (niri 26.04, 8ed0da4,
# compositor-aware checklist gate): `move-window-to-workspace --window-id
# <id> <max_idx+1>` CREATES a new workspace at the end of that output
# (DP-5 idx 1–5 → created idx 6) — so the REF is simply max(idx)+1 of the
# output's own workspaces, as a STRING token ready for dispatch_move_to_ws.
#
#   $1  output id (the canonical niri output NAME, e.g. "DP-5")
#
# Prints "<max_idx+1>" and returns 0. Returns 1 (prints nothing) for an
# empty arg, a failed/unparsable `niri msg --json workspaces`, or an
# output with zero workspaces — the caller then falls back to the plain
# dispatch_move_to_output (S4 monitor move alone; never a guessed ws).
#
# Niri-only concern, layered like the other backend query helpers
# (_monitors_niri / _modes_niri: no internal COMPOSITOR guard — the ENGINE
# calls it only inside its `[ "${COMPOSITOR:-}" = "niri" ]` placement
# block). Cache-first like the canon/modes layers (`_CANON_WS`): one IPC
# per query type per run; the raw array is cached verbatim, per-output
# filtering happens per call in jq (strings via --arg, no eval). The
# scratchpad row (output:null) can never match a real output name.
resolve_trailing_workspace() {
  local output="$1" raw max_idx
  [ -n "$output" ] || return 1
  if [ -n "${_CANON_WS:-}" ]; then
    raw="$_CANON_WS"
  else
    raw=$(niri msg --json workspaces 2>/dev/null) || raw=''
    # shellcheck disable=SC2034  # trailing-ws cache read on every later call
    _CANON_WS="$raw"
  fi
  max_idx=$(printf '%s' "$raw" | jq -r --arg o "$output" '
    [ .[] | select(((.output // "") == $o) and (.idx != null)) | .idx ]
    | if length == 0 then empty else max end' 2>/dev/null) || return 1
  [[ "$max_idx" =~ ^[0-9]+$ ]] || return 1
  printf '%s\n' "$((max_idx + 1))"
}

# -------------------------------------------------------------------------
# Output MODES layer — monitor-layout-menu PR3-QS (S9, T5b)
# -------------------------------------------------------------------------
# Per-output available modes for the pre-connect map panel's resolution
# picker (spec screen-layout-menu::"Output resolution control (S9)"). The
# modes MUST come from the backend's own output data (never invented), the
# applied change is LIVE (the compositor validates and rejects invalid
# modes), and nothing persists destructively (hypr `keyword` is
# runtime-only; niri's temporary config change is forgotten on the next
# config reload — pinned by its own `--help` text).
#
# Data contract (pinned by tests/output-mode.bats):
#   { "<output-id>": { "current": "<WxH@Hz>"|null,
#                      "modes":    ["<WxH@Hz>", ...] } }
#   - modes: the backend's verbatim WxH@Hz strings where it reports strings
#     (hypr availableModes, kde `Modes:` line); niri reports numeric fields,
#     so the string is composed as WxH@<Hz> with Hz rounded at mHz
#     precision (60.0 → "60") — the exact token the pinned
#     `niri msg output <o> mode <MODE>` command accepts.
#   - current: a string-identical member of `modes` when derivable, so the
#     QML picker can highlight it (and the map label can show its WxH);
#     null when not derivable. hypr: WxH-prefix + Hz-numeric match against
#     availableModes (fallback: first WxH-prefix entry); niri: per-mode
#     is_current flag; kde: the `*` marker on the Modes line.
#   - ACTIVE-only (S2): the same exclusion predicate as the monitor
#     adapters — hypr `.disabled`, kde disabled/mirrored blocks — plus any
#     output reporting zero modes is absent from the object.
#   - Degradation: ANY unparsable/failed fetch → `{}` with rc 0, never an
#     abort (same value-fallback discipline as the monitor adapters).

# _modes_hypr — availableModes from the hypr raw monitors array (S9)
#
# Input: `hyprctl monitors -j` (probe cache if warm, else a plain fetch —
# same cache discipline as _monitors_hypr). hypr reports the current mode
# as scalar width/height/refreshRate fields, so `current` is derived by
# matching the WxH-prefix entries of availableModes and picking the one
# whose Hz is numerically within 0.05 of refreshRate; when no Hz matches
# (format drift between Hyprland versions), the first WxH-prefix entry is
# the documented fallback — still a real backend mode, never invented.
# jq has no printf, so no Hz reformatting happens: the mode strings stay
# byte-verbatim availableModes entries.
_modes_hypr() {
  local raw
  if [ -n "${_PROBE_JSON_HYPR:-}" ]; then
    raw="$_PROBE_JSON_HYPR"
  else
    raw=$(hyprctl monitors -j 2>/dev/null) || raw=''
  fi
  printf '%s' "$raw" | jq -c '
    [ .[]
      | select((.disabled // false) | not)
      | ((.availableModes // []) | map(tostring)) as $am
      | select(($am | length) > 0)
      | ( (.width | tostring) + "x" + (.height | tostring) + "@" ) as $prefix
      | (.refreshRate // 0) as $rr
      | ( [ $am[]
            | select(startswith($prefix))
            | ((split("@")[1] | tonumber?) // -1) as $hz
            | select((($hz - $rr) < 0.05) and (($rr - $hz) < 0.05)) ][0]
          // ( [ $am[] | select(startswith($prefix)) ][0] // null ) ) as $cur
      | { name: .name, current: $cur, modes: $am } ]
    | map({ (.name): { current: .current, modes: .modes } })
    | add // {}
  ' 2>/dev/null || printf '{}'
}

# _modes_niri — modes composed from the niri numeric mode objects (S9)
#
# Input: `niri msg --json outputs` (object keyed by output NAME — probe
# cache if warm, else a plain fetch). Shape handling (L9-d, live-capture
# verified on niri 26.04 2026-11-17, READ-ONLY query):
#   - CURRENT MARKING IS INDEX-ONLY: niri 26.04 carries a TOP-LEVEL
#     `current_mode: <index>` per output and the modes array has NO
#     is_current flag (the ≤25.x per-mode flag is gone from the IPC).
#     The current mode token is modes[current_mode]; a null/absent or
#     out-of-range index degrades to null (modes still offered, no
#     highlight) — guarded because 0 is a valid index. The marker reads
#     the RAW composed array, so it stays correct across the L10 dedupe
#     below (the marker's token string always survives: the dedupe keeps
#     the first occurrence of every distinct token).
#   - refresh_rate units: 26.04 reports an INTEGER in mHz (60000 = 60 Hz);
#     ≤25.x reported Hz f64 (60.0). Both compose identically: values
#     ≥1000 are already mHz → divided by 1000; smaller values are Hz f64
#     → scaled by 1000 and rounded (no real mode reaches 1000 Hz, so the
#     threshold is unambiguous). The set-mode token is composed as WxH@Hz
#     with Hz at mHz precision: niri parses the token, so the formatting
#     only needs to survive a float round-trip — mHz rounding removes the
#     59.940000534-style noise.
#   - DEDUPE (L10): the live list can carry mode objects that compose to
#     the SAME token after rounding (the picker showed 3× "1920x1080@60").
#     The composed modes list is DEDUPED preserving FIRST-OCCURRENCE order
#     (jq `unique` sorts — wrong here; the picker's order must follow the
#     backend's own mode order).
# Outputs without logical geometry (mirrored detection, same predicate as
# _monitors_niri) or with zero modes are excluded (nothing to offer the
# picker).
_modes_niri() {
  local out_raw
  if [ -n "${_PROBE_JSON_NIRI:-}" ]; then
    out_raw="$_PROBE_JSON_NIRI"
  else
    out_raw=$(niri msg --json outputs 2>/dev/null) || out_raw=''
  fi
  printf '%s' "$out_raw" | jq -c '
    [ to_entries[]
      | select((.value.logical // null) != null)
      | select(((.value.modes // []) | length) > 0)
      | ( [ .value.modes[]
            | ( ((.width | tostring) + "x" + (.height | tostring) + "@"
                 + ( .refresh_rate as $r
                     | (((if $r >= 1000 then $r else $r * 1000 end)
                          | round) / 1000) | tostring )) ) ] ) as $toks
      | ( $toks
          | reduce .[] as $t ([]; if (index($t) == null) then . + [$t] else . end) ) as $uniq
      | { name: .key,
          current: ( (.value.current_mode // null) as $cm
                     | if ($cm | type) == "number" and $cm >= 0
                          and $cm < ($toks | length)
                       then $toks[$cm] else null end ),
          modes: $uniq } ]
    | map({ (.name): { current: .current, modes: .modes } })
    | add // {}
  ' 2>/dev/null || printf '{}'
}

# _modes_kde — modes parsed from the kscreen-doctor `Modes:` line (S9)
#
# Input: the DETECTION probe's cached text (_PROBE_TEXT_KDE) or a fresh
# fetch — `timeout 5 kscreen-doctor -o`, timeout MANDATORY on EVERY
# kscreen-doctor call (it can hang on a null config). The ANSI strip and
# the enabled/non-mirrored anchor discipline are identical to
# _monitors_kde. Each mode token is `idx:WxH@Hz` with `*` (current) and
# `!` (preferred) markers — the idx prefix and markers are stripped for
# the contract strings; the idx column is kept in the _KDE_MODE_TSV
# side-cache because the kde set-mode command needs it
# (kscreen-doctor output.<name>.mode.<idx>).
_modes_kde() {
  local raw rows entry
  if [ -n "${_PROBE_TEXT_KDE:-}" ]; then
    raw="$_PROBE_TEXT_KDE"
  else
    raw=$(timeout 5 kscreen-doctor -o 2>/dev/null) || raw=''
  fi
  # Strip the unconditional ANSI coloring before any anchoring.
  raw=$(printf '%s' "$raw" | sed $'s/\033\[[0-9;]*m//g') || raw=''
  # One TSV row per ENABLED, non-mirrored output MODE:
  #   name <TAB> idx <TAB> WxH@Hz <TAB> iscur(0|1)
  rows=$(printf '%s' "$raw" | awk '
    /^Output: / { name=$3; status=$5; repl=0; next }
    /replication[[:space:]]+source:[0-9]/ {
      match($0, /source:[0-9]+/)
      repl = substr($0, RSTART+7, RLENGTH-7) + 0
      next
    }
    /^[[:space:]]*Modes:/ {
      if (name != "" && status == "enabled" && repl == 0) {
        line = $0
        sub(/^[[:space:]]*Modes:[[:space:]]*/, "", line)
        n = split(line, toks, /[[:space:]]+/)
        for (i = 1; i <= n; i++) {
          t = toks[i]
          if (t == "") continue
          split(t, a, ":")
          idx = a[1]; m = a[2]
          if (m == "") continue
          iscur = (index(t, "*") > 0) ? 1 : 0
          gsub(/[*!]/, "", m)
          printf "%s\t%s\t%s\t%d\n", name, idx, m, iscur
        }
      }
      next
    }
  ') || rows=''
  # Side-cache: the idx column the kde set-mode dispatch resolves from
  # (single parse authority for the kde mode surface).
  # shellcheck disable=SC2034  # read by dispatch_set_output_mode kde arm
  _KDE_MODE_TSV="$rows"
  local -a entries=()
  while IFS=$'\t' read -r name idx mode iscur; do
    [ -n "$name" ] || continue
    # Strings via --arg; the flag via --argjson ONLY after the strict
    # 0|1 check (parse_env_safe spirit — nothing is ever interpreted as
    # jq code).
    case "$iscur" in
      0|1) : ;;
      *)   iscur=0 ;;
    esac
    entry=$(jq -cn --arg id "$name" --arg mode "$mode" --arg idx "$idx" \
      --argjson iscur "$iscur" \
      '{id:$id, idx:$idx, mode:$mode, iscur:$iscur}') || entry=''
    # if/then/fi (not `[ ] && append`): the loop body must return rc 0
    # even on the skip path — a trailing rc 1 under set -e would abort the
    # caller (same trap tests/verbose-mode.bats pins for log_event).
    if [ -n "$entry" ]; then entries+=("$entry"); fi
  done <<< "$rows"
  if [ "${#entries[@]}" -gt 0 ]; then
    # -s slurps the newline-separated entry rows into ONE array (the
    # group_by below is per-document; _monitors_kde uses the same -cs form).
    # iscur arrives as the JSON NUMBER 1/0 (--argjson after the strict
    # 0|1 case allowlist), so the current-mode select compares against 1.
    printf '%s\n' "${entries[@]}" | jq -cs '
      [ group_by(.id)[]
        | { name: .[0].id,
            modes: map(.mode),
            current: ( [ .[] | select(.iscur == 1) ][0].mode // null ) } ]
      | map({ (.name): { current: .current, modes: .modes } })
      | add // {}
    ' 2>/dev/null || printf '{}'
  else
    printf '{}'
  fi
}

# get_output_modes_json (S9) — ONE per-output modes object, any backend
#
# Prints the modes object and caches it in _CANON_MODES (lazy — same D4
# discipline as _CANON_MONITORS: ≤1 IPC per query type per run).
# COMPOSITOR='' (unset) behaves as hypr; COMPOSITOR=none → `{}` (degraded
# mode offers nothing). See the layer header for the full data contract.
get_output_modes_json() {
  if [ -n "${_CANON_MODES:-}" ]; then
    printf '%s' "$_CANON_MODES"
    return 0
  fi
  local out='{}'
  case "${COMPOSITOR:-}" in
    niri)    out=$(_modes_niri) || out='{}' ;;
    kde)     out=$(_modes_kde)  || out='{}' ;;
    none)    out='{}' ;;
    ''|hypr) out=$(_modes_hypr) || out='{}' ;;
    *)       out='{}' ;;
  esac
  # Guard the empty capture WITHOUT a nested-brace default: `${out:-{}}`
  # would terminate the expansion at the first `}` (default `{` + a leaked
  # literal `}` → `{}}` — malformed JSON).
  if [ -z "$out" ]; then out='{}'; fi
  # shellcheck disable=SC2034  # modes cache read on every later call
  _CANON_MODES="$out"
  printf '%s' "$_CANON_MODES"
}

# resolve_output_mode (S9) — pure validation/normalization of a mode pick
#
#   $1  the get_output_modes_json object
#   $2  output id
#   $3  user-supplied mode token
#
# Prints the canonical WxH@Hz string and returns 0 when:
#   - the token matches a listed mode EXACTLY, or
#   - the token carries no "@" (WxH-only) and expands to exactly ONE
#     listed WxH@Hz mode of that output (a second Hz variant makes it
#     ambiguous → rc 1).
# Returns 1 (prints nothing) for an unknown output, an unknown token, an
# ambiguous WxH, or empty args. The lib stays SILENT on failure — the
# ENGINE owns the user-facing stderr text (mirror of the --expand error
# style). Pure: no IPC, no globals, no eval; strings travel via --arg and
# comparisons are jq string ops only.
resolve_output_mode() {
  local modes_json="$1" output="$2" mode="$3"
  [ -n "$modes_json" ] && [ -n "$output" ] && [ -n "$mode" ] || return 1
  printf '%s' "$modes_json" | jq -re --arg o "$output" --arg m "$mode" '
    .[$o] as $e
    | if ($e // null) == null then empty
      elif (($e.modes // []) | index($m)) != null then $m
      elif ($m | contains("@")) then empty
      else ( [ $e.modes[] | select(startswith($m + "@")) ] as $cands
             | if ($cands | length) == 1 then $cands[0] else empty end )
      end' 2>/dev/null
}

# dispatch_set_output_mode (S9) — live per-backend mode change
#
#   $1  output id (the canonical/backends' stable selection token)
#   $2  mode token, canonical WxH[@Hz] (as resolved by resolve_output_mode
#       on the engine path; a direct caller may pass WxH-only and the kde
#       arm expands it the same way)
#
# Backend argv (all pinned in tests/output-mode.bats; the wrappers carry
# the documented-cosmetic `|| true` — a compositor that rejects a mode
# keeps the current one and the caller never aborts):
#   niri: niri msg output <name> mode <WxH[@Hz]>      (read-only help probe
#         pinned 2026-11-17: "Usage: niri msg output <OUTPUT> mode <MODE>")
#   kde:  timeout 5 kscreen-doctor output.<name>.mode.<idx> — idx resolved
#         from the _KDE_MODE_TSV parse (_modes_kde) by EXACT WxH@Hz match;
#         timeout MANDATORY on every kscreen-doctor call
#   hypr: hyprctl keyword monitor <name>,<WxH[@Hz]>,<x>x<y>,<scale> —
#         position/scale composed from the canonical model (get_monitors_json)
#         so the mode change preserves the layout the map drew; `keyword`
#         is runtime-only, never persisted to hypr.conf
#   none: _dispatch_noop (one WARN, zero IPC, rc 0)
dispatch_set_output_mode() {
  local output="$1" mode="$2"
  case "${COMPOSITOR:-}" in
    niri)
      _niri_dispatch msg output "$output" mode "$mode"
      ;;
    kde)
      local _kmodes _kfull _kidx
      _kmodes=$(get_output_modes_json)
      if ! _kfull=$(resolve_output_mode "$_kmodes" "$output" "$mode"); then
        log_event "WARN" "unknown output/mode '${output}' '${mode}' for kscreen-doctor; mode change skipped"
        return 0
      fi
      # Ensure the idx side-cache matches the modes we just resolved from
      # (re-parse is cache-warm — the probe payload is already in memory).
      if [ -z "${_KDE_MODE_TSV:-}" ]; then
        _modes_kde >/dev/null || true
      fi
      _kidx=$(printf '%s' "${_KDE_MODE_TSV:-}" | awk -F '\t' -v o="$output" -v m="$_kfull" \
        '$1 == o && $3 == m { print $2; exit }') || _kidx=''
      if [ -z "$_kidx" ]; then
        log_event "WARN" "no kscreen-doctor mode index for output '${output}' mode '${_kfull}'; mode change skipped"
        return 0
      fi
      # Documented-cosmetic dispatch class: kscreen-doctor rejecting the
      # mode keeps the current one; never aborts the caller.
      timeout 5 kscreen-doctor "output.${output}.mode.${_kidx}" &>/dev/null || true
      ;;
    none)
      _dispatch_noop
      ;;
    ''|hypr)
      local _hm _hgeom
      _hm=$(get_monitors_json)
      _hgeom=$(printf '%s' "$_hm" | jq -re --arg id "$output" '
        [ .[] | select(.id == $id) ]
        | if length > 0
          then "\(.[0].x)x\(.[0].y),\(.[0].scale | tostring)"
          else empty end' 2>/dev/null) || _hgeom=''
      if [ -z "$_hgeom" ]; then
        log_event "WARN" "no canonical geometry for output '${output}'; mode change skipped"
        return 0
      fi
      _hypr_dispatch keyword monitor "${output},${mode},${_hgeom}"
      ;;
  esac
  return 0
}

# sdl_monitor_ids_for — map SELECTED canonical monitors to the SDL client's
# OWN monitor ids (monitor-layout-menu T10-G / L11).
#
# Why: sdl-freerdp3 numbers monitors itself (1-based) and, without
# `/monitors:`, `/multimon` auto-detects ALL of them — so selecting 1-2
# screens still opened windows on every screen (live: "Update size to
# 6400x1440"). `sdl-freerdp3 /list:monitor` prints, per monitor:
#     * [1] [DP-3 24"] 1920x1080<TAB>+0+0
# This resolves each selected canonical id to its SDL id — by output name
# (the 2nd bracket is either `DP-3 24"` on the x11 backend or `Make - Model -
# DP-3` on the wayland backend; the canonical id is matched as the bracket
# itself, its first word, or its last ` - ` segment), falling back to the
# logical ORIGIN x,y — and returns the ids as csv ORDERED BY X
# (physical left-to-right), never in selection order and never including a
# monitor that was not selected.
#
# usage: sdl_monitor_ids_for <canonical_monitors_json> <selected_ids_csv>
# stdout: "1,2" ; rc!=0 (and empty stdout) when the list is unavailable, a
# selected monitor has no SDL match, or an input is empty — the caller
# degrades (auto-detect + WARN), never aborts. The list is cached in
# _SDL_MON_RAW (or pre-seeded via _PROBE_TEXT_SDL for tests); the live fetch
# runs under `timeout` (a hung client must never block the launch).
sdl_monitor_ids_for() {
  local canon="${1:-}" csv="${2:-}" raw rows out
  [ -n "$canon" ] && [ -n "$csv" ] || return 1
  if [ -n "${_PROBE_TEXT_SDL:-}" ]; then
    raw="$_PROBE_TEXT_SDL"
  elif [ -n "${_SDL_MON_RAW:-}" ]; then
    raw="$_SDL_MON_RAW"
  else
    # FreeRDP's listing commands print the list and then exit NON-ZERO
    # (live: `sdl-freerdp3 /list:monitor` -> rc=255 after a valid listing),
    # so the rc is deliberately ignored here and the OUTPUT is validated by
    # the parse below instead. `timeout` still bounds a hung client.
    #
    # The listing MUST use the SAME video backend the launched client uses
    # (engine: SDL_VIDEODRIVER=wayland). SDL numbers monitors per backend —
    # live: the x11 (XWayland, DISPLAY set) listing gives DP-3=1 DP-8=2
    # DP-7=3 while the wayland one gives DP-8=3 DP-3=4 DP-7=5 — so asking
    # the wrong backend would hand the client the ids of OTHER monitors.
    raw=$(SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-wayland}" timeout 8 sdl-freerdp3 /list:monitor 2>/dev/null || true)
    [ -n "$raw" ] && _SDL_MON_RAW="$raw"
  fi
  [ -n "$raw" ] || return 1
  # id <TAB> name <TAB> w <TAB> h <TAB> x <TAB> y  (x/y keep their sign)
  rows=$(printf '%s\n' "$raw" | sed -nE \
    's/^[[:space:]*]*\[([0-9]+)\][[:space:]]+\[([^]]*)\][[:space:]]+([0-9]+)x([0-9]+)[[:space:]]+([+-][0-9]+)([+-][0-9]+).*$/\1\t\2\t\3\t\4\t\5\t\6/p') || rows=''
  [ -n "$rows" ] || return 1
  out=$(jq -rn --argjson mons "$canon" --arg ids "$csv" --arg rows "$rows" '
      ($ids | split(",") | map(select(length > 0))) as $sel
    | ($rows | split("\n") | map(select(length > 0) | split("\t")
        | { id: .[0], name: .[1],
            x: (.[4] | tonumber), y: (.[5] | tonumber) })) as $sdl
    | [ $sel[] as $s
        | ([ $mons[] | select((.id | tostring) == $s) ][0]) as $m
        | if $m == null then error("unknown selected monitor") else
            ([ $sdl[] | select(.name == ($m.id | tostring)
                               or (.name | startswith(($m.id | tostring) + " "))
                               or (.name | endswith(" - " + ($m.id | tostring)))) ][0]
             // [ $sdl[] | select(.x == $m.x and .y == $m.y) ][0]) as $hit
            | if $hit == null then error("no sdl match")
              else { x: $m.x, sdl: $hit.id } end
          end ]
    | sort_by(.x) | map(.sdl) | join(",")' 2>/dev/null) || return 1
  [ -n "$out" ] || return 1
  printf '%s' "$out"
}

# compute_fit_geometry — window size + local position that fits a fixed RDP
# canvas into ONE monitor (monitor-layout-menu T11-A, S10 / L13 / L15).
#
# Why: under niri a window cannot cross monitors (verified visually), so a
# fixed RDP resolution — or the combined "one full monitor" canvas — is shown
# as ONE window on ONE monitor, scaled to fit. sdl-freerdp3 has no
# letterbox/stretch flag (only /size, +dynamic-resolution, /smart-sizing), so
# the fit is realized with the WINDOW GEOMETRY itself:
#   bands   = the window keeps the remote aspect ratio, fitted and centered
#             (the unused area stays empty = the "bands")
#   stretch = the window fills the usable monitor area
#
# usage: compute_fit_geometry <mon_w> <mon_h> <rdp_w> <rdp_h> [fit] [margin_top]
#   fit        bands (default, also when empty) | stretch
#   margin_top rows reserved at the top for a bar zone (default 0); niri
#              clamps floating windows below its layer-shell bar (live: y=26)
# stdout: "<win_w> <win_h> <x> <y>" — x,y in MONITOR coordinates (y already
#   includes margin_top). NOTE for niri callers: move-floating-window takes
#   WORK-AREA coordinates (measured live: -y 0 lands at y=26 under the bar),
#   so the caller subtracts margin_top from y before moving.
# Integer math only (floor). rc!=0 and NO stdout on any invalid input.
compute_fit_geometry() {
  local mw="${1:-}" mh="${2:-}" rw="${3:-}" rh="${4:-}" fit="${5:-bands}" mt="${6:-0}"
  local v ah w h x y
  [ -n "$fit" ] || fit=bands
  [ -n "$mt" ] || mt=0
  for v in "$mw" "$mh" "$rw" "$rh" "$mt"; do
    [[ "$v" =~ ^[0-9]+$ ]] || return 1
  done
  # Digit runs are bounded BEFORE any arithmetic and normalized to plain
  # decimals: the margin comes from the environment (RDP_BAR_MARGIN), and in
  # bash arithmetic "08" is an invalid octal literal while "026" silently
  # means 22.
  for v in "$mw" "$mh" "$rw" "$rh" "$mt"; do
    [ "${#v}" -le 9 ] || return 1
  done
  mw=$((10#$mw)); mh=$((10#$mh)); rw=$((10#$rw)); rh=$((10#$rh)); mt=$((10#$mt))
  [ "$mw" -gt 0 ] && [ "$mh" -gt 0 ] && [ "$rw" -gt 0 ] && [ "$rh" -gt 0 ] || return 1
  ah=$((mh - mt))
  [ "$ah" -gt 0 ] || return 1
  case "$fit" in
    stretch)
      w="$mw"; h="$ah"; x=0; y="$mt"
      ;;
    bands)
      # width-limited when mw/rw <= ah/rh  <=>  mw*rh <= ah*rw
      if [ $((mw * rh)) -le $((ah * rw)) ]; then
        w="$mw"
        h=$((mw * rh / rw))
      else
        h="$ah"
        w=$((ah * rw / rh))
      fi
      [ "$w" -gt 0 ] && [ "$h" -gt 0 ] || return 1
      x=$(((mw - w) / 2))
      y=$((mt + (ah - h) / 2))
      ;;
    *)
      return 1
      ;;
  esac
  printf '%s %s %s %s' "$w" "$h" "$x" "$y"
}

# parse_rdp_size — validate the RDP_SIZE profile value (monitor-layout-menu
# T11-A2b, S10). A fixed remote resolution must be a clean `<w>x<h>`.
#
# usage: parse_rdp_size <value>
# stdout: "<w> <h>" as plain DECIMALS (leading zeros normalized — bash would
#   otherwise read 0108 as an invalid octal literal) and rc 0; rc!=0 and NO
#   stdout for anything else: empty, non-numeric, a zero side, extra parts,
#   surrounding whitespace, or a side above 32766 (the RDP desktop limit).
# The digit-run length is bounded BEFORE any arithmetic so an absurd value
# can never wrap bash's 64-bit math silently. The engine WARNs and stays in
# dynamic-resolution when this fails — never an abort.
parse_rdp_size() {
  local v="${1:-}" pw ph w h
  [[ "$v" =~ ^([0-9]+)x([0-9]+)$ ]] || return 1
  pw="${BASH_REMATCH[1]}"
  ph="${BASH_REMATCH[2]}"
  [ "${#pw}" -le 9 ] && [ "${#ph}" -le 9 ] || return 1
  w=$((10#$pw))
  h=$((10#$ph))
  [ "$w" -gt 0 ] && [ "$h" -gt 0 ] && [ "$w" -le 32766 ] && [ "$h" -le 32766 ] || return 1
  printf '%s %s' "$w" "$h"
}
