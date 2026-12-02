#!/usr/bin/env bash
set -euo pipefail

# The kasa CLI is safe as a single, waited-for command. Plasma's executable
# DataSource is not: disconnectSource() SIGTERMs kasa mid-TCP, and sliders
# spawned overlapping processes. kasa.py holds a lock and the QML waits
# for the exit code before disconnecting. Discovery is a UDP broadcast only.
# This does not touch the desk-lamp widget (org.kde.desklamp / desklamp.py).

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_HELPER="$HERE/kasa.py"
PLASMOID_DIR="$HOME/.local/share/plasma/plasmoids/org.kde.kasa"
CONTENTS_DIR="$PLASMOID_DIR/contents"
UI_DIR="$CONTENTS_DIR/ui"
ICONS_DIR="$CONTENTS_DIR/icons"
SCRIPTS_DIR="$CONTENTS_DIR/scripts"
HELPER="$SCRIPTS_DIR/kasa.py"
JSON_PY="$(command -v python3)"

echo "==> 1. Checking dependencies..."
if [ ! -f "$SRC_HELPER" ]; then
    echo "    [!] Missing $SRC_HELPER"
    exit 1
fi
if [ -z "$JSON_PY" ]; then
    echo "    [!] python3 is required"
    exit 1
fi
if ! command -v kbuildsycoca6 &> /dev/null; then
    echo "Installing plasma-workspace build utilities..."
    sudo apt update && sudo apt install -y libkf6service-bin || true
fi

echo "==> 2. Creating plasmoid directory structure..."
mkdir -p "$UI_DIR" "$ICONS_DIR" "$SCRIPTS_DIR"
rm -f "$UI_DIR"/gemini-code-*.txt

echo "==> 3. Installing kasa helper..."
install -m 755 "$SRC_HELPER" "$HELPER"

echo "==> 4. Scanning for Kasa devices (UDP only)..."

json_ok() {
    printf '%s' "${1:-}" | "$JSON_PY" -c "
import json, sys
raw = sys.stdin.read().strip()
try:
    d = json.loads(raw)
except Exception:
    sys.exit(1)
sys.exit(0 if d.get('ok') else 1)
"
}

SCAN_JSON="$("$HELPER" scan 2>/dev/null || true)"
if json_ok "${SCAN_JSON:-}"; then
    printf '%s' "$SCAN_JSON" | "$JSON_PY" -c 'import json,sys
d=json.loads(sys.stdin.read())
devs=d.get("devices") or []
print("    [+] %d device(s)" % len(devs))
for dev in devs:
    if dev.get("auth_required"):
        state = "sign-in required"
    elif dev.get("on") is True:
        state = "on"
    elif dev.get("on") is False:
        state = "off"
    else:
        state = "unknown"
    print("        %s  %s  %s  %s" % (dev.get("alias"), dev.get("model"), dev.get("host"), state))
'
else
    echo "    [.] No devices answered. The widget will scan again when opened."
fi

echo "==> 5. Writing metadata.json..."
cat << 'EOF' > "$PLASMOID_DIR/metadata.json"
{
    "KPlugin": {
        "Authors": [
            {
                "Name": "Neil"
            }
        ],
        "Category": "Utilities",
        "Description": "See and control TP-Link Kasa devices on this network",
        "Icon": "go-home",
        "Id": "org.kde.kasa",
        "Name": "Kasa Devices",
        "Version": "2.0",
        "Website": ""
    },
    "KPackageStructure": "Plasma/Applet",
    "X-Plasma-API-Minimum-Version": "6.0"
}
EOF

echo "==> 6. Writing contents/icons/kasa.svg..."
cat << 'EOF' > "$ICONS_DIR/kasa.svg"
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="48" height="48">
  <path d="M4 11.2 12 4l8 7.2" fill="none" stroke="#ffffff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M6.5 10.4V20h11V10.4" fill="none" stroke="#ffffff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M10.5 20v-4.5h3v4.5" fill="none" stroke="#ffffff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
EOF

