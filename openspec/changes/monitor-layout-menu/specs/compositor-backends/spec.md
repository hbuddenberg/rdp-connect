# Delta for compositor-backends

## ADDED Requirements

### Requirement: KDE Plasma Wayland backend (kscreen-doctor, synthetic fixtures)

The lib MUST expose a kde adapter (`_monitors_kde`) that parses `kscreen-doctor
-o` into the ONE canonical logical shape `[{id, desc, x, y, w, h, scale,
ws_ref}]`, including ONLY outputs reported enabled. Because no KDE hardware is
available (feature doc L2), the parser MUST be developed against frozen
synthetic fixtures `tests/fixtures/compositor/kde-*.json`; live verification on
real Plasma Wayland is DEFERRED to an MV gate (precedent: the niri gate in
`compositor-aware`) and MUST NOT block the parse contract from shipping. The
physical→logical conversion for fractional scale MUST live ONLY inside the kde
adapter (mirror of the hypr-only `/scale` rule). Unparsable geometry or scale
MUST WARN and degrade (scale → 100%) instead of aborting under strict mode.
Window placement under kde MUST follow the T3 research outcome (KWin scripting
vs kdotool) or ship documented degraded (WARN + no-op) until live-verified.

#### Scenario: Synthetic fixture parses enabled-only to canonical

- GIVEN a frozen kde fixture with one enabled output (geometry + fractional scale) and one disabled output
- WHEN the kde adapter emits canonical output
- THEN the array contains exactly the enabled entry, with logical w/h and scale converted inside the adapter
- AND (@test `compositor-backends.bats::kde_fixture_to_canonical_enabled_only`)

#### Scenario: Unparsable scale degrades instead of aborting

- GIVEN a fixture with unparsable scale tokens, under `set -euo pipefail`
- WHEN the kde adapter parses
- THEN exactly one WARN is logged, scale falls back to 100%, and the engine continues
- AND (@test `compositor-backends.bats::kde_unparsable_scale_degrades`)

#### Scenario: LIVE — deferred MV gate on Plasma Wayland

- GIVEN a KDE Plasma Wayland MV (no hardware, per L2)
- WHEN the deferred live gate runs
- THEN real `kscreen-doctor -o` output matches the frozen fixture assumptions and placement is wired per the T3 outcome OR ships explicitly degraded
- AND (LIVE checklist artifact: kde deferred-gate column)

### Requirement: Active outputs only (all backends)

Every backend adapter (hypr, niri, kde) MUST emit only ACTIVE/enabled outputs in
the canonical model, and the pre-connect menu MUST offer exactly that set (S2).
Inactive, disabled, or otherwise non-present monitors MUST NOT appear in any
menu surface (Quickshell chips, fallback wofi/walker lines) and MUST NOT be
selectable.

#### Scenario: Disabled hypr monitor excluded

- GIVEN a hypr `monitors -j` fixture containing a disabled monitor entry
- WHEN the hypr adapter emits canonical output
- THEN only enabled monitors appear, with established hypr ordering preserved
- AND (@test `compositor-backends.bats::hypr_disabled_monitor_excluded`)

#### Scenario: Inactive niri output excluded

- GIVEN a `niri msg --json outputs` fixture containing an inactive/disabled output
- WHEN the niri adapter emits canonical output
- THEN only active outputs appear, deterministic order (logical x, then y) intact
- AND (@test `compositor-backends.bats::niri_inactive_output_excluded`)

#### Scenario: Menu offers exactly the canonical set

- GIVEN canonical fixtures per backend containing inactive entries
- WHEN the pre-connect menu builds its selectable set
- THEN the menu contains exactly one entry per active monitor and nothing else
- AND (@test `precheck-menu.bats::menu_offers_canonical_active_set`)

### Requirement: Detection gains the kde candidate (probe-decided)

`detect_compositor()` MUST extend the candidate set from {`hypr`, `niri`,
`none`} to {`hypr`, `niri`, `kde`, `none`}. KDE hints (`XDG_CURRENT_DESKTOP`
plasma/KDE markers) MUST only order the candidates — the decision MUST come
from a probe, mirroring the existing probe-decided rule. Since
`kscreen-doctor -o` emits human-readable text (NOT JSON), the kde validity
probe MUST be a documented text-shape check (rc=0 plus expected output
markers), never a `jq -e .` pipe. If no probe yields valid evidence, the
engine MUST set `COMPOSITOR=none` exactly as before. Detection MUST NOT abort
the engine.

#### Scenario: KDE Plasma Wayland session detected via text probe

- GIVEN hints ordering kde first and a PATH-shadowed `kscreen-doctor()` mock emitting documented text with rc=0
- WHEN detection runs
- THEN `COMPOSITOR=kde`
- AND (@test `compositor-backends.bats::detect_kde_via_text_probe`)

#### Scenario: Hint never decides alone

- GIVEN `XDG_CURRENT_DESKTOP` naming KDE/plasma but the kscreen-doctor probe fails
- WHEN detection runs
- THEN kde is rejected on probe evidence and the result is `hypr`, `niri`, or `none` per the probes
- AND (@test `compositor-backends.bats::kde_hint_does_not_decide`)

#### Scenario: Wrong-session probe failure does not crash strict mode

- GIVEN a `kscreen-doctor()` mock returning rc=1 plain text (wrong session) under `set -euo pipefail`
- WHEN detection runs
- THEN no abort occurs, remaining candidates are probed per hint order, and the result follows the probes
- AND (@test `compositor-backends.bats::kde_probe_failure_no_crash`)
