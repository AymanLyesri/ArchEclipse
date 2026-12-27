import QtQuick
import QtQuick.Controls
import Quickshell.Services.UPower
import qs.theme

// Battery icon + % (hidden with no battery); click opens a popover showing
// UPower remaining/charging time and auto-closes 2s after hover leaves.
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
    readonly property bool isProtected:
        (root.batState === UPowerDeviceState.Charging && root.timeToFull <= 0) ||
        (root.batState === UPowerDeviceState.FullyCharged && root.pct < 0.99) ||
        root.batState === UPowerDeviceState.PendingCharge
    readonly property bool popHovered: hover.hovered || popHover.hovered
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

    // UPower reports timeToFull == 0 while plugged in at a firmware charge cap.
    readonly property string timeSummary: {
        if (root.batState === UPowerDeviceState.Discharging) {
            const t = root.formatDuration(root.timeToEmpty);
            return t ? (t + " remaining") : "Discharging";
        }
        if (root.batState === UPowerDeviceState.Charging) {
            const t = root.formatDuration(root.timeToFull);
            if (t)
                return t + " until full";
            return root.pct < 0.99 ? "Protected (charging paused)" : "Fully charged (protected)";
        }
        if (root.batState === UPowerDeviceState.FullyCharged)
            return root.pct < 0.99 ? "Fully charged (protected)" : "Fully charged";
        if (root.batState === UPowerDeviceState.PendingCharge)
            return "Plugged in (protected)";
        if (root.batState === UPowerDeviceState.PendingDischarge)
            return "Discharging";
        return "Battery status unavailable";
    }

    onPopHoveredChanged: {
        if (root.popHovered)
            closeTimer.stop();
        else if (batteryPop.visible)
            closeTimer.restart();
    }

    Timer {
        id: closeTimer
        interval: 2000
        repeat: false
        onTriggered: batteryPop.close()
    }

    HoverHandler {
        id: hover
    }

    Popup {
        id: batteryPop
        x: 0
        y: parent.height + 6
        width: Math.max(176, summaryText.implicitWidth + Theme.pad * 2)
        padding: Theme.pad
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        onClosed: closeTimer.stop()
        background: Rectangle {
            color: Theme.surface
            radius: Theme.radius
        }

        contentItem: Item {
            implicitWidth: summaryText.implicitWidth
            implicitHeight: summaryText.implicitHeight

            HoverHandler {
                id: popHover
            }

            Text {
                id: summaryText
                text: root.timeSummary
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSizeSmall
            }
        }
    }

    MouseArea {
        id: toggle
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (batteryPop.visible) {
                batteryPop.close();
            } else {
                batteryPop.open();
                if (!root.popHovered)
                    closeTimer.restart();
            }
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
                if (root.isProtected)
                    return Icons.batteryProtected;
                if (root.batState === UPowerDeviceState.Charging)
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
