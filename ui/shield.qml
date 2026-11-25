import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

ShellRoot {
    id: root

    readonly property string profileName: Quickshell.env("RDP_SHIELD_PROFILE") || "RDP"
    readonly property string targetOutput: Quickshell.env("RDP_SHIELD_OUTPUT") || ""
    readonly property string targetWs: Quickshell.env("RDP_SHIELD_WS") || ""
    readonly property string compositor: Quickshell.env("RDP_COMPOSITOR") || "niri"

    // Active state: automatically tracks whether the user is viewing the RDP workspace
    property bool isSessionActive: true

    // Dynamic window rectangle matching the RDP window exactly
    property int winX: 20
    property int winY: 46
    property int winW: 2520
    property int winH: 1374

    readonly property color colBorder: "#fab387"      // Catppuccin Peach
    readonly property color colText: "#cdd6f4"
    readonly property color colSubtext: "#a6adc8"

    // Real-time window and geometry tracker (runs every 100ms)
    Timer {
        id: winTrackerTimer
        interval: 100
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (root.compositor === "niri") {
                if (!niriWinProc.running) {
                    niriWinProc.running = true;
                }
            } else if (root.compositor === "hypr") {
                if (!hyprWinProc.running) {
                    hyprWinProc.running = true;
                }
            }
        }
    }

    // Niri window and geometry tracker
    Process {
        id: niriWinProc
        command: ["niri", "msg", "--json", "windows"]
        stdout: SplitParser {
            onRead: (rawText) => {
                try {
                    var wins = JSON.parse(rawText);
                    var targetWin = null;
                    var appTarget = "rdp-" + root.profileName;

                    for (var i = 0; i < wins.length; i++) {
                        if (wins[i].app_id === appTarget) {
                            targetWin = wins[i];
                            break;
                        }
                    }

                    if (!targetWin) {
                        for (var j = 0; j < wins.length; j++) {
                            if (wins[j].app_id && wins[j].app_id.indexOf(root.profileName) !== -1) {
                                targetWin = wins[j];
                                break;
                            }
                        }
                    }

                    if (targetWin && targetWin.layout) {
                        var l = targetWin.layout;
                        var w = l.window_size ? l.window_size[0] : root.winW;
                        var h = l.window_size ? l.window_size[1] : root.winH;
                        var offX = l.window_offset_in_tile ? Math.round(l.window_offset_in_tile[0]) : 0;
                        var offY = l.window_offset_in_tile ? Math.round(l.window_offset_in_tile[1]) : 0;
                        var x = 0;
                        var y = 0;

                        var outW = shieldWin.screen ? shieldWin.screen.width : 2560;
                        var outH = shieldWin.screen ? shieldWin.screen.height : 1440;
                        var isFullscreen = false;

                        if (l.tile_size) {
                            var tileW = Math.round(l.tile_size[0]);
                            var tileH = Math.round(l.tile_size[1]);
                            if (tileW >= outW && tileH >= outH) {
                                isFullscreen = true;
                            }
                        }

                        if (isFullscreen) {
                            // Fullscreen mode: fills monitor with 0 offset
                            x = 0;
                            y = 0;
                            w = outW;
                            h = outH;
                        } else if (targetWin.is_floating && l.tile_pos_in_workspace_view) {
                            // Floating mode: exact floating coordinates + tile offset
                            x = Math.round(l.tile_pos_in_workspace_view[0]) + offX;
                            y = Math.round(l.tile_pos_in_workspace_view[1]) + offY;
                        } else if (l.tile_size) {
                            // Tiled column mode in Niri (scrolling layout):
                            // Respects Niri layout: center-focused-column "never", gaps 16, top bar 26
                            var gaps = 16;
                            var bar = 26;
                            var colIdx = (l.pos_in_scrolling_layout && l.pos_in_scrolling_layout[0]) ? l.pos_in_scrolling_layout[0] : 1;
                            var colX = gaps;

                            if (colIdx > 1) {
                                for (var c = 1; c < colIdx; c++) {
                                    var prevTileW = 0;
                                    for (var k = 0; k < wins.length; k++) {
                                        if (wins[k].workspace_id === targetWin.workspace_id &&
                                            wins[k].layout && wins[k].layout.pos_in_scrolling_layout &&
                                            wins[k].layout.pos_in_scrolling_layout[0] === c &&
                                            wins[k].layout.tile_size) {
                                            prevTileW = Math.max(prevTileW, Math.round(wins[k].layout.tile_size[0]));
                                        }
                                    }
                                    colX += prevTileW + gaps;
                                }
                            }

                            x = colX + offX;
                            y = bar + gaps + offY;
                        }

                        root.winX = Math.max(0, x);
                        root.winY = Math.max(0, y);
                        root.winW = w;
                        root.winH = h;
                    }
                } catch (e) {}
            }
        }
    }

    // Niri workspace watcher: verifies if the RDP workspace is active
    Process {
        id: niriWsProc
        command: ["niri", "msg", "--json", "workspaces"]
        stdout: SplitParser {
            onRead: (rawText) => {
                try {
                    var wss = JSON.parse(rawText);
                    for (var i = 0; i < wss.length; i++) {
                        if (String(wss[i].id) === String(root.targetWs)) {
                            root.isSessionActive = (wss[i].is_active === true);
                            break;
                        }
                    }
                } catch (e) {}
            }
        }
    }

    Timer {
        id: wsPollTimer
        interval: 100
        running: root.compositor === "niri" && root.targetWs !== ""
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!niriWsProc.running) {
                niriWsProc.running = true;
            }
        }
    }

    // Hyprland window tracker
    Process {
        id: hyprWinProc
        command: ["hyprctl", "activewindow", "-j"]
        stdout: SplitParser {
            onRead: (rawText) => {
                try {
                    var win = JSON.parse(rawText);
                    if (win && win.class && win.class.indexOf(root.profileName) !== -1) {
                        root.isSessionActive = true;
                        if (win.at && win.size) {
                            root.winX = win.at[0];
                            root.winY = win.at[1];
                            root.winW = win.size[0];
                            root.winH = win.size[1];
                        }
                    } else if (root.targetWs !== "" && win.workspace) {
                        root.isSessionActive = (String(win.workspace.id) === String(root.targetWs));
                    }
                } catch (e) {}
            }
        }
    }

    // Layer-shell canvas on the target monitor
    PanelWindow {
        id: shieldWin

        screen: {
            if (root.targetOutput !== "") {
                for (var i = 0; i < Quickshell.screens.length; i++) {
                    if (Quickshell.screens[i].name === root.targetOutput) {
                        return Quickshell.screens[i];
                    }
                }
            }
            return Quickshell.screens[0];
        }

        // Visible ONLY on the RDP workspace
        visible: root.isSessionActive && root.winW > 100 && root.winH > 100

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        // None: NEVER steals keyboard focus from Wayland, preventing stuck modifiers
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        color: "transparent"

        // Inner item snapped to the EXACT window rectangle (x, y, w, h)
        Item {
            id: windowTrapper
            x: root.winX
            y: root.winY
            width: root.winW
            height: root.winH

            // Mouse trapper covering ONLY the RDP window rectangle
            MouseArea {
                id: shieldTrapper
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.AllButtons
                cursorShape: Qt.ForbiddenCursor

                onPressed: (mouse) => mouse.accepted = true
                onReleased: (mouse) => mouse.accepted = true
                onDoubleClicked: (mouse) => mouse.accepted = true
                onWheel: (wheel) => wheel.accepted = true
            }

            // Exact border wrapping the RDP window perimeter
            Rectangle {
                anchors.fill: parent
                color: "transparent"
                border.color: root.colBorder
                border.width: 3
                opacity: 0.95
            }

            // Status Badge inside the RDP window (Top-Right)
            Rectangle {
                id: badge
                anchors {
                    top: parent.top
                    right: parent.right
                    margins: 12
                }
                width: badgeLayout.implicitWidth + 24
                height: badgeLayout.implicitHeight + 14
                radius: 8
                color: "#f0181825"
                border.color: root.colBorder
                border.width: 1.5

                RowLayout {
                    id: badgeLayout
                    anchors.centerIn: parent
                    spacing: 8

                    Text {
                        text: "👁️"
                        font.pixelSize: 16
                        Layout.alignment: Qt.AlignVCenter
                    }

                    ColumnLayout {
                        spacing: 1
                        Layout.alignment: Qt.AlignVCenter

                        RowLayout {
                            spacing: 6
                            Text {
                                text: "SOLO VER (Sin control)"
                                font.pixelSize: 11
                                font.bold: true
                                color: root.colBorder
                            }
                            Text {
                                text: "· " + root.profileName
                                font.pixelSize: 11
                                font.bold: true
                                color: root.colText
                            }
                        }

                        Text {
                            text: "Presioná Mod+F12 para interactuar"
                            font.pixelSize: 9
                            color: root.colSubtext
                        }
                    }

                    Item { width: 2 }

                    Rectangle {
                        id: unlockBtn
                        Layout.alignment: Qt.AlignVCenter
                        width: 85
                        height: 24
                        radius: 4
                        color: unlockArea.containsMouse ? "#313244" : "#1e1e2e"
                        border.color: unlockArea.containsMouse ? root.colBorder : "#45475a"
                        border.width: 1

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 4
                            Text {
                                text: "🔓"
                            }
                            Text {
                                text: "Desbloquear"
                                font.pixelSize: 10
                                font.bold: true
                                color: root.colText
                            }
                        }

                        MouseArea {
                            id: unlockArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                Qt.quit();
                            }
                        }
                    }
                }
            }
        }
    }
}
