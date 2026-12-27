import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.theme

// Battery icon + % (hidden with no battery); click opens a popover showing
// UPower remaining/charging time and the power-profilesctl selector.
Rectangle {
    id: root
    width: visible ? content.width + Theme.barCellPad * 2 : 0
    height: Theme.barCellHeight
    radius: Theme.radius
    color: hover.hovered || batteryPop.visible ? Theme.surfaceHover : "transparent"

    readonly property real pct: UPower.displayDevice?.percentage ?? 1
    readonly property bool present: UPower.displayDevice?.isLaptopBattery ?? false
    readonly property int batState: UPower.displayDevice?.state ?? UPowerDeviceState.Unknown
    readonly property int timeToEmpty: Math.round(UPower.displayDevice?.timeToEmpty ?? 0)
    readonly property int timeToFull: Math.round(UPower.displayDevice?.timeToFull ?? 0)
    visible: present

    function formatDuration(secs) {
        if (!secs || secs <= 0)
            return "";
        const totalMin = Math.round(secs / 60);
        if (totalMin < 1)
            return "< 1m";
        const h = Math.floor(totalMin / 60);
        const m = totalMin % 60;
        if (h > 0 && m > 0)
            return h + "h " + m + "m";
        if (h > 0)
            return h + "h";
        return m + "m";
    }

    readonly property string timeSummary: {
        if (root.batState === UPowerDeviceState.Discharging) {
            const t = root.formatDuration(root.timeToEmpty);
            return t ? (t + " remaining") : "Discharging";
        }
        if (root.batState === UPowerDeviceState.Charging) {
            const t = root.formatDuration(root.timeToFull);
            return t ? (t + " until full") : "Charging";
        }
        if (root.batState === UPowerDeviceState.FullyCharged)
            return "Fully charged";
        if (root.batState === UPowerDeviceState.PendingCharge)
            return "Plugged in";
        if (root.batState === UPowerDeviceState.PendingDischarge)
            return "Discharging";
        return "Battery status unavailable";
    }

    // ---- power profiles (port of AstalPowerProfiles: profiles list + active) ----
    property var profiles: []                 // ["performance", "balanced", ...]
    property string activeProfile: ""
    property bool profilesLoaded: false

    function refreshProfiles() {
        profilesProc.startedOnce = true;
        profilesProc.running = true;
        activeProc.running = true;
    }

    function setProfile(profile) {
        setProc.command = ["powerprofilesctl", "set", profile];
        setProc.running = true;
        batteryPop.close();
    }

    // parse "powerprofilesctl list" output: "* balanced:" (active) / "  performance:"
    Process {
        id: profilesProc
        property bool startedOnce: false
        command: ["bash", "-c", "powerprofilesctl list 2>/dev/null || true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = profilesProc.stdout.text.split("\n");
                const profs = [];
                for (const line of raw) {
                    const m = line.match(/^\*?\s*(.+):\s*$/);
                    if (m)
                        profs.push(m[1].trim());
                }
                root.profiles = profs;
                root.profilesLoaded = true;
            }
        }
        onExited: {
            if (!profilesProc.startedOnce)
                profilesProc.running = false;
        }
    }
    Process {
        id: activeProc
        command: ["bash", "-c", "powerprofilesctl get 2>/dev/null || true"]
        running: false
        stdout: StdioCollector {
            onStreamFinished: root.activeProfile = activeProc.stdout.text.trim()
        }
    }
    Process {
        id: setProc
        command: []
        stdout: StdioCollector {}
        onExited: refreshProfiles()
    }

    HoverHandler {
        id: hover
    }

    // Popover shows UPower remaining/charging time plus power-profilesctl selector.
    Popup {
        id: batteryPop
        x: 0
        y: parent.height + 6
        width: 210
        padding: Theme.pad
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle {
            color: Theme.surface
            radius: Theme.radius
        }

        Column {
            spacing: Theme.spaceSm
            width: parent.width

            Text {
                width: parent.width
                text: root.timeSummary
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
                elide: Text.ElideRight
            }

            Rectangle {
                visible: root.profiles.length > 0
                width: parent.width
                height: 1
                color: Theme.surfaceRaised
            }

            Repeater {
                model: root.profiles
                delegate: Rectangle {
                    width: parent.width
                    height: 30
                    radius: Theme.radius
                    color: ma.containsMouse ? Theme.surfaceHover : "transparent"
                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: Theme.pad
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData + (modelData === root.activeProfile ? "  •" : "")
                        color: modelData === root.activeProfile ? Theme.accent : Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        font.bold: modelData === root.activeProfile
                    }
                    MouseArea {
                        id: ma
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.setProfile(modelData)
                    }
                }
            }
        }
    }

    MouseArea {
        id: toggle
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (!root.profilesLoaded)
                root.refreshProfiles();
            batteryPop.open();
        }
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: Theme.spacing
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: {
                const p = root.pct;
                const charging = UPower.displayDevice?.state === UPowerDeviceState.Charging;
                if (charging)
                    return Icons.batteryCharging;
                return p > 0.9 ? Icons.batteryFull : p > 0.7 ? Icons.batteryHigh : p > 0.5 ? Icons.batteryMedium : p > 0.25 ? Icons.batteryLow : Icons.batteryEmpty;
            }
            color: root.pct < 0.15 ? Theme.danger : Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSizeLarge
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: Math.floor(root.pct * 100) + "%"
            color: Theme.fg
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
            font.preferShaping: false
        }
    }
}
