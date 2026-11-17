# Proposal: monitor-layout-menu — active screens, real disposition, guaranteed placement

> Change: `monitor-layout-menu` · propose · 2026-11-17 · built on the ratified ODD feature doc `odd/tasks/monitor-layout-menu.md` (specs S1–S8 verbatim, decisions L1–L5).
> Mode: ODD — specs are verbatim user quotes (L1/L3/L4); scope decisions pre-ratified (L2 questionnaire, L5 test instruction `SmartBots-Server-01`); no open question round pending.

## Intent

The pre-connection monitor menu is compositor-incomplete (hypr/niri only, via `compositor-aware`) and its Quickshell presentation has no spatial context: the user cannot see the real screen disposition before connecting, and placement of the RDP window on the chosen screen is not guaranteed by the menu. Per the origin specs (S1–S8): the menu becomes compositor-complete (hypr/niri/kde) and shows ONLY the active screens with their real spatial layout (S1–S3); the RDP window(s) ALWAYS land on the selected screen(s) (S4); under niri the window additionally opens on a fresh trailing workspace of the selected output, isolated from the user's working workspaces (S7 — live gate ALREADY RESOLVED 2026-11-17: `move-window-to-workspace --window-id <id> <max_idx+1>` CREATES a trailing workspace on that output); and the Quickshell UI gains a visual-only monitor map (S8) while losing the manual Multi-Monitor switch (mode derives from the selection). Blast radius: deployed script runs as the user with real RDP credentials; the password path is NOT touched.

## Scope

### In Scope
- **New `kde` backend (Plasma Wayland)**: `_monitors_kde` parses `kscreen-doctor -o` (enabled outputs only) into the ONE canonical monitor shape; detection gains a kde probe. Developed against frozen SYNTHETIC fixtures (no KDE hardware available — L2); the live gate is deferred to an MV, following the niri precedent in `compositor-aware` (T3).
- **Active-only invariant across all three backends** (S2): canonical model and every menu surface list only active/enabled outputs.
- **Quickshell visual map** (S3, S6, S8): `ui/shell.qml` renders the real disposition (rectangles scaled from canonical x/y/w/h already delivered via `/tmp/rdp-data-*.json`), highlighting the selected chips — VISUAL-ONLY, no click control; the manual Multi-Monitor switch (currently `ui/shell.qml:868-882`) is REMOVED; the automatic derivation `optMultimon = (cnt > 1)` (`:698`) stays; the engine does NOT force multi when the result JSON lacks `.multimon` (pinned by an engine contract test).
- **Placement guarantee** (S4): per-backend `dispatch_move_to_output` reuse (shipped for expand under `compositor-aware` PR3 — reuse, do not re-specify argv); single → selected output wired after window-poll; span/expand → canvas and dispatcher use ONLY the selected subset (`MONITOR_ORDER`), pinned by tests (T8).
- **S7 niri trailing-workspace step**: after placement, `move-window-to-workspace --window-id <id> <max_idx+1>` creates a fresh trailing workspace on the selected output (live-verified 2026-11-17 on niri 26.04 `8ed0da4`; this build renames the monitor move to `move-window-to-monitor --id <id> <output>`); in span, the step applies ONCE on the anchor output (min x) — the window is a single one (T7/T8).
- **Installer deploys `ui/shell.qml`**: gap found in T6 — the installer does NOT deploy it today (grep: zero matches), so the Quickshell selector only works from the repo. Install `ui/shell.qml` → `~/.config/rdp/ui/shell.qml` (mode 644) + manifest entry + smoke coverage.
- **Fallback menu annotations**: wofi/walker menu lines carry relative position + coordinates of each monitor; annotated map-line selection is a pinned no-op (R4).
- **i18n es/en pairs** for all new messages; **docs** (README/CLAUDE/tunables) and an **E2E checklist** with hypr/niri/kde columns — kde via the deferred MV gate (T9).

### Out of Scope
- Security model (`parse_env_safe`, `/from-stdin:force`, setsid re-exec, lockfile never-unlink, `|| true` perimeter) — untouched; placement dispatch MUST NOT interpose between the password pipe and the `xfreerdp3` argv.
- Profile format: same 7 keys.
- X11 and KDE Plasma X11 sessions: the kde backend targets Plasma Wayland only.
- Native `/multimon` via UI: forcing native multi-monitor stays CLI-only (`--multi-mon|--multimon` → `MONITOR_MODE_OVERRIDE=multi`; flag > UI precedence).
- Expand/span geometry semantics: owned by `compositor-aware` (this change only pins subset selection and placement reuse).

## Capabilities

### New Capabilities
- `screen-layout-menu`: active-monitor listing contract, disposition visualization contract (QS map + annotated fallback), placement guarantee contract, niri trailing-workspace contract, QS Multi-Monitor switch removal, installer QML deployment.

### Modified Capabilities
- `compositor-backends`: kde backend, active-outputs-only invariant, kde detection probe (delta in this proposal).
- `installer`: deploy `ui/shell.qml` + manifest + smoke — its delta ships as the `installer-qml-deployment` requirement inside `screen-layout-menu` (this proposal carries three artifacts total).