echo "==> 6b. Writing contents/icons/bulb.svg..."
cat << 'EOF' > "$ICONS_DIR/bulb.svg"
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="48" height="48">
  <path d="M12 2v2.5M4.93 4.93l1.77 1.77M2 12h2.5M4.93 19.07l1.77-1.77M19.07 4.93l-1.77 1.77M22 12h-2.5M19.07 19.07l-1.77-1.77"
        stroke="#ffffff" stroke-width="2" stroke-linecap="round"/>
  <path d="M9 18h6m-5 3h4m-3-16a6 6 0 0 1 6 6c0 2.22-1.21 4.16-3 5.2V17a1 1 0 0 1-1 1h-4a1 1 0 0 1-1-1v-1.8C8.21 15.16 7 13.22 7 11a6 6 0 0 1 6-6z"
        fill="none" stroke="#ffffff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M10 12l2-3 2 3" fill="none" stroke="#ffffff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
</svg>
EOF

echo "==> 7. Writing contents/ui/main.qml..."
rm -f "$CONTENTS_DIR/config/main.xml"
cat << EOF > "$UI_DIR/main.qml"
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.extras as PlasmaExtras
import org.kde.plasma.plasma5support as Plasma5Support

PlasmoidItem {
    id: root

    property string helper: "$HELPER"
    property var devices: []
    property string selectedKey: ""
    property var selected: null
    property var cmdQueue: []
    property var inflight: null

    property bool busy: false
    property bool scanning: false
    property bool dragging: false
    property string lastError: ""
    property string pendingFeature: ""
    property int pendingA: 0
    property int pendingB: 0

    preferredRepresentation: compactRepresentation
    Plasmoid.title: "Kasa"

    function shQuote(value) {
        return "'" + String(value).split("'").join("'\"'\"'") + "'";
    }

    function enqueue(cmd, coalesce) {
        var next = [];
        for (var i = 0; i < root.cmdQueue.length; i++) {
            if (coalesce !== "" && root.cmdQueue[i].coalesce === coalesce)
                continue;
            next.push(root.cmdQueue[i]);
        }
        next.push({cmd: cmd, coalesce: coalesce});
        root.cmdQueue = next;
        pump();
    }

    function pump() {
        if (root.busy)
            return;
        if (root.cmdQueue.length === 0)
            return;
        root.busy = true;
        var item = root.cmdQueue[0];
        var rest = [];
        for (var i = 1; i < root.cmdQueue.length; i++)
            rest.push(root.cmdQueue[i]);
        root.cmdQueue = rest;
        root.inflight = item;
        commandWatchdog.restart();
        executableDataSource.exec(item.cmd);
    }

    function scan() {
        root.scanning = true;
        root.lastError = "";
        enqueue(root.shQuote(root.helper) + " scan", "scan");
    }

    function quoteHost(dev) {
        var cmd = root.shQuote(root.helper) + " --host " + root.shQuote(dev.host);
        cmd += " --protocol " + root.shQuote(dev.protocol || "xor");
        if (dev.family)
            cmd += " --family " + root.shQuote(dev.family);
        if (dev.login_version)
            cmd += " --login-version " + dev.login_version;
        return cmd;
    }

    function patchDevice(key, changes) {
        var next = [];
        var updated = null;
        for (var i = 0; i < root.devices.length; i++) {
            var dev = root.devices[i];
            if (dev.key === key) {
                var copy = {};
                for (var field in dev)
                    copy[field] = dev[field];
                for (var change in changes)
                    copy[change] = changes[change];
                dev = copy;
                updated = copy;
            }
            next.push(dev);
        }
        root.devices = next;
        if (updated && root.selectedKey === key)
            root.selected = updated;
    }

    function refreshSelected() {
        var found = null;
        for (var i = 0; i < root.devices.length; i++) {
            if (root.devices[i].key === root.selectedKey) {
                found = root.devices[i];
                break;
            }
        }
        root.selected = found;
        if (root.selectedKey !== "" && !found)
            root.selectedKey = "";
    }

    function deviceTitle(dev) {
        if (!dev)
            return "";
        if (dev.alias && dev.alias !== dev.model)
            return dev.alias;
        if (dev.model && dev.host)
            return dev.model + " · " + dev.host;
        return dev.alias || dev.model || "Kasa device";
    }

    function deviceSummary(dev) {
        if (!dev)
            return "";
        if (dev.auth_required)
            return "Needs TP-Link sign-in";
        if (dev.error)
            return dev.error;
        if (dev.children && dev.children.length) {
            var onCount = 0;
            for (var i = 0; i < dev.children.length; i++) {
                if (dev.children[i].on)
                    onCount++;
            }
            return onCount + " of " + dev.children.length + " on";
        }
        if (dev.on === true) {
            var parts = ["On"];
            if (typeof dev.brightness === "number")
                parts.push(dev.brightness + "%");
            if (typeof dev.color_temp === "number" && dev.color_temp > 0)
                parts.push(dev.color_temp + "K");
            return parts.join(" · ");
        }
        if (dev.on === false)
            return "Off";
        return "State unknown";
    }

    function statusColor(dev) {
        if (!dev)
            return Kirigami.Theme.textColor;
        if (dev.auth_required || dev.error)
            return Kirigami.Theme.negativeTextColor;
        if (dev.on === true)
            return Kirigami.Theme.positiveTextColor;
        return Kirigami.Theme.textColor;
    }

    function hasControl(name) {
        var dev = root.selected;
        if (!dev || dev.auth_required || !dev.controls)
            return false;
        for (var i = 0; i < dev.controls.length; i++) {
            if (dev.controls[i] === name)
                return true;
        }
        return false;
    }

    function queueFeature(feature, value) {
        var dev = root.selected;
        if (!dev)
            return;
        enqueue(root.quoteHost(dev) + " set " + feature + " " + value, dev.key + "|" + feature);
    }

    function queueHsv(hue, saturation) {
        var dev = root.selected;
        if (!dev)
            return;
        enqueue(root.quoteHost(dev) + " set hsv " + hue + " " + saturation, dev.key + "|hsv");
    }

    function setFeature(feature, value) {
        var dev = root.selected;
        if (!dev)
            return;
        var changes = {};
        if (feature === "state")
            changes.on = value === 1;
        else if (feature === "brightness")
            changes.brightness = value;
        else if (feature === "color_temp")
            changes.color_temp = value;
        else if (feature === "hue")
            changes.hue = value;
        else if (feature === "saturation")
            changes.saturation = value;
        root.patchDevice(dev.key, changes);
        queueFeature(feature, value);
    }

    function setHsv(hue, saturation) {
        var dev = root.selected;
        if (!dev)
            return;
        root.patchDevice(dev.key, {hue: hue, saturation: saturation});
        queueHsv(hue, saturation);
    }

    function setChild(childId, on) {
        var dev = root.selected;
        if (!dev || !dev.children)
            return;
        var children = [];
        var anyOn = false;
        for (var i = 0; i < dev.children.length; i++) {
            var child = dev.children[i];
            if (child.id === childId) {
                var copy = {};
                for (var field in child)
                    copy[field] = child[field];
                copy.on = on;
                child = copy;
            }
            if (child.on)
                anyOn = true;
            children.push(child);
        }
        root.patchDevice(dev.key, {children: children, on: anyOn});
        enqueue(root.quoteHost(dev) + " --child " + root.shQuote(childId) + " set state " + (on ? "1" : "0"), dev.key + "|child|" + childId);
    }

    function saveAuth() {
        enqueue(root.shQuote(root.helper)
            + " auth-set --username " + root.shQuote(userField.text)
            + " --password " + root.shQuote(passwordField.text), "auth");
    }

    function sendDebounced(feature, value) {
        root.pendingFeature = feature;
        root.pendingA = value;
        cmdTimer.restart();
    }

    function sendDebouncedHsv(hue, saturation) {
        root.pendingFeature = "hsv";
        root.pendingA = hue;
        root.pendingB = saturation;
        cmdTimer.restart();
    }

    function flushPending() {
        cmdTimer.stop();
        if (root.pendingFeature === "hsv")
            queueHsv(root.pendingA, root.pendingB);
        else if (root.pendingFeature !== "")
            queueFeature(root.pendingFeature, root.pendingA);
        root.pendingFeature = "";
    }

    function applyResult(payload, inflight) {
        var wasScan = inflight && inflight.coalesce === "scan";
        var wasAuth = inflight && inflight.coalesce === "auth";
        root.scanning = false;
        if (!payload || payload.ok !== true) {
            root.lastError = (payload && payload.error) ? String(payload.error) : "Command failed";
            root.busy = false;
            if (!wasScan)
                root.scan();
            else
                root.pump();
            return;
        }
        root.lastError = "";
        if (payload.devices) {
            var keep = root.dragging ? root.selected : null;
            root.devices = payload.devices;
            if (keep) {
                root.patchDevice(keep.key, {
                    brightness: keep.brightness,
                    color_temp: keep.color_temp,
                    hue: keep.hue,
                    saturation: keep.saturation
                });
            } else {
                root.refreshSelected();
            }
        } else if (inflight && inflight.coalesce !== "auth" && root.selected) {
            var changes = {};
            if (typeof payload.on === "boolean")
                changes.on = payload.on;
            if (typeof payload.brightness === "number")
                changes.brightness = payload.brightness;
            if (typeof payload.color_temp === "number" && payload.color_temp > 0)
                changes.color_temp = payload.color_temp;
            if (payload.child && root.selected.children) {
                var children = [];
                var anyOn = false;
                for (var i = 0; i < root.selected.children.length; i++) {
                    var child = root.selected.children[i];
                    if (child.id === payload.child && typeof payload.on === "boolean") {
                        var copy = {};
                        for (var field in child)
                            copy[field] = child[field];
                        copy.on = payload.on;
                        child = copy;
                    }
                    if (child.on)
                        anyOn = true;
                    children.push(child);
                }
                changes.children = children;
                changes.on = anyOn;
            }
            if (root.selectedKey !== "")
                root.patchDevice(root.selectedKey, changes);
        }
        root.busy = false;
        if (wasAuth)
            root.scan();
        else
            root.pump();
    }

    onSelectedKeyChanged: root.refreshSelected()

    Timer {
        id: cmdTimer
        interval: 200
        repeat: false
        onTriggered: {
            if (root.pendingFeature === "hsv")
                root.queueHsv(root.pendingA, root.pendingB);
            else if (root.pendingFeature !== "")
                root.queueFeature(root.pendingFeature, root.pendingA);
            root.pendingFeature = "";
        }
    }

    Timer {
        id: commandWatchdog
        interval: 20000
        repeat: false
        onTriggered: {
            // Do not disconnectSource here: that SIGTERMs kasa mid-TCP and
            // knocks the LB120 off Wi-Fi. Let the process finish on its own.
            root.scanning = false;
            root.lastError = "Timed out waiting for a device";
        }
    }

    Plasma5Support.DataSource {
        id: executableDataSource
        engine: "executable"
        connectedSources: []

        function exec(cmd) {
            connectSource(cmd);
        }

        onNewData: function(sourceName, data) {
            var exitCode = data["exit code"];
            if (exitCode === undefined || exitCode === "" || exitCode === null)
                return;
            commandWatchdog.stop();
            var output = (data["stdout"] || "").trim();
            var payload = null;
            try {
                payload = JSON.parse(output);
            } catch (e) {
                payload = {ok: false, error: output || (data["stderr"] || "bad helper output")};
            }
            var inflight = root.inflight;
            root.inflight = null;
            disconnectSource(sourceName);
            root.applyResult(payload, inflight);
        }
    }

    onExpandedChanged: {
        if (expanded)
            root.scan();
    }

    compactRepresentation: PlasmaComponents.ItemDelegate {
        id: compactDelegate

        contentItem: Image {
            source: Qt.resolvedUrl("../icons/kasa.svg")
            fillMode: Image.PreserveAspectFit
            sourceSize.width: compactDelegate.width
            sourceSize.height: compactDelegate.height
        }

        onClicked: root.expanded = !root.expanded
    }

    fullRepresentation: PlasmaExtras.Representation {
        // The list's longest row fits here. The desk-lamp popup is wider
        // because its sliders need the room.
        Layout.minimumWidth: Kirigami.Units.gridUnit * 16
        Layout.preferredWidth: Kirigami.Units.gridUnit * 18
        Layout.minimumHeight: implicitHeight
        Layout.preferredHeight: implicitHeight
        // A restored popup stays at the saved height unless the maximum is clamped.
        Layout.maximumHeight: implicitHeight
        // Leave the dialog frame's own padding in place. Collapsing it pulls the
        // list into the border, past the header text.

        header: PlasmaExtras.PlasmoidHeading {
            contentItem: RowLayout {
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.ToolButton {
                    visible: root.selectedKey !== ""
                    icon.name: "go-previous"
                    text: "All devices"
                    display: AbstractButton.IconOnly
                    onClicked: root.selectedKey = ""

                    PlasmaComponents.ToolTip {
                        text: parent.text
                    }
                }

                PlasmaExtras.Heading {
                    Layout.fillWidth: true
                    level: 1
                    text: root.selected ? root.deviceTitle(root.selected) : Plasmoid.title
                    elide: Text.ElideRight
                }

                PlasmaComponents.ToolButton {
                    icon.name: "view-refresh"
                    text: "Refresh"
                    display: AbstractButton.IconOnly
                    enabled: !root.busy
                    onClicked: root.scan()

                    PlasmaComponents.ToolTip {
                        text: parent.text
                    }
                }
            }
        }

        // A tall popup stretches a ColumnLayout contentItem and spreads the rows.
        // Keep the rows packed at the top, inset to line up with the header.
        contentItem: Item {
            id: contentRoot
            readonly property int sideMargin: Kirigami.Units.largeSpacing * 2
            implicitWidth: contentColumn.implicitWidth + sideMargin * 2
            implicitHeight: contentColumn.implicitHeight + Kirigami.Units.largeSpacing + sideMargin

            ColumnLayout {
                id: contentColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.leftMargin: contentRoot.sideMargin
                anchors.rightMargin: contentRoot.sideMargin
                anchors.topMargin: Kirigami.Units.largeSpacing
                anchors.bottomMargin: contentRoot.sideMargin
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    opacity: 0.75
                    visible: root.selectedKey === ""
                    text: "Every Kasa device on this network. Open one to change power, brightness, or color."
                }

                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    visible: root.lastError !== ""
                    wrapMode: Text.Wrap
                    color: Kirigami.Theme.negativeTextColor
                    text: root.lastError
                }

                PlasmaExtras.Heading {
                    Layout.fillWidth: true
                    level: 4
                    visible: root.selectedKey === ""
                    text: "Devices"
                }

                Flickable {
                    id: listFlick
                    visible: root.selectedKey === ""
                    Layout.fillWidth: true
                    implicitHeight: listColumn.implicitHeight
                    Layout.preferredHeight: Math.min(implicitHeight, Kirigami.Units.gridUnit * 18)
                    Layout.maximumHeight: Kirigami.Units.gridUnit * 18
                    contentWidth: width
                    contentHeight: listColumn.implicitHeight
                    clip: true
                    flickableDirection: Flickable.VerticalFlick

                    ColumnLayout {
                        id: listColumn
                        width: listFlick.width
                        spacing: 0

                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            visible: root.scanning && root.devices.length === 0
                            text: "Searching…"
                        }

                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            visible: !root.scanning && root.devices.length === 0
                            wrapMode: Text.Wrap
                            opacity: 0.75
                            text: "No Kasa devices answered."
                        }

                        Repeater {
                            model: root.devices
                            delegate: ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Kirigami.Separator {
                                    Layout.fillWidth: true
                                    visible: index > 0
                                }

                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: deviceRow.implicitHeight + Kirigami.Units.smallSpacing * 2

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 3
                                        color: deviceMouse.containsMouse ? Kirigami.Theme.highlightColor : "transparent"
                                        opacity: deviceMouse.containsMouse ? 0.15 : 0
                                    }

                                    RowLayout {
                                        id: deviceRow
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        spacing: Kirigami.Units.smallSpacing

                                        Kirigami.Icon {
                                            source: modelData.kind === "bulb" ? Qt.resolvedUrl("../icons/bulb.svg") : "preferences-system-power-management"
                                            isMask: true
                                            color: root.statusColor(modelData)
                                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                            Layout.preferredHeight: Kirigami.Units.iconSizes.small
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 0

                                            PlasmaComponents.Label {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                text: root.deviceTitle(modelData)
                                            }

                                            PlasmaComponents.Label {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                                color: root.statusColor(modelData)
                                                opacity: modelData.on === true || modelData.auth_required || modelData.error ? 1 : 0.75
                                                text: root.deviceSummary(modelData)
                                            }
                                        }

                                        Kirigami.Icon {
                                            source: "go-next"
                                            opacity: 0.5
                                            Layout.preferredWidth: Kirigami.Units.iconSizes.small
                                            Layout.preferredHeight: Kirigami.Units.iconSizes.small
                                        }
                                    }

                                    MouseArea {
                                        id: deviceMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: root.selectedKey = modelData.key
                                    }
                                }
                            }
                        }
                    }
                }

                ColumnLayout {
                    visible: root.selectedKey !== "" && root.selected
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    PlasmaComponents.Label {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        opacity: 0.75
                        text: root.selected ? (root.selected.model + " · " + root.selected.host) : ""
                    }

                    PlasmaComponents.Label {
                        Layout.fillWidth: true
                        visible: root.selected && root.selected.mac
                        elide: Text.ElideRight
                        opacity: 0.75
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        text: (root.selected && root.selected.mac) ? root.selected.mac : ""
                    }

                    PlasmaComponents.Label {
                        Layout.fillWidth: true
                        visible: root.selected && root.selected.error !== ""
                        wrapMode: Text.Wrap
                        color: Kirigami.Theme.negativeTextColor
                        text: root.selected ? root.selected.error : ""
                    }

                    ColumnLayout {
                        visible: root.selected && root.selected.auth_required === true
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: "This device needs the TP-Link account that owns it. The sign-in is saved on this computer."
                        }

                        PlasmaComponents.TextField {
                            id: userField
                            Layout.fillWidth: true
                            placeholderText: "TP-Link email"
                        }

                        PlasmaComponents.TextField {
                            id: passwordField
                            Layout.fillWidth: true
                            placeholderText: "TP-Link password"
                            echoMode: TextInput.Password
                        }

                        PlasmaComponents.Button {
                            text: "Save sign-in"
                            enabled: !root.busy && userField.text !== "" && passwordField.text !== ""
                            onClicked: root.saveAuth()
                        }
                    }

                    Kirigami.Separator {
                        Layout.fillWidth: true
                        visible: root.hasControl("state") || (root.selected && root.selected.children && root.selected.children.length > 0)
                    }

                    RowLayout {
                        visible: root.hasControl("state")
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        PlasmaComponents.Label {
                            Layout.fillWidth: true
                            text: "Power"
                        }

                        PlasmaComponents.Switch {
                            checked: root.selected !== null && root.selected.on === true
                            enabled: !root.busy
                            onClicked: root.setFeature("state", checked ? 1 : 0)
                        }
                    }

                    Repeater {
                        model: (root.selected && root.selected.children) ? root.selected.children : []
                        delegate: RowLayout {
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing

                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: modelData.alias
                            }

                            PlasmaComponents.Switch {
                                checked: modelData.on === true
                                enabled: !root.busy
                                onClicked: root.setChild(modelData.id, checked)
                            }
                        }
                    }

                    Kirigami.Separator {
                        Layout.fillWidth: true
                        visible: root.hasControl("brightness") || root.hasControl("color_temp") || root.hasControl("hue")
                    }

                    ColumnLayout {
                        visible: root.hasControl("brightness")
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        RowLayout {
                            Layout.fillWidth: true

                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                text: "Brightness"
                            }

                            PlasmaComponents.Label {
                                opacity: 0.75
                                text: Math.round(brightSlider.value) + "%"
                            }
                        }

                        PlasmaComponents.Slider {
                            id: brightSlider
                            Layout.fillWidth: true
                            from: 1
                            to: 100
                            value: (root.selected && typeof root.selected.brightness === "number") ? root.selected.brightness : 1
                            enabled: !root.busy
                            onPressedChanged: {
                                root.dragging = pressed;
                                if (!pressed)
                                    root.flushPending();
                            }
                            onMoved: {
                                var val = Math.round(value);
                                if (root.selected)
                                    root.patchDevice(root.selected.key, {brightness: val});
                                root.sendDebounced("brightness", val);
                            }
                        }
                    }

                    ColumnLayout {
                        visible: root.hasControl("color_temp")
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        RowLayout {
                            Layout.fillWidth: true

                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                text: "Color temperature"
                            }

                            PlasmaComponents.Label {
                                opacity: 0.75
                                text: Math.round(tempSlider.value) + "K"
                            }
                        }

                        PlasmaComponents.Slider {
                            id: tempSlider
                            Layout.fillWidth: true
                            from: (root.selected && root.selected.color_temp_min) ? root.selected.color_temp_min : 2700
                            to: (root.selected && root.selected.color_temp_max) ? root.selected.color_temp_max : 6500
                            value: (root.selected && typeof root.selected.color_temp === "number" && root.selected.color_temp > 0) ? root.selected.color_temp : 2700
                            enabled: !root.busy
                            onPressedChanged: {
                                root.dragging = pressed;
                                if (!pressed)
                                    root.flushPending();
                            }
                            onMoved: {
                                var val = Math.round(value);
                                if (root.selected)
                                    root.patchDevice(root.selected.key, {color_temp: val});
                                root.sendDebounced("color_temp", val);
                            }
                        }
                    }

                    ColumnLayout {
                        visible: root.hasControl("hue")
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        RowLayout {
                            Layout.fillWidth: true

                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                text: "Hue"
                            }

                            PlasmaComponents.Label {
                                opacity: 0.75
                                text: Math.round(hueSlider.value) + "°"
                            }
                        }

                        PlasmaComponents.Slider {
                            id: hueSlider
                            Layout.fillWidth: true
                            from: 0
                            to: 360
                            value: (root.selected && typeof root.selected.hue === "number") ? root.selected.hue : 0
                            enabled: !root.busy
                            onPressedChanged: {
                                root.dragging = pressed;
                                if (!pressed)
                                    root.flushPending();
                            }
                            onMoved: {
                                var hue = Math.round(value);
                                var sat = Math.round(satSlider.value);
                                if (root.selected)
                                    root.patchDevice(root.selected.key, {hue: hue});
                                root.sendDebouncedHsv(hue, sat);
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true

                            PlasmaComponents.Label {
                                Layout.fillWidth: true
                                text: "Saturation"
                            }

                            PlasmaComponents.Label {
                                opacity: 0.75
                                text: Math.round(satSlider.value) + "%"
                            }
                        }

                        PlasmaComponents.Slider {
                            id: satSlider
                            Layout.fillWidth: true
                            from: 0
                            to: 100
                            value: (root.selected && typeof root.selected.saturation === "number") ? root.selected.saturation : 0
                            enabled: !root.busy
                            onPressedChanged: {
                                root.dragging = pressed;
                                if (!pressed)
                                    root.flushPending();
                            }
                            onMoved: {
                                var hue = Math.round(hueSlider.value);
                                var sat = Math.round(value);
                                if (root.selected)
                                    root.patchDevice(root.selected.key, {saturation: sat});
                                root.sendDebouncedHsv(hue, sat);
                            }
                        }
                    }
                }
            }
        }
    }
}
EOF

echo "==> 8. Rebuilding system service cache..."
if command -v kbuildsycoca6 &> /dev/null; then
    kbuildsycoca6 --noincremental
fi

echo "==> 9. Restarting Plasma shell so the widget reloads..."
# setsid so the new shell survives the installer exiting.
if command -v kquitapp6 &> /dev/null; then
    kquitapp6 plasmashell || true
    sleep 1
    setsid plasmashell --replace >/dev/null 2>&1 < /dev/null &
else
    killall plasmashell 2>/dev/null || true
    setsid plasmashell --replace >/dev/null 2>&1 < /dev/null &
fi

echo "Done. The Kasa widget lists every device found by a UDP scan, then opens one device to change power, brightness, or color."
echo "KLAP devices need a TP-Link sign-in, saved to ~/.config/kasa/auth.json."
echo "Test helper: $HELPER scan"
echo "Preview: plasmoidviewer -a $PLASMOID_DIR"
