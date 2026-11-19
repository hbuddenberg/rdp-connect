import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

PanelWindow {
    id: root

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    color: "#90000504"

    // Paths
    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string userStr: Quickshell.env("USER") || "user"
    readonly property string dataFile: "/tmp/rdp-data-" + userStr + ".json"
    readonly property string resultFile: "/tmp/rdp-result-" + userStr + ".json"

    // Theme properties (with defaults)
    property color colBg: "#0b1110"
    property color colCard: "#141c1a"
    property color colCardSelected: "#1f2c29"
    property color colBorder: "#2a3632"
    property color colBorderActive: "#96b192"
    property color colFg: "#F8FDE6"
    property color colMuted: "#7a8280"
    property color colAccent: "#96b192"

    // Data models
    property var profiles: []
    property var monitors: []
    // monitor-layout-menu S9 (PR3-QS): per-output backend modes delivered
    // by the engine in the data JSON —
    //   { "<output-id>": { "current": "<WxH@Hz>"|null,
    //                      "modes":    ["<WxH@Hz>", ...] } }
    // (engine lib get_output_modes_json; the modes are the backend's OWN
    // reported modes, never invented). L10: `modes` feeds the RESOLUCIONES
    // picker's window-size PRESETS (union of all outputs, deduped WxH);
    // `current` marks the monitor's real mode for the map labels only —
    // the picker sizes the RDP window, which is NOT tracked.
    property int selectedProfileIndex: 0

    // Connection settings state
    property var checkedMonitors: ({})
    property bool optAudio: true
    property bool optClipboard: true
    property bool optDrive: true
    property bool optUsb: false
    property bool optWebcam: false
    property bool optSmartSizing: false
    property bool optMultimon: false
    property string optClient: "x11"
    property bool optFullscreen: true
    property string optExtraArgs: ""
    // T11-B2 (S10): launch-time resolution. "dynamic" = the remote desktop
    // follows the window (today's behavior, RDP_SIZE empty); "fixed" = a fixed
    // remote resolution scaled to ONE window (RDP_SIZE=WxH), fitted either
    // with "bands" (keeps the remote aspect ratio, centered) or "stretch"
    // (fills the screen). Persisted per profile by the engine.
    property string optRdpMode: "dynamic"
    property string optRdpSize: ""
    property string optRdpFit: "bands"

    // S9 output-mode state: per-output backend modes (the picker preset
    // data + the map resolution labels) + the visible inline warning for
    // a failed RDP window resize (rc≠0, L10). (L9-a removed the L7
    // overlay and its expand state — the map is inline and always
    // visible.)
    property var outputModes: ({})
    property string modeSetWarning: ""

    // Delete confirmation state
    property string profileToDelete: ""
    property bool showDeleteConfirm: false

    // Connection modal state (create / edit)
    property bool isEditMode: false
    property string editingOriginalName: ""
    property bool showNewConnectionModal: false
    property string newConnErrorText: ""

    // Load data on startup
    FileView {
        id: dataFileReader
        path: root.dataFile
        watchChanges: false
        onLoaded: {
            try {
                var json = JSON.parse(text());
                if (json.theme) {
                    if (json.theme.bg) root.colBg = json.theme.bg;
                    if (json.theme.card_bg) root.colCard = json.theme.card_bg;
                    if (json.theme.border) root.colBorder = json.theme.border;
                    if (json.theme.fg) root.colFg = json.theme.fg;
                    if (json.theme.accent) root.colAccent = json.theme.accent;
                    if (json.theme.muted) root.colMuted = json.theme.muted;
                }
                // T10-A (L11): LIVE monitors are loaded FIRST so the
                // profile's stored monitor tokens can be resolved against
                // them in selectProfile (the old order applied the profile
                // selection with an empty monitor list, then clobbered it
                // by marking EVERY monitor selected).
                if (json.monitors) {
                    root.monitors = json.monitors;
                }
                if (json.modes) {
                    root.outputModes = json.modes;
                }
                if (json.profiles && json.profiles.length > 0) {
                    root.profiles = json.profiles;
                    root.selectProfile(0);
                } else {
                    root.checkedMonitors = root.resolveProfileMonitors([]);
                }
            } catch (e) {
                console.log("Error parsing RDP data JSON: " + e);
            }
        }
    }

    function selectProfile(index) {
        if (index < 0 || index >= profiles.length) return;
        selectedProfileIndex = index;
        var p = profiles[index];
        root.optAudio = (p.audio !== 0);
        root.optClipboard = (p.clipboard !== 0);
        root.optDrive = (p.drive !== 0);
        root.optUsb = (p.usb === 1);
        root.optWebcam = (p.webcam === 1);
        root.optFullscreen = (p.fullscreen !== 0);
        root.optSmartSizing = (p.smart_sizing === 1);
        root.optClient = (p.client && p.client.length > 0) ? p.client : "x11";
        root.optExtraArgs = "";

        // T10-A (L11): the profile's stored monitor tokens are resolved
        // against the LIVE monitors; unresolved (stale port names such as
        // DP-2 after a re-enumeration) are DROPPED, never kept as phantom
        // selected ids. optMultimon follows the RESOLVED selection count.
        var resolvedSel = root.resolveProfileMonitors(p.monitors);
        root.checkedMonitors = resolvedSel;
        var selCount = 0;
        for (var rk in resolvedSel) { if (resolvedSel[rk]) selCount++; }
        root.optMultimon = (selCount > 1);

        // T11-B2: seed the resolution controls from the profile. A stored size
        // that does not validate NEVER seeds the fixed mode.
        var pSize = (p.rdp_size !== undefined && root.rdpSizeValid(p.rdp_size)) ? String(p.rdp_size).trim() : "";
        root.optRdpMode = (pSize !== "") ? "fixed" : "dynamic";
        root.optRdpSize = pSize;
        root.optRdpFit = (p.rdp_fit === "stretch") ? "stretch" : "bands";
    }

    // T10-A (L11): resolve ONE stored monitor token against the live
    // monitors: exact id, else a case-insensitive substring of the
    // canonical desc (which carries make/model/SERIAL — the stable token
    // the engine now persists; same spirit as lib resolve_monitor_order).
    // Returns the live id or "" when nothing (or more than one monitor)
    // matches — an ambiguous token is dropped rather than guessed.
    function resolveMonitorToken(tok) {
        if (tok === undefined || tok === null) return "";
        var t = String(tok).trim();
        if (t === "") return "";
        var mons = root.monitors || [];
        for (var i = 0; i < mons.length; i++) {
            if (mons[i] && String(mons[i].id) === t) return String(mons[i].id);
        }
        var needle = t.toLowerCase();
        var hit = "";
        var hits = 0;
        for (var j = 0; j < mons.length; j++) {
            var d = (mons[j] && mons[j].desc) ? String(mons[j].desc).toLowerCase() : "";
            if (d !== "" && d.indexOf(needle) !== -1) {
                hit = String(mons[j].id);
                hits++;
            }
        }
        return hits === 1 ? hit : "";
    }

    // T10-A (L11): profile token list -> { liveId: true } map. Never
    // contains an id absent from root.monitors. With NO resolvable token
    // the default is the FIRST live monitor (monitors arrive sorted by x
    // = leftmost) — never "all monitors".
    function resolveProfileMonitors(tokens) {
        var sel = {};
        if (tokens && Array.isArray(tokens)) {
            for (var i = 0; i < tokens.length; i++) {
                var id = root.resolveMonitorToken(tokens[i]);
                if (id !== "") sel[id] = true;
            }
        }
        var any = false;
        for (var k in sel) { any = true; break; }
        if (!any && root.monitors && root.monitors.length > 0 && root.monitors[0]) {
            sel[String(root.monitors[0].id)] = true;
        }
        return sel;
    }

    // T10-A (L11): the ids that are BOTH checked and live — the only
    // ones that may count in the heading or be sent to the engine.
    function liveCheckedIds() {
        var out = [];
        var mons = root.monitors || [];
        for (var i = 0; i < mons.length; i++) {
            if (mons[i] && root.checkedMonitors[mons[i].id]) out.push(String(mons[i].id));
        }
        return out;
    }

    // T11-B2: a typed/stored resolution is "WxH", both sides 1..32766 (the RDP
    // desktop limit). The engine validates again (defense in depth) — this
    // check only decides what the UI may SEND and whether it shows the error.
    function rdpSizeValid(txt) {
        var t = String(txt === undefined || txt === null ? "" : txt).trim();
        if (!/^[0-9]{1,5}x[0-9]{1,5}$/.test(t)) return false;
        var parts = t.split("x");
        var w = parseInt(parts[0], 10);
        var h = parseInt(parts[1], 10);
        return w > 0 && h > 0 && w <= 32766 && h <= 32766;
    }

    // T11-B2: "one full monitor" — with 2+ SELECTED live screens the combined
    // canvas is the sum of their widths x the tallest height (same math the
    // engine uses for the span canvas). "" when fewer than 2 are selected.
    function combinedCanvas() {
        var ids = root.liveCheckedIds();
        var mons = root.monitors || [];
        var sumW = 0, maxH = 0, n = 0;
        for (var i = 0; i < mons.length; i++) {
            var m = mons[i];
            if (!m || ids.indexOf(String(m.id)) < 0) continue;
            if (typeof m.w !== "number" || typeof m.h !== "number" || m.w <= 0 || m.h <= 0) continue;
            sumW += m.w;
            if (m.h > maxH) maxH = m.h;
            n++;
        }
        return n >= 2 ? (sumW + "x" + maxH) : "";
    }

    // T11-B2: presets for the fixed resolution = the combined canvas (when
    // 2+ screens are selected) followed by the deduped monitor modes. The
    // caller passes root.outputModes / root.checkedMonitors inline so the
    // binding re-evaluates when either changes.
    function fixedPresets(modesObj, checked) {
        var out = [];
        var seen = {};
        var c = root.combinedCanvas();
        if (c !== "") { out.push(c); seen[c] = true; }
        var base = root.rdpSizePresets(modesObj);
        for (var i = 0; i < base.length; i++) {
            if (!seen[base[i]]) { seen[base[i]] = true; out.push(base[i]); }
        }
        return out;
    }

    // S9: map rectangle click = THE selection toggle (the PANTALLAS ACTIVAS
    // chips were removed; the map is the selection control). Same toggle
    // semantics the chips had, INCLUDING the auto-derivation
    // optMultimon = (cnt > 1) — moved here from the chips handler.
    function toggleMonitorSelection(monId) {
        if (!monId) return;
        var m = Object.assign({}, root.checkedMonitors);
        m[monId] = !m[monId];
        root.checkedMonitors = m;
        var cnt = root.liveCheckedIds().length;
        root.optMultimon = (cnt > 1);
    }

    // L10: the RESOLUCIONES picker's window-size presets = the UNION of
    // every output's real backend modes (data contract `modes`), each
    // stripped to WxH (the RDP window size has no refresh rate) and
    // deduped preserving first occurrence. The caller passes
    // root.outputModes inline so the binding stays reactive (function
    // calls in bindings do not track dependencies by themselves).
    function rdpSizePresets(modesObj) {
        var out = [];
        var seen = {};
        if (!modesObj) return out;
        for (var k in modesObj) {
            var list = (modesObj[k] && modesObj[k].modes) ? modesObj[k].modes : [];
            for (var i = 0; i < list.length; i++) {
                var wxh = String(list[i]).split("@")[0];
                if (wxh && !seen[wxh]) {
                    seen[wxh] = true;
                    out.push(wxh);
                }
            }
        }
        return out;
    }

    // L10: size the RUNNING RDP session's window through the ONE engine
    // action (rdp-connect --set-rdp-size <WxH> [perfil] — see setModeProc
    // for the engine-path resolution). The currently selected profile
    // names the running session window in the normal flow; omitted when
    // nothing is selected (the engine then resolves the unique rdp-*
    // window itself). NO current marking — the window size is whatever
    // it is (L10 removed the S9 in-place highlight).
    function setRdpSize(wxh) {
        if (!wxh) return;
        root.modeSetWarning = "";
        setModeProc.targetSize = wxh;
        var p = profiles[selectedProfileIndex];
        setModeProc.targetProfile = (p && p.name) ? String(p.name) : "";
        setModeProc.running = true;
    }

    function doConnect() {
        if (profiles.length === 0) {
            doCancel();
            return;
        }
        var p = profiles[selectedProfileIndex];
        // T10-A (L11): only LIVE checked ids are sent to the engine — a
        // stale key in checkedMonitors can never reach MONITOR_ORDER.
        var monList = root.liveCheckedIds();

        var res = {
            action: "connect",
            profile: p.name,
            client: root.optClient,
            fullscreen: root.optFullscreen,
            monitors: monList,
            audio: root.optAudio,
            clipboard: root.optClipboard,
            drive: root.optDrive,
            usb: root.optUsb,
            webcam: root.optWebcam,
            smart_sizing: root.optSmartSizing,
            multimon: root.optMultimon,
            // T11-B2: "" means dynamic (the engine clears RDP_SIZE); a fixed
            // size is sent only when it validates.
            rdp_size: (root.optRdpMode === "fixed" && root.rdpSizeValid(root.optRdpSize)) ? root.optRdpSize.trim() : "",
            rdp_fit: root.optRdpFit,
            extra_args: root.optExtraArgs
        };

        writeResultProc.command = ["bash", "-c", "cat > " + root.resultFile + " << 'EOJSON'\n" + JSON.stringify(res, null, 2) + "\nEOJSON\n"];
        writeResultProc.running = true;
    }

    function doCancel() {
        var res = { action: "cancel" };
        writeResultProc.command = ["bash", "-c", "cat > " + root.resultFile + " << 'EOJSON'\n" + JSON.stringify(res) + "\nEOJSON\n"];
        writeResultProc.running = true;
    }

    function promptDeleteProfile(name) {
        root.profileToDelete = name;
        root.showDeleteConfirm = true;
    }

    function executeDeleteProfile(name) {
        root.showDeleteConfirm = false;
        deleteProfileProc.command = ["rdp-connect", "--delete", name];
        deleteProfileProc.running = true;

        var updated = [];
        for (var i = 0; i < root.profiles.length; i++) {
            if (root.profiles[i].name !== name) {
                updated.push(root.profiles[i]);
            }
        }
        root.profiles = updated;
        if (root.profiles.length === 0) {
            root.selectedProfileIndex = -1;
        } else if (root.selectedProfileIndex >= updated.length) {
            root.selectProfile(updated.length - 1);
        } else {
            root.selectProfile(root.selectedProfileIndex);
        }
    }

    function openNewConnectionDialog() {
        root.isEditMode = false;
        root.editingOriginalName = "";
        root.newConnErrorText = "";
        newNameInput.text = "";
        newHostInput.text = "";
        newUserInput.text = "";
        newPassInput.text = "";
        newDomainInput.text = "";
        passFieldRect.showPass = false;
        root.showNewConnectionModal = true;
        newNameInput.forceActiveFocus();
    }

    function openEditConnectionDialog(profile) {
        if (!profile) return;
        root.isEditMode = true;
        root.editingOriginalName = profile.name || "";
        root.newConnErrorText = "";
        newNameInput.text = profile.name || "";
        newHostInput.text = profile.host || "";
        newUserInput.text = profile.user || "";
        newPassInput.text = profile.pass || "";
        newDomainInput.text = profile.domain || "";
        passFieldRect.showPass = false;
        root.showNewConnectionModal = true;
        newHostInput.forceActiveFocus();
    }

    function saveConnection(isEdit, origName, name, host, user, pass, domain) {
        var cleanName = (name || "").trim().replace(/[^a-zA-Z0-9_-]/g, "_");
        var cleanHost = (host || "").trim();
        var cleanUser = (user || "").trim();
        var cleanPass = pass || "";
        var cleanDomain = (domain || "").trim();

        if (!cleanName || !cleanHost) {
            root.newConnErrorText = "Nombre y Servidor son requeridos.";
            return false;
        }

        for (var i = 0; i < root.profiles.length; i++) {
            if (isEdit && root.profiles[i].name === origName) {
                continue;
            }
            if (root.profiles[i].name === cleanName) {
                root.newConnErrorText = "Ya existe un perfil con ese nombre.";
                return false;
            }
        }

        var cmd = [
            "rdp-connect",
            "--save-profile", cleanName,
            "--host", cleanHost,
            "--user", cleanUser,
            "--pass", cleanPass,
            "--domain", cleanDomain
        ];
        if (isEdit && origName && origName !== cleanName) {
            cmd.push("--rename-from", origName);
        }

        saveProfileProc.command = cmd;
        saveProfileProc.running = true;

        if (isEdit) {
            var updatedList = root.profiles.slice();
            var targetIdx = -1;
            for (var j = 0; j < updatedList.length; j++) {
                if (updatedList[j].name === origName) {
                    var updatedItem = Object.assign({}, updatedList[j], {
                        name: cleanName,
                        host: cleanHost,
                        user: cleanUser,
                        pass: cleanPass,
                        domain: cleanDomain
                    });
                    updatedList[j] = updatedItem;
                    targetIdx = j;
                    break;
                }
            }
            root.profiles = updatedList;
            root.showNewConnectionModal = false;
            if (targetIdx >= 0) {
                root.selectProfile(targetIdx);
            }
        } else {
            var newObj = {
                name: cleanName,
                host: cleanHost,
                user: cleanUser,
                pass: cleanPass,
                domain: cleanDomain,
                client: "x11",
                fullscreen: 1,
                audio: 1,
                clipboard: 1,
                drive: 1,
                usb: 0,
                webcam: 0,
                smart_sizing: 0,
                multimon: 0,
                monitors: []
            };
            var updatedList = root.profiles.slice();
            updatedList.push(newObj);
            root.profiles = updatedList;
            root.showNewConnectionModal = false;
            root.selectProfile(updatedList.length - 1);
        }
        return true;
    }

    Process {
        id: writeResultProc
        onExited: {
            Qt.quit();
        }
    }

    Process {
        id: deleteProfileProc
    }

    Process {
        id: saveProfileProc
    }

    Process {
        id: setModeProc
        // L10 session-window resize (see root.setRdpSize). Spawn argv uses
        // the plain "rdp-connect" name — the SAME engine-path resolution
        // every Process in this selector already uses (deleteProfileProc /
        // saveProfileProc): the name is PATH/env-resolved, because
        // Quickshell inherits the environment the engine was launched
        // with, and the engine is only reachable with ~/.local/bin on
        // PATH (the install requirement that also gates launching this
        // selector).
        property string targetSize: ""
        property string targetProfile: ""
        command: {
            var argv = ["rdp-connect", "--set-rdp-size", targetSize];
            if (targetProfile !== "") argv.push(targetProfile);
            return argv;
        }
        onExited: {
            if (exitCode !== 0) {
                root.modeSetWarning = "No se pudo cambiar el tamaño de la ventana RDP.";
            }
        }
    }

    // BEGIN COLLAPSIBLE SECTION COMPONENT (L9-b) — the ONE reusable
    // sub-menu pattern for the modal: a bordered header row (11px bold
    // muted title + optional muted summary + a chevron that rotates 90°
    // when open) whose MouseArea toggles `expanded`, and a content column
    // whose `visible` binds to the same state. Anchors are used ONLY on
    // children of the header Rectangle — never on a layout-managed item
    // (anchors inside Row/Column/GridLayout are undefined behavior).
    // Defaults (L9-b): every sub-menu section ships COLLAPSED (`expanded`
    // defaults to false). Sections using this pattern: RESOLUCIONES,
    // DISPOSITIVOS Y REDIRECCIONES, MOTOR RDP (CLIENTE), ARGUMENTOS EXTRA
    // (VOLÁTIL). The PROFILE LIST and the monitor map are NOT collapsible
    // (L9: the RDP disposition must always be visible).
    component CollapsibleSection: ColumnLayout {
        id: section
        property string title: ""
        property string summary: ""
        property bool expanded: false // default collapsed — see defaults above
        default property alias contentData: sectionContent.data
        spacing: 8

        Rectangle {
            Layout.fillWidth: true
            height: 30
            radius: 4
            color: root.colCard
            border.color: section.expanded ? root.colBorderActive : root.colBorder
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 10
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: section.title
                    font.pixelSize: 11
                    font.bold: true
                    color: root.colMuted
                    elide: Text.ElideRight
                }

                Text {
                    visible: section.summary !== ""
                    text: section.summary
                    font.pixelSize: 10
                    color: root.colAccent
                    elide: Text.ElideRight
                }

                Text {
                    text: "▸"
                    font.pixelSize: 12
                    color: root.colAccent
                    rotation: section.expanded ? 90 : 0
                    Behavior on rotation { NumberAnimation { duration: 120 } }
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: section.expanded = !section.expanded
            }
        }

        ColumnLayout {
            id: sectionContent
            Layout.fillWidth: true
            visible: section.expanded
            spacing: 10
        }
    }
    // END COLLAPSIBLE SECTION COMPONENT

    // Key handlers
    FocusScope {
        anchors.fill: parent
        focus: !root.showNewConnectionModal && !root.showDeleteConfirm
        Keys.onEscapePressed: {
            if (root.showNewConnectionModal) {
                root.showNewConnectionModal = false;
            } else if (root.showDeleteConfirm) {
                root.showDeleteConfirm = false;
            } else {
                root.doCancel();
            }
        }
        Keys.onReturnPressed: {
            if (!root.showNewConnectionModal && !root.showDeleteConfirm) {
                root.doConnect();
            }
        }
        Keys.onUpPressed: {
            if (!root.showNewConnectionModal && !root.showDeleteConfirm && root.selectedProfileIndex > 0) {
                root.selectProfile(root.selectedProfileIndex - 1);
            }
        }
        Keys.onDownPressed: {
            if (!root.showNewConnectionModal && !root.showDeleteConfirm && root.selectedProfileIndex < root.profiles.length - 1) {
                root.selectProfile(root.selectedProfileIndex + 1);
            }
        }
    }

    // Live theme reader
    FileView {
        id: themeFileReader
        path: root.homeDir + "/.local/state/omarchy/current/theme/colors.toml"
        watchChanges: true
        onLoaded: {
            try {
                var txt = text();
                var mAccent = txt.match(/^accent\s*=\s*"([^"]+)"/m);
                if (mAccent && mAccent[1]) root.colAccent = mAccent[1];
                var mBg = txt.match(/^bg\s*=\s*"([^"]+)"/m);
                if (mBg && mBg[1]) root.colBg = mBg[1];
                var mFg = txt.match(/^fg\s*=\s*"([^"]+)"/m);
                if (mFg && mFg[1]) root.colFg = mFg[1];
                var mCard = txt.match(/^lighter_bg\s*=\s*"([^"]+)"/m);
                if (mCard && mCard[1]) root.colCard = mCard[1];
                var mBorder = txt.match(/^muted\s*=\s*"([^"]+)"/m);
                if (mBorder && mBorder[1]) root.colBorder = mBorder[1];
            } catch (e) {}
        }
    }

    // Modal Background Click (Cancel)
    MouseArea {
        anchors.fill: parent
        onClicked: root.doCancel()
    }

    // Main Card
    Rectangle {
        id: mainCard
        anchors.centerIn: parent
        width: 940
        height: 630
        radius: 4
        color: root.colBg
        border.color: root.colAccent
        border.width: 2

        MouseArea {
            anchors.fill: parent
            onClicked: {}
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 18

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Text {
                    text: "󰍹"
                    font.pixelSize: 24
                    color: root.colAccent
                }

                ColumnLayout {
                    spacing: 2
                    Text {
                        text: "Conexión de Escritorio Remoto (RDP)"
                        font.pixelSize: 18
                        font.bold: true
                        color: root.colFg
                    }
                    Text {
                        text: "Selecciona el perfil y ajusta las opciones de conexión"
                        font.pixelSize: 12
                        color: root.colMuted
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    width: 28
                    height: 28
                    radius: 4
                    color: closeHover.hovered ? "#30ffffff" : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        font.pixelSize: 14
                        color: root.colMuted
                    }
                    HoverHandler { id: closeHover }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.doCancel()
                    }
                }
            }

            // Separator
            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: root.colBorder
            }

            // Body
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 20

                // Left Panel: Profiles
                ColumnLayout {
                    Layout.preferredWidth: 345
                    Layout.fillHeight: true
                    spacing: 8

                    Text {
                        text: "PERFILES GUARDADOS"
                        font.pixelSize: 11
                        font.bold: true
                        color: root.colMuted
                    }

                    ListView {
                        id: profileList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 8
                        model: root.profiles

                        delegate: Rectangle {
                            id: profileItem
                            width: profileList.width
                            height: 64
                            radius: 4
                            color: root.selectedProfileIndex === index ? root.colCardSelected : (itemHover.hovered ? "#182220" : root.colCard)
                            border.color: root.selectedProfileIndex === index ? root.colAccent : root.colBorder
                            border.width: root.selectedProfileIndex === index ? 2 : 1

                            HoverHandler { id: itemHover }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: root.selectProfile(index)
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 10
                                spacing: 10

                                Rectangle {
                                    Layout.preferredWidth: 36
                                    Layout.preferredHeight: 36
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: 4
                                    color: root.selectedProfileIndex === index ? "#23332f" : "#16201e"
                                    border.color: root.selectedProfileIndex === index ? root.colAccent : root.colBorder
                                    border.width: 1

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰍹"
                                        font.pixelSize: 18
                                        color: root.selectedProfileIndex === index ? root.colAccent : root.colMuted
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    spacing: 3

                                    Text {
                                        Layout.fillWidth: true
                                        text: modelData.name || "Sin nombre"
                                        font.pixelSize: 14
                                        font.bold: true
                                        color: root.colFg
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: (modelData.user ? modelData.user + " @ " : "") + (modelData.host || "IP no configurada")
                                        font.pixelSize: 11
                                        color: root.colMuted
                                        elide: Text.ElideRight
                                    }
                                }

                                // Edit Profile Button
                                Rectangle {
                                    id: btnEdit
                                    Layout.preferredWidth: 28
                                    Layout.preferredHeight: 28
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: 4
                                    color: editHover.hovered ? "#1d2e2b" : "transparent"
                                    border.color: editHover.hovered ? root.colAccent : "transparent"
                                    border.width: 1

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰏫"
                                        font.pixelSize: 14
                                        color: editHover.hovered ? root.colAccent : root.colMuted
                                    }

                                    HoverHandler { id: editHover }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.openEditConnectionDialog(modelData);
                                        }
                                    }
                                }

                                Rectangle {
                                    id: btnDelete
                                    Layout.preferredWidth: 28
                                    Layout.preferredHeight: 28
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: 4
                                    color: delHover.hovered ? "#3d1f24" : "transparent"
                                    border.color: delHover.hovered ? "#f38ba8" : "transparent"
                                    border.width: 1

                                    Text {
                                        anchors.centerIn: parent
                                        text: "󰆴"
                                        font.pixelSize: 14
                                        color: delHover.hovered ? "#f38ba8" : root.colMuted
                                    }

                                    HoverHandler { id: delHover }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.promptDeleteProfile(modelData.name);
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Vertical Divider
                Rectangle {
                    Layout.fillHeight: true
                    width: 1
                    color: root.colBorder
                }

                // Right Panel: Monitor & Features Tuning (Scrollable)
                ScrollView {
                    id: rightScroll
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                    ScrollBar.vertical: ScrollBar {
                        parent: rightScroll
                        anchors.top: rightScroll.top
                        anchors.right: rightScroll.right
                        anchors.bottom: rightScroll.bottom
                        policy: ScrollBar.AsNeeded
                        width: 4
                        contentItem: Rectangle {
                            implicitWidth: 4
                            radius: 2
                            color: root.colAccent
                            opacity: 0.5
                        }
                    }

                    ColumnLayout {
                        width: rightScroll.availableWidth - 4
                        spacing: 14

                    // L9-a (T5c): the PANTALLAS ACTIVAS chips were removed
                    // (S9) and the L7 overlay is gone — the map is THE
                    // selection control and lives INLINE in the layout flow,
                    // at full layout width (no anchor math against mainCard),
                    // NOT collapsible: the RDP disposition stays always
                    // visible.
                    // BEGIN MONITOR MAP SECTION (L9-a — inline, NOT collapsible)
                    ColumnLayout {
                        id: mapSection
                        Layout.fillWidth: true
                        visible: root.monitors.length > 0
                        spacing: 8

                        // The old collapsed-bar summary line, now the plain
                        // heading above the inline map.
                        readonly property string headingText: {
                            var n = root.monitors ? root.monitors.length : 0;
                            // T10-A (L11): count only LIVE checked ids — a
                            // stale/phantom key can never inflate the count.
                            var sel = root.liveCheckedIds().length;
                            return "PANTALLAS: " + n + " · " + sel + " seleccionadas";
                        }

                        Text {
                            Layout.fillWidth: true
                            text: mapSection.headingText
                            font.pixelSize: 11
                            font.bold: true
                            color: root.colMuted
                            elide: Text.ElideRight
                        }

                        // Disposition Map — THE selection control (S9,
                        // supersedes the S8 visual-only aspect for the map):
                        // draws the REAL WM disposition from the canonical
                        // logical geometry (x, y, w, h) of root.monitors;
                        // clicking a rectangle toggles that monitor (the
                        // PANTALLAS ACTIVAS chips are REMOVED — the device
                        // toggles stay, inside the DISPOSITIVOS collapsible).
                        // Each rectangle shows its resolution.
                        Rectangle {
                            id: monitorMap
                            Layout.fillWidth: true
                            visible: monitorMap.mapValid
                            Layout.preferredHeight: monitorMap.mapValid ? monitorMap.drawH + 2 * monitorMap.pad : 0
                            radius: 4
                            color: "transparent"

                            // Bounding box over all monitors in canonical
                            // logical coords; entries with missing/invalid
                            // coords are skipped (defensive).
                            property var geom: {
                                var mons = root.monitors;
                                var minX = 0, minY = 0, maxX = 0, maxY = 0;
                                var first = true;
                                for (var i = 0; i < mons.length; i++) {
                                    var mo = mons[i];
                                    if (!mo || typeof mo.x !== "number" || typeof mo.y !== "number"
                                            || typeof mo.w !== "number" || typeof mo.h !== "number"
                                            || mo.w <= 0 || mo.h <= 0) {
                                        continue;
                                    }
                                    if (first) {
                                        minX = mo.x; minY = mo.y;
                                        maxX = mo.x + mo.w; maxY = mo.y + mo.h;
                                        first = false;
                                    } else {
                                        if (mo.x < minX) minX = mo.x;
                                        if (mo.y < minY) minY = mo.y;
                                        if (mo.x + mo.w > maxX) maxX = mo.x + mo.w;
                                        if (mo.y + mo.h > maxY) maxY = mo.y + mo.h;
                                    }
                                }
                                return { valid: !first, minX: minX, minY: minY,
                                         maxX: maxX, maxY: maxY,
                                         tw: maxX - minX, th: maxY - minY };
                            }
                            readonly property bool mapValid: geom.valid
                            // Padding around the drawn boxes (px).
                            readonly property int pad: 6
                            // Cap so a tall/odd layout cannot blow the menu.
                            readonly property int mapMaxH: 110
                            // Aspect-preserving scale-to-fit into the width.
                            readonly property real drawScale: mapValid && geom.tw > 0 && geom.th > 0
                                    ? Math.min((width - 2 * pad) / geom.tw, mapMaxH / geom.th) : 0
                            readonly property real drawH: mapValid ? geom.th * drawScale : 0
                            // Center horizontally, pad below the top edge.
                            readonly property real offX: (width - geom.tw * drawScale) / 2 - geom.minX * drawScale
                            readonly property real offY: pad - geom.minY * drawScale

                            Repeater {
                                model: root.monitors
                                delegate: Rectangle {
                                    id: monRect
                                    property var mo: modelData || null
                                    property bool moValid: mo !== null
                                            && typeof mo.x === "number" && typeof mo.y === "number"
                                            && typeof mo.w === "number" && typeof mo.h === "number"
                                            && mo.w > 0 && mo.h > 0
                                    property bool moChecked: mo !== null && !!root.checkedMonitors[mo.id]
                                    visible: moValid
                                    x: moValid ? monitorMap.offX + (mo.x - monitorMap.geom.minX) * monitorMap.drawScale : 0
                                    y: moValid ? monitorMap.offY + (mo.y - monitorMap.geom.minY) * monitorMap.drawScale : 0
                                    width: moValid ? Math.max(10, mo.w * monitorMap.drawScale) : 0
                                    height: moValid ? Math.max(10, mo.h * monitorMap.drawScale) : 0
                                    radius: 4
                                    color: moChecked ? "#23332f" : root.colCard
                                    border.color: moChecked ? root.colAccent : root.colBorder
                                    border.width: moChecked ? 2 : 1

                                    Text {
                                        anchors.fill: parent
                                        anchors.margins: 4
                                        anchors.bottomMargin: 14
                                        verticalAlignment: Text.AlignVCenter
                                        horizontalAlignment: Text.AlignHCenter
                                        text: parent.moValid
                                                ? (parent.moChecked ? "✓ " : "") + (parent.mo.desc || parent.mo.id || "")
                                                : ""
                                        font.pixelSize: 10
                                        color: parent.moChecked ? root.colAccent : root.colMuted
                                        elide: Text.ElideRight
                                        clip: true
                                    }

                                    // S9: resolution label (WxH) — the output's
                                    // CURRENT backend mode when known, canonical
                                    // logical w×h fallback. Reads root.outputModes
                                    // inline so the label follows a successful
                                    // in-place mode change.
                                    Text {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.margins: 3
                                        text: {
                                            if (!parent.moValid) return "";
                                            var e = root.outputModes[parent.mo.id];
                                            var cur = (e && e.current) ? String(e.current).split("@")[0] : "";
                                            return cur || (parent.mo.w + "×" + parent.mo.h);
                                        }
                                        font.pixelSize: 9
                                        color: parent.moChecked ? root.colAccent : root.colMuted
                                        elide: Text.ElideRight
                                        clip: true
                                    }

                                    // S9: the map is the selection control —
                                    // clicking the rectangle toggles that monitor
                                    // (same toggle semantics the removed chips had;
                                    // the optMultimon = (cnt > 1) derivation moved
                                    // into root.toggleMonitorSelection).
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleMonitorSelection(monRect.mo ? monRect.mo.id : "")
                                    }
                                }
                            }
                        }
                        // END MONITOR MAP (S9 — clickable selection control)
                    }
                    // END MONITOR MAP SECTION (L9-a)

                    // BEGIN RESOLUCIONES SECTION (collapsible — collapsed by default)
                    // L10: ONE session-wide picker sizes the RUNNING RDP
                    // WINDOW (with +dynamic-resolution the remote desktop
                    // follows the window live) — NOT the physical monitor
                    // mode. Presets = the union of all outputs' REAL
                    // backend modes (data contract `modes`), deduped WxH;
                    // NO current marking (the window size is whatever it
                    // is). Picking spawns the engine action via setModeProc
                    // (rc≠0 → inline warning below). Collapsed by default;
                    // hidden entirely without monitors (degraded
                    // COMPOSITOR=none).
                    CollapsibleSection {
                        visible: root.monitors.length > 0
                        title: "RESOLUCIONES"
                        summary: "RESOLUCIÓN DE LA SESIÓN RDP"

                        // T11-B2 (S10): LAUNCH-TIME resolution, persisted per
                        // profile by the engine. Dynamic = the remote desktop
                        // follows the window. Fixed = the full remote
                        // resolution scaled to ONE window; under niri one
                        // window cannot cross monitors, so with 2+ screens
                        // the combined canvas is shown in ONE window on the
                        // largest selected screen. The client has no
                        // letterbox/stretch flag: bands/stretch is realized
                        // by the engine through the window geometry.
                        Text {
                            text: "AL CONECTAR · " + (root.optRdpMode === "fixed"
                                  ? ("FIJA " + (root.optRdpSize || "?") + " (" + (root.optRdpFit === "stretch" ? "estirar" : "bandas") + ")")
                                  : "DINÁMICA")
                            font.pixelSize: 10
                            font.bold: true
                            color: root.colMuted
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Repeater {
                                model: [
                                    { id: "dynamic", label: "Dinámico (sigue la ventana)" },
                                    { id: "fixed", label: "Fijo (escalado a la ventana)" }
                                ]
                                delegate: Rectangle {
                                    id: rdpModeChip
                                    Layout.fillWidth: true
                                    height: 32
                                    radius: 4
                                    property bool isSelected: root.optRdpMode === modelData.id
                                    color: isSelected ? root.colAccent : root.colCard
                                    border.color: isSelected ? root.colAccent : root.colBorder
                                    border.width: 1

                                    Text {
                                        anchors.centerIn: parent
                                        text: modelData.label
                                        font.pixelSize: 11
                                        font.bold: rdpModeChip.isSelected
                                        color: rdpModeChip.isSelected ? "#000000" : root.colFg
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            if (modelData.id === "fixed") {
                                                root.optRdpMode = "fixed";
                                            } else {
                                                root.optRdpMode = "dynamic";
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: root.optRdpMode === "fixed"
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                TextField {
                                    id: rdpSizeField
                                    Layout.fillWidth: true
                                    text: root.optRdpSize
                                    placeholderText: "ancho x alto (ej: 5760x1080)"
                                    font.pixelSize: 11
                                    selectByMouse: true
                                    onTextEdited: root.optRdpSize = text
                                }

                                ComboBox {
                                    id: rdpPresetCombo
                                    Layout.preferredWidth: 150
                                    model: root.fixedPresets(root.outputModes, root.checkedMonitors)
                                    enabled: rdpPresetCombo.model && rdpPresetCombo.model.length > 0
                                    displayText: "Presets"
                                    font.pixelSize: 10
                                    onActivated: {
                                        if (rdpPresetCombo.model && currentIndex >= 0) {
                                            root.optRdpSize = String(rdpPresetCombo.model[currentIndex] || currentText);
                                        }
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: root.optRdpSize !== "" && !root.rdpSizeValid(root.optRdpSize)
                                text: "Formato inválido: usá ancho x alto (por ejemplo 1920x1080, máximo 32766). Si queda así se conecta en modo dinámico."
                                color: "#f38ba8"
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                Layout.fillWidth: true
                                visible: root.optRdpSize === ""
                                text: "Sin resolución escrita: se conecta en modo dinámico."
                                color: root.colMuted
                                font.pixelSize: 10
                                wrapMode: Text.WordWrap
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Repeater {
                                    model: [
                                        { id: "bands", label: "Bandas (mantiene la proporción)" },
                                        { id: "stretch", label: "Estirar (llena la pantalla)" }
                                    ]
                                    delegate: Rectangle {
                                        id: rdpFitChip
                                        Layout.fillWidth: true
                                        height: 32
                                        radius: 4
                                        property bool isSelected: root.optRdpFit === modelData.id
                                        color: isSelected ? root.colAccent : root.colCard
                                        border.color: isSelected ? root.colAccent : root.colBorder
                                        border.width: 1

                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData.label
                                            font.pixelSize: 11
                                            font.bold: rdpFitChip.isSelected
                                            color: rdpFitChip.isSelected ? "#000000" : root.colFg
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (modelData.id === "stretch") {
                                                    root.optRdpFit = "stretch";
                                                } else {
                                                    root.optRdpFit = "bands";
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            text: "SESIÓN EN CURSO"
                            font.pixelSize: 10
                            font.bold: true
                            color: root.colMuted
                        }

                        ComboBox {
                            id: sizeCombo
                            Layout.fillWidth: true
                            model: root.rdpSizePresets(root.outputModes)
                            enabled: sizeCombo.model && sizeCombo.model.length > 0
                            font.pixelSize: 10
                            onActivated: {
                                if (sizeCombo.model && currentIndex >= 0) {
                                    root.setRdpSize(sizeCombo.model[currentIndex] || currentText);
                                }
                            }
                        }

                        // L10: visible inline warning when the engine
                        // action fails (rc≠0) — MSG_MODE_SET_FAILED pair,
                        // i18n es/en.
                        Text {
                            Layout.fillWidth: true
                            visible: root.modeSetWarning !== ""
                            text: root.modeSetWarning
                            color: "#f38ba8"
                            font.pixelSize: 10
                            wrapMode: Text.WordWrap
                        }
                    }
                    // END RESOLUCIONES SECTION (collapsible — collapsed by default)

                    // BEGIN DISPOSITIVOS SECTION (collapsible — collapsed by default)
                    // L9-b (T5c): the device/redirect toggles — bindings
                    // byte-identical to the pre-L9 layout; only the wrapper
                    // changed (plain section → collapsible sub-menu).
                    CollapsibleSection {
                        title: "DISPOSITIVOS Y REDIRECCIONES"

                        GridLayout {
                            Layout.fillWidth: true
                            columns: 2
                            rowSpacing: 10
                            columnSpacing: 14

                            // Audio Switch
                            Rectangle {
                                Layout.fillWidth: true
                                height: 44
                                radius: 4
                                color: root.colCard
                                border.color: root.colBorder
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text { text: "󰕾"; font.pixelSize: 15; color: root.colAccent }
                                    Text { text: "Audio Local"; color: root.colFg; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideNone }
                                    Switch { checked: root.optAudio; onToggled: root.optAudio = checked }
                                }
                            }

                            // Clipboard Switch
                            Rectangle {
                                Layout.fillWidth: true
                                height: 44
                                radius: 4
                                color: root.colCard
                                border.color: root.colBorder
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text { text: "󰅌"; font.pixelSize: 15; color: root.colAccent }
                                    Text { text: "Portapapeles"; color: root.colFg; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideNone }
                                    Switch { checked: root.optClipboard; onToggled: root.optClipboard = checked }
                                }
                            }

                            // Shared Drive Switch
                            Rectangle {
                                Layout.fillWidth: true
                                height: 44
                                radius: 4
                                color: root.colCard
                                border.color: root.colBorder
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text { text: "󰉉"; font.pixelSize: 15; color: root.colAccent }
                                    Text { text: "Disco Compartido"; color: root.colFg; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideNone }
                                    Switch { checked: root.optDrive; onToggled: root.optDrive = checked }
                                }
                            }

                            // USB Redirect Switch
                            Rectangle {
                                Layout.fillWidth: true
                                height: 44
                                radius: 4
                                color: root.colCard
                                border.color: root.colBorder
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text { text: "󰕓"; font.pixelSize: 15; color: root.colAccent }
                                    Text { text: "Redirección USB"; color: root.colFg; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideNone }
                                    Switch { checked: root.optUsb; onToggled: root.optUsb = checked }
                                }
                            }

                            // Webcam Switch
                            Rectangle {
                                Layout.fillWidth: true
                                height: 44
                                radius: 4
                                color: root.colCard
                                border.color: root.colBorder
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text { text: "󰄀"; font.pixelSize: 15; color: root.colAccent }
                                    Text { text: "Cámara Web"; color: root.colFg; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideNone }
                                    Switch { checked: root.optWebcam; onToggled: root.optWebcam = checked }
                                }
                            }

                            // Fullscreen Switch
                            Rectangle {
                                Layout.fillWidth: true
                                height: 44
                                radius: 4
                                color: root.colCard
                                border.color: root.colBorder
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text { text: "󰍺"; font.pixelSize: 15; color: root.colAccent }
                                    Text { text: "Pantalla Completa"; color: root.colFg; font.pixelSize: 12; Layout.fillWidth: true; elide: Text.ElideNone }
                                    Switch { checked: root.optFullscreen; onToggled: root.optFullscreen = checked }
                                }
                            }

                            // Escalar al redimensionar Switch
                            Rectangle {
                                Layout.fillWidth: true
                                height: 44
                                radius: 4
                                color: root.colCard
                                border.color: root.colBorder
                                opacity: root.optMultimon ? 0.4 : 1.0
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    Text { text: "󰖲"; font.pixelSize: 15; color: root.colAccent }
                                    Text {
                                        text: root.optMultimon ? "Escalar (Solo 1 pantalla)" : "Escalar al redimensionar"
                                        color: root.colFg
                                        font.pixelSize: 12
                                        Layout.fillWidth: true
                                        elide: Text.ElideNone
                                    }
                                    Switch {
                                        checked: !root.optMultimon && root.optSmartSizing
                                        enabled: !root.optMultimon
                                        onToggled: root.optSmartSizing = checked
                                    }
                                }
                            }
                        }
                    }
                    // END DISPOSITIVOS SECTION (collapsible — collapsed by default)

                    // MOTOR RDP (CLIENTE) — collapsible sub-menu (L9-b); the
                    // header summary keeps the active client visible while
                    // collapsed.
                    CollapsibleSection {
                        title: "MOTOR RDP (CLIENTE)"
                        summary: root.optClient

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Repeater {
                                model: [
                                    { id: "x11", label: "X11 (VAAPI)", icon: "󰍹" },
                                    { id: "sdl", label: "SDL3 (Wayland)", icon: "󰨇" },
                                    { id: "wayland", label: "Wayland (wl)", icon: "󰟀" },
                                    { id: "ironrdp", label: "IronRDP (Rust)", icon: "󱘗" }
                                ]
                                delegate: Rectangle {
                                    id: clientChip
                                    Layout.fillWidth: true
                                    height: 36
                                    radius: 4
                                    property bool isSelected: root.optClient === modelData.id
                                    color: isSelected ? root.colAccent : root.colCard
                                    border.color: isSelected ? root.colAccent : root.colBorder
                                    border.width: 1

                                    RowLayout {
                                        anchors.centerIn: parent
                                        spacing: 8
                                        Text {
                                            text: modelData.icon
                                            font.pixelSize: 13
                                            color: clientChip.isSelected ? "#000000" : root.colAccent
                                        }
                                        Text {
                                            text: modelData.label
                                            font.pixelSize: 11
                                            font.bold: clientChip.isSelected
                                            color: clientChip.isSelected ? "#000000" : root.colFg
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.optClient = modelData.id;
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // ARGUMENTOS EXTRA (VOLÁTIL) — collapsible sub-menu
                    // (L9-b); the volatile per-launch flags stay out of the
                    // always-visible surface.
                    CollapsibleSection {
                        title: "ARGUMENTOS EXTRA (VOLÁTIL)"

                        Rectangle {
                            Layout.fillWidth: true
                            height: 36
                            radius: 4
                            color: root.colCard
                            border.color: extraArgsInput.activeFocus ? root.colAccent : root.colBorder
                            border.width: 1

                            TextInput {
                                id: extraArgsInput
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                verticalAlignment: TextInput.AlignVCenter
                                color: root.colFg
                                font.pixelSize: 12
                                selectByMouse: true
                                clip: true
                                text: root.optExtraArgs
                                onTextChanged: root.optExtraArgs = text

                                Text {
                                    anchors.fill: parent
                                    verticalAlignment: Text.AlignVCenter
                                    text: "ej: /multimon:force /bpp:24"
                                    color: root.colMuted
                                    font.pixelSize: 12
                                    visible: !extraArgsInput.text && !extraArgsInput.activeFocus
                                }
                            }
                        }
                    }

                    Item { Layout.preferredHeight: 10 }
                    }
                }
            }

            // Footer Separator
            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: root.colBorder
            }

            // Footer Actions
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                spacing: 12

                // Create Connection Button (Bottom Left)
                Rectangle {
                    Layout.preferredWidth: 155
                    Layout.preferredHeight: 38
                    Layout.alignment: Qt.AlignVCenter
                    radius: 4
                    color: btnNewHover.hovered ? "#1b2522" : root.colCard
                    border.color: root.colAccent
                    border.width: 1

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 8
                        Text { text: "󰐕"; font.pixelSize: 15; color: root.colAccent }
                        Text { text: "Crear Conexión"; font.pixelSize: 13; font.bold: true; color: root.colAccent }
                    }

                    HoverHandler { id: btnNewHover }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.openNewConnectionDialog()
                    }
                }

                Item { Layout.fillWidth: true }

                // Cancel Button
                Rectangle {
                    Layout.preferredWidth: 110
                    Layout.preferredHeight: 38
                    Layout.alignment: Qt.AlignVCenter
                    radius: 4
                    color: btnCancelHover.hovered ? "#222a28" : root.colCard
                    border.color: root.colBorder
                    border.width: 1

                    Text {
                        anchors.centerIn: parent
                        text: "Cancelar"
                        font.pixelSize: 13
                        color: root.colFg
                    }

                    HoverHandler { id: btnCancelHover }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.doCancel()
                    }
                }

                // Connect Button
                Rectangle {
                    Layout.preferredWidth: 140
                    Layout.preferredHeight: 38
                    Layout.alignment: Qt.AlignVCenter
                    radius: 4
                    color: btnConnHover.hovered ? Qt.lighter(root.colAccent, 1.1) : root.colAccent

                    RowLayout {
                        anchors.centerIn: parent
                        spacing: 6
                        Text { text: "󰐊"; font.pixelSize: 14; color: "#000000" }
                        Text { text: "Conectar"; font.pixelSize: 13; font.bold: true; color: "#000000" }
                    }

                    HoverHandler { id: btnConnHover }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.doConnect()
                    }
                }
            }
        }

        // Delete Confirmation Modal Overlay
        Rectangle {
            id: deleteConfirmModal
            anchors.fill: parent
            visible: root.showDeleteConfirm
            color: "#cc070d0b"
            radius: 4
            z: 100

            MouseArea {
                anchors.fill: parent
                onClicked: {}
            }

            Rectangle {
                anchors.centerIn: parent
                width: 440
                height: 210
                radius: 6
                color: root.colCard
                border.color: "#f38ba8"
                border.width: 1

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 22
                    spacing: 14

                    RowLayout {
                        spacing: 12
                        Text {
                            text: "󰆴"
                            font.pixelSize: 22
                            color: "#f38ba8"
                        }
                        Text {
                            text: "¿Eliminar conexión?"
                            font.pixelSize: 16
                            font.bold: true
                            color: root.colFg
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: "¿Estás seguro de que deseas eliminar el perfil '" + root.profileToDelete + "'?\nEsta acción eliminará el archivo de configuración permanentemente."
                        font.pixelSize: 12
                        color: root.colFg
                        wrapMode: Text.WordWrap
                    }

                    Item { Layout.fillHeight: true }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            width: 100
                            height: 36
                            radius: 4
                            color: cancelDelHover.hovered ? "#222a28" : root.colBg
                            border.color: root.colBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "Cancelar"
                                font.pixelSize: 12
                                color: root.colFg
                            }
                            HoverHandler { id: cancelDelHover }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.showDeleteConfirm = false
                            }
                        }

                        Rectangle {
                            width: 110
                            height: 36
                            radius: 4
                            color: confirmDelHover.hovered ? "#e05575" : "#f38ba8"

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                Text { text: "󰆴"; font.pixelSize: 13; color: "#000000" }
                                Text { text: "Eliminar"; font.pixelSize: 12; font.bold: true; color: "#000000" }
                            }
                            HoverHandler { id: confirmDelHover }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.executeDeleteProfile(root.profileToDelete)
                            }
                        }
                    }
                }
            }
        }

        // New Connection Modal Overlay
        Rectangle {
            id: newConnectionModal
            anchors.fill: parent
            visible: root.showNewConnectionModal
            color: "#cc070d0b"
            radius: 4
            z: 100

            MouseArea {
                anchors.fill: parent
                onClicked: {}
            }

            Rectangle {
                anchors.centerIn: parent
                width: 480
                height: 480
                radius: 6
                color: root.colCard
                border.color: root.colAccent
                border.width: 1

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 22
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            text: root.isEditMode ? "󰏫" : "󰐕"
                            font.pixelSize: 20
                            color: root.colAccent
                        }
                        ColumnLayout {
                            spacing: 2
                            Text {
                                text: root.isEditMode ? "Editar Conexión RDP" : "Nueva Conexión RDP"
                                font.pixelSize: 16
                                font.bold: true
                                color: root.colFg
                            }
                            Text {
                                text: root.isEditMode ? "Modifica los campos básicos del perfil" : "Configuración básica del perfil"
                                font.pixelSize: 11
                                color: root.colMuted
                            }
                        }

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            width: 24
                            height: 24
                            radius: 4
                            color: closeNewHover.hovered ? "#30ffffff" : "transparent"
                            Text {
                                anchors.centerIn: parent
                                text: "✕"
                                font.pixelSize: 12
                                color: root.colMuted
                            }
                            HoverHandler { id: closeNewHover }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.showNewConnectionModal = false
                            }
                        }
                    }

                    // Separator
                    Rectangle {
                        Layout.fillWidth: true
                        height: 1
                        color: root.colBorder
                    }

                    // Error text
                    Text {
                        Layout.fillWidth: true
                        visible: root.newConnErrorText.length > 0
                        text: root.newConnErrorText
                        font.pixelSize: 11
                        font.bold: true
                        color: "#f38ba8"
                    }

                    // Form fields
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        // Profile Name
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Text { text: "Nombre del Perfil *"; font.pixelSize: 11; font.bold: true; color: root.colMuted }
                            Rectangle {
                                Layout.fillWidth: true
                                height: 36
                                radius: 4
                                color: root.colBg
                                border.color: newNameInput.activeFocus ? root.colAccent : root.colBorder
                                border.width: 1
                                TextInput {
                                    id: newNameInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: root.colFg
                                    font.pixelSize: 12
                                    selectByMouse: true
                                    clip: true
                                    KeyNavigation.tab: newHostInput
                                    Keys.onReturnPressed: newHostInput.forceActiveFocus()
                                    Text {
                                        anchors.fill: parent
                                        verticalAlignment: Text.AlignVCenter
                                        text: "ej: Oficina"
                                        color: root.colMuted
                                        font.pixelSize: 12
                                        visible: !newNameInput.text && !newNameInput.activeFocus
                                    }
                                }
                            }
                        }

                        // Host / IP
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Text { text: "Servidor / Host (IP o dominio) *"; font.pixelSize: 11; font.bold: true; color: root.colMuted }
                            Rectangle {
                                Layout.fillWidth: true
                                height: 36
                                radius: 4
                                color: root.colBg
                                border.color: newHostInput.activeFocus ? root.colAccent : root.colBorder
                                border.width: 1
                                TextInput {
                                    id: newHostInput
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    verticalAlignment: TextInput.AlignVCenter
                                    color: root.colFg
                                    font.pixelSize: 12
                                    selectByMouse: true
                                    clip: true
                                    KeyNavigation.tab: newUserInput
                                    Keys.onReturnPressed: newUserInput.forceActiveFocus()
                                    Text {
                                        anchors.fill: parent
                                        verticalAlignment: Text.AlignVCenter
                                        text: "ej: 192.168.1.100 o rdp.empresa.cl"
                                        color: root.colMuted
                                        font.pixelSize: 12
                                        visible: !newHostInput.text && !newHostInput.activeFocus
                                    }
                                }
                            }
                        }

                        // User and Domain row
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                Text { text: "Usuario"; font.pixelSize: 11; font.bold: true; color: root.colMuted }
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 36
                                    radius: 4
                                    color: root.colBg
                                    border.color: newUserInput.activeFocus ? root.colAccent : root.colBorder
                                    border.width: 1
                                    TextInput {
                                        id: newUserInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: root.colFg
                                        font.pixelSize: 12
                                        selectByMouse: true
                                        clip: true
                                        KeyNavigation.tab: newDomainInput
                                        Keys.onReturnPressed: newDomainInput.forceActiveFocus()
                                        Text {
                                            anchors.fill: parent
                                            verticalAlignment: Text.AlignVCenter
                                            text: "ej: admin@dominio.cl"
                                            color: root.colMuted
                                            font.pixelSize: 12
                                            visible: !newUserInput.text && !newUserInput.activeFocus
                                        }
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                Text { text: "Dominio"; font.pixelSize: 11; font.bold: true; color: root.colMuted }
                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 36
                                    radius: 4
                                    color: root.colBg
                                    border.color: newDomainInput.activeFocus ? root.colAccent : root.colBorder
                                    border.width: 1
                                    TextInput {
                                        id: newDomainInput
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: root.colFg
                                        font.pixelSize: 12
                                        selectByMouse: true
                                        clip: true
                                        KeyNavigation.tab: newPassInput
                                        Keys.onReturnPressed: newPassInput.forceActiveFocus()
                                        Text {
                                            anchors.fill: parent
                                            verticalAlignment: Text.AlignVCenter
                                            text: "MicrosoftAccount / vacío"
                                            color: root.colMuted
                                            font.pixelSize: 12
                                            visible: !newDomainInput.text && !newDomainInput.activeFocus
                                        }
                                    }
                                }
                            }
                        }

                        // Password
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Text { text: "Contraseña"; font.pixelSize: 11; font.bold: true; color: root.colMuted }
                            Rectangle {
                                id: passFieldRect
                                Layout.fillWidth: true
                                height: 36
                                radius: 4
                                color: root.colBg
                                border.color: newPassInput.activeFocus ? root.colAccent : root.colBorder
                                border.width: 1
                                property bool showPass: false

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 6
                                    spacing: 6

                                    TextInput {
                                        id: newPassInput
                                        Layout.fillWidth: true
                                        verticalAlignment: TextInput.AlignVCenter
                                        color: root.colFg
                                        font.pixelSize: 12
                                        echoMode: passFieldRect.showPass ? TextInput.Normal : TextInput.Password
                                        selectByMouse: true
                                        clip: true
                                        Keys.onReturnPressed: root.saveConnection(root.isEditMode, root.editingOriginalName, newNameInput.text, newHostInput.text, newUserInput.text, newPassInput.text, newDomainInput.text)
                                        Text {
                                            anchors.fill: parent
                                            verticalAlignment: Text.AlignVCenter
                                            text: "Contraseña RDP"
                                            color: root.colMuted
                                            font.pixelSize: 12
                                            visible: !newPassInput.text && !newPassInput.activeFocus
                                        }
                                    }

                                    Rectangle {
                                        width: 24
                                        height: 24
                                        radius: 3
                                        color: passEyeHover.hovered ? "#222a28" : "transparent"
                                        Text {
                                            anchors.centerIn: parent
                                            text: passFieldRect.showPass ? "󰈈" : "󰈉"
                                            font.pixelSize: 13
                                            color: root.colMuted
                                        }
                                        HoverHandler { id: passEyeHover }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: passFieldRect.showPass = !passFieldRect.showPass
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    // Action buttons
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            width: 100
                            height: 36
                            radius: 4
                            color: cancelNewHover.hovered ? "#222a28" : root.colBg
                            border.color: root.colBorder
                            border.width: 1

                            Text {
                                anchors.centerIn: parent
                                text: "Cancelar"
                                font.pixelSize: 12
                                color: root.colFg
                            }
                            HoverHandler { id: cancelNewHover }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.showNewConnectionModal = false
                            }
                        }

                        Rectangle {
                            width: 130
                            height: 36
                            radius: 4
                            color: saveNewHover.hovered ? Qt.lighter(root.colAccent, 1.1) : root.colAccent

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                Text { text: "󰄬"; font.pixelSize: 13; color: "#000000" }
                                Text { text: root.isEditMode ? "Guardar Cambios" : "Crear Perfil"; font.pixelSize: 12; font.bold: true; color: "#000000" }
                            }
                            HoverHandler { id: saveNewHover }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.saveConnection(root.isEditMode, root.editingOriginalName, newNameInput.text, newHostInput.text, newUserInput.text, newPassInput.text, newDomainInput.text)
                            }
                        }
                    }
                }
            }
        }
    }
}
