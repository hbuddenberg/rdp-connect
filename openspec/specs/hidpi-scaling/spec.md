# hidpi-scaling Capability Spec

> The engine computes HiDPI desktop-scale flags for `xfreerdp3` without spawning
> `bc` or `python3`. Scale math uses `jq` (already a hard dependency) and bash
> arithmetic. This capability exists because the original implementation silently
> disabled HiDPI scaling on every minimal Arch/Omarchy install that did not pull
> `bc`, leaving users with blurry RDP at 200% scale and no warning.

## Requirements

### Requirement: Pure-bash HiDPI math (no bc, no python3)

The engine MUST compute the desktop scale percentage WITHOUT invoking `bc` or
`python3`. Scale extraction from `hyprctl monitors -j` MUST use `jq` (already a
required dependency). Conversion from the float `scale` to an integer percentage
MUST be performed via bash arithmetic on integer-stripped values (e.g. strip the
dot from `1.5` to compare `150` against `100`), or via `jq` integer math. The
engine MUST NOT spawn `bc` or `python3` on any code path.

#### Scenario: HiDPI monitor receives /scale-desktop on bc-less box

- GIVEN a monitor whose `hyprctl monitors -j` reports `scale: 2` AND `bc` is not installed AND `python3` is not installed
- WHEN the engine computes DPI flags
- THEN `DPI_FLAGS` is an array containing `/scale-desktop:200` and `/smart-sizing`
- AND neither `bc` nor `python3` was invoked (verify via `strace -f -e execve`)
- AND (manual-verify: `PATH` with `bc`/`python3` removed; run engine; check log line `Aplicando /scale-desktop:200`)

#### Scenario: Fractional scale rounds to integer percent

- GIVEN a monitor reporting `scale: 1.5`
- WHEN the engine computes the percentage
- THEN `DPI_FLAGS` contains `/scale-desktop:150` (or the documented rounding rule applied)
- AND (manual-verify: temporarily set scale 1.5 in Hyprland; observe the emitted flag)

#### Scenario: Scale of 1 emits no DPI flags

- GIVEN a monitor reporting `scale: 1` (or `1.0`)
- WHEN the engine computes DPI flags
- THEN `DPI_FLAGS` is an empty array and no `/scale-desktop` flag is passed to xfreerdp3

### Requirement: Safe fallback when scale cannot be determined

If the scale cannot be parsed from `hyprctl monitors -j` (missing field, `null`,
non-numeric, or `jq` returns empty), the engine MUST default to `100%` (i.e. no
`/scale-desktop` flag) and MUST log a `WARN`-level entry naming the unparsable
value. The engine MUST NOT abort the session on a scale-parse failure.

#### Scenario: null scale falls back with warning

- GIVEN `hyprctl monitors -j` returns a monitor object with `scale: null`
- WHEN the engine computes DPI flags
- THEN `DPI_FLAGS` is empty (treated as 100%)
- AND a `WARN` log line is written naming `null` as the unparsable scale
- AND the session proceeds to launch xfreerdp3
- AND (manual-verify: pipe a stub `hyprctl` returning `scale: null`; check log for WARN and confirm session launch)

#### Scenario: Non-numeric scale falls back with warning

- GIVEN `hyprctl monitors -j` returns `"scale": "auto"`
- WHEN the engine computes DPI flags
- THEN the engine falls back to 100% with a `WARN` log line and does NOT abort

### Requirement: Single-mode smart-sizing canvas anchor

In single mode with smart-sizing active (`/smart-sizing` in the extra flags)
and no `/size:` flag already present in `MON_FLAGS`, the engine MUST anchor
the canvas to the TARGET monitor's NATIVE PHYSICAL resolution: the monitor's
logical `w`/`h` multiplied by its `scale` (null, non-numeric or `<= 0` scale
counts as `1`). The target monitor is resolved from the canonical model by
exact id, then exact description, then case-insensitive description
substring; an empty or unmatched token falls back to the first monitor (the
same monitor the DPI scale is read from). The physical-to-logical
conversion (division by the monitor scale) MUST stay confined to the
Hyprland adapter — the anchor MUST use multiplication only. If no usable
resolution can be derived (empty or invalid monitor JSON, missing or
unusable geometry), the engine MUST NOT abort: it logs a `WARN`-level
entry, removes the `/smart-sizing` flag, and keeps `+dynamic-resolution`
(dynamic resolution stays). An existing `/size:` flag (a `MONITOR_<id>` cap
or the niri `RDP_SIZE` branch) wins and is never duplicated, and
span/multi/none modes are never touched.

#### Scenario: Anchor prepends the target monitor's native resolution

- GIVEN single mode, `EXTRA_FLAGS` containing `/smart-sizing`, `MON_FLAGS` without any `/size:` flag, and the canonical monitor `{"id":"DP-1","w":1920,"h":1080,"scale":1.3333333333333333}`
- WHEN the engine applies the smart-sizing anchor with target token `DP-1`
- THEN `MON_FLAGS` becomes `/size:2560x1440` followed by the previous flags in order
- AND `EXTRA_FLAGS` still contains `/smart-sizing`
- AND an `INFO` log line names the size and the target monitor id
- AND (manual-verify: connect in single mode with `SMART_SIZING=1`; the session opens at the monitor's native resolution, not 1024x768)

#### Scenario: Explicit /size wins and is never duplicated

- GIVEN single mode, smart-sizing active, and `MON_FLAGS` already containing a `/size:` flag (a `MONITOR_<id>` cap or the niri `RDP_SIZE` branch)
- WHEN the engine applies the smart-sizing anchor
- THEN `MON_FLAGS` and `EXTRA_FLAGS` are unchanged and nothing is logged

#### Scenario: Degrade without monitor information keeps dynamic resolution

- GIVEN single mode, `EXTRA_FLAGS` containing `/smart-sizing` and `/smart-sizing:1280x800`, `MON_FLAGS` without any `/size:` flag, and canonical monitor JSON `[]`
- WHEN the engine applies the smart-sizing anchor
- THEN `MON_FLAGS` is unchanged
- AND every `/smart-sizing` element is removed from `EXTRA_FLAGS` (the other flags kept in order)
- AND a `WARN` log line reports that smart-sizing is omitted and `+dynamic-resolution` is kept
- AND the session still launches (the engine does not abort)
