# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [2.1.0] — 2026-11-25

### Added

- **Single-Mode Smart-Sizing Native Anchor (`apply_smart_sizing_anchor`)**: Anchors `/size:<WxH>` to the target monitor's native physical resolution when `SMART_SIZING=1` and `RDP_SIZE` is empty in single mode, preventing FreeRDP 3 from dropping to the default 1024x768 stretched canvas.
- **View-Only Mode & Live Input Shield (`Mod+F12`)**: Full observation mode without remote mouse or keyboard control. Includes an interactive Quickshell layer-shell overlay (`ui/shield.qml`) that dynamically tracks window layout, margins, gaps, resizing, and floating positions across Niri and Hyprland with zero gaps and zero pixel exposure.
- **View-Only Selector Switch (`ui/shell.qml`)**: Added `"Solo Ver (Modo Observador)"` toggle in the Quickshell connection modal under hardware devices to launch sessions directly in view-only mode.
- **Host Super / Mod Key Dropping**: Configured `/kbd:remap:0x15b=0x0,remap:0x15c=0x0` and `-grab-keyboard` so host compositor shortcuts (`Mod+...`) never trigger the remote Windows Start Menu or lock the remote workstation.

### Fixed

- **Webcam Redirection Pipeline Abort**: Fixed silent engine crash under `set -euo pipefail` in `build_webcam_flags` when `WEBCAM_REDIRECT=1` is set on a profile but no USB webcam is connected.
- **View-Only Layer-Shell Window Geometry Snapping**: Fixed layer-shell margin calculations and exclusion mode (`WlrLayershell.exclusionMode: ExclusionMode.Ignore`) so the input shield wraps exactly around the RDP window with pixel precision across fullscreen, column tiling with gaps, and floating modes.
- **Shortcuts Inhibitor Collision**: Replaced `+grab-keyboard` with `-grab-keyboard` to prevent FreeRDP from capturing host compositor shortcuts or dropping modifier release events (`KeyUp`) upon focus change.

## [2.0.1] — 2026-08-30

### Fixed

- **Indirect Expansion Crash on `MONITOR_ID`**: Fixed Bash `set -euo pipefail` crash when `MONITOR_ID` contains spaces (e.g. monitor description strings like `"ASUSTek COMPUTER INC XG27ACS..."`) during indirect variable expansion for canvas capping resolution overrides.
- **Single-Monitor Canonical Resolution**: Enhanced single-monitor mode resolution matching to resolve description substrings against canonical monitor JSON for correct workspace and geometry calculation under both Hyprland and Niri.

## [2.0.0] — 2026-08-28

### Added

- **Native Quickshell Modal UI (`ui/shell.qml`)**: Modern standalone applet matching the Omarchy 4 design system with 4px border radius, 2px dynamic accent border reading live from `colors.toml`, visual profile picker, monitor checkboxes, and hardware feature toggles (Audio, Clipboard, Drive, USB, Webcam).
- **Interactive Quickshell Selector Engine**: `rdp-connect` automatically uses Quickshell as its primary graphical selector when run without arguments, applying configured options directly without duplicate prompts.
- **Multi-Launcher Hierarchy**: Graceful fallback across launchers: `Quickshell` → `Walker` → `Wofi` → `Rofi`.
- **Robust Autoinstaller (`install.sh`)**: Unified installer with dependency checking, user/system mode support, Quickshell UI deployment, and permission hardening.
- **Arch Linux & AUR Packaging (`PKGBUILD`, `rdp-connect.install`)**: Complete standard PKGBUILD recipe for AUR distribution with clean dependencies and license packaging.
- **`--version` / `-V` CLI Flags**: Added standard version display command.

### Security

- **Hardened Secret Isolation**: Verified strict stdin credential piping to FreeRDP (`/from-stdin:force`) preventing credential exposure in process tables (`ps aux`).
- **No Hardcoded Credentials**: Ensured all repositories, tests, and documentation are strictly clean of private data.