## Approach

Adapter-extension strategy mirroring `compositor-aware`: kde joins the existing canonical backend layer in the lib, so the menu, Quickshell map, and placement all consume the same canonical logical shape — canvas math stays written once, and the S7 step is a niri-adapter concern behind the same wrapper boundary. Verification strategy per surface: bats for lib/engine (RED→GREEN with binary mocks and argv capture), JSON contract + structural greps for QML (no QML test harness exists — R7), live visual/E2E checks on niri (hypr via session toggle; kde deferred MV).

**Delivery forecast — 4 chained PRs** (400-line budget applies; slicing per the feature doc):

| PR | Slice | Est. lines | Budget risk |
|---|---|---|---|
| 1 | T3+T4 — kde backend + synthetic fixtures + active-only filter across backends | ~320 | Medium |
| 2a | T5 — QS visual-only monitor map + Multi-Monitor switch removal + JSON contract tests | ~330 | Medium |
| 2b | T6 — QML deploy (installer + manifest + smoke) + annotated wofi fallback + i18n | ~250 | Low-Medium |
| 3 | T7+T8+T9 — placement guarantee + S7 trailing workspace + E2E checklist + docs + deploy | ~350 | Medium |

**Sequencing**: starts only after `compositor-aware` PR3 closes (T1 — it releases the same files this feature touches: engine, i18n, docs).

## Affected Areas

| Area | Impact | Description |
|---|---|---|
| `lib/rdp-common.bash` | Modified | +kde adapter (`_monitors_kde`), kde detection probe, active-only invariant, placement wrapper reuse |
| `engine/rdp-connect` | Modified | placement wiring after window-poll (single), span subset pinning, annotated fallback menu lines |
| `ui/shell.qml` | Modified | +visual-only monitor map, −Multi-Monitor switch |
| `install-rdp-framework.sh` | Modified | deploy `ui/shell.qml` → `~/.config/rdp/ui/` (644), manifest entry, smoke |
| `i18n/{es,en}.env` | Modified | new MSG_* pairs |
| `tests/` | New/Modified | kde mocks + fixtures tests, argv-capture placement tests, absent-`.multimon` contract test, structural QML checks, menu-line no-op test |
| `tests/fixtures/compositor/` | New | frozen synthetic `kde-*.json` fixtures |

## Risks

| Risk | Sev | Mitigation |
|---|---|---|
| KWin window placement on Wayland — client cannot self-position; KWin scripting vs kdotool undecided (R1) | High | T3 research gate BEFORE wiring; degraded fallback documented (precedent: niri expand gate in `compositor-aware`) |
| `kscreen-doctor -o` text parsing fragile across Plasma versions (R2) | Medium | frozen synthetic fixtures + defensive parser → WARN + degrade (precedent: unparsable scale → 100%) |
| hypr/niri byte-parity regression of the current menu (R3) | Medium | `precheck-menu.bats` / `hyprland-api.bats` / `niri-api.bats` stay intact and green; argv golden tests |
| Annotated map lines accidentally selectable in the dmenu loop (R4) | Low | map-line selection = no-op, pinned by test |
| Fractional KDE scale — physical→logical conversion (R5) | Medium | handled inside the kde adapter only, mirroring the hypr-only `/scale` precedent |
| New installer delivery surface: QML deploy + manifest entry (R6) | Medium | `make smoke` + `make verify-manifest` |
| No QML test harness exists in the repo (R7) | Medium | verification = JSON contract + structural greps + live visual check; no bats coverage promised for QML |

## Rollback Plan

Deployed copy is the current engine; per-PR `git revert` + `make install` restores the byte-identical prior engine (installer idempotent; `make verify-manifest` confirms). Slices revert independently.

## Dependencies

- `compositor-aware` PR3 closed first (T1; in flight) — releases engine, i18n, docs files.
- kscreen-doctor documented output format + KWin placement mechanism (T3 research from docs/source — no hardware).
- quickshell already deployed on target hosts; `jq` (already required).

## Success Criteria

- [ ] `make ci` green; hypr/niri menu parity suites (`precheck-menu.bats`, `hyprland-api.bats`, `niri-api.bats`) pass unmodified
- [ ] Menu shows ONLY active outputs with real spatial layout on all three backends (kde via frozen fixtures until the deferred MV gate)
- [ ] Single: RDP window lands on the selected output; span: canvas + dispatcher use only the selected subset (live gates niri + hypr)
- [ ] Niri: window opens on a fresh trailing workspace of the selected output (S7, live-verified 2026-11-17)
- [ ] QS map is visual-only; Multi-Monitor switch gone with contract test; native multi forcing only via `--multi-mon`
- [ ] Installer deploys `ui/shell.qml`; `make smoke` + `make verify-manifest` pass
- [ ] E2E checklist executed (hypr/niri live on `SmartBots-Server-01`; kde column via deferred MV gate)
