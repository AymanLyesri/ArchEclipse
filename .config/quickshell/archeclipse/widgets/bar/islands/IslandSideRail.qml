import QtQuick
import qs.theme
import qs.widgets.shared

// Shared rail of full-bleed icon cells for the left island tabs (toggle highlight, Donations
// nudge, tooltips).
Rectangle {
    id: root
    property var model: []
    property int currentIndex: 0
    property string highlightedName: ""
    signal selected(int index)
    color: "transparent"
    implicitHeight: railColumn.implicitHeight
    height: railColumn.implicitHeight

    Column {
        id: railColumn
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        // Half-step gutter: the cells are the rhythm, the rail should not add its own beat.
        spacing: Theme.spaceXs

        Repeater {
            model: root.model
            // Cell thickness is AppButton's own token value (vPadding/minHeight), not a literal;
            // the rail owns the full-bleed width so proportional glyphs cannot make cells ragged.
            delegate: Item {
                required property var modelData
                // NOTE: `index` must be declared: with required properties
                // present, Qt6 withholds undeclared delegate context props.
                required property int index
                width: railColumn.width
                height: cell.implicitHeight
                AppButton {
                    id: cell
                    anchors.fill: parent
                    icon: modelData.icon !== undefined ? modelData.icon : ""
                    cornerRadius: Theme.radius
                    pixelSize: Theme.fontSizeLarge
                    toggle: true
                    checked: index === root.currentIndex
                    outlined: modelData.name === root.highlightedName
                    outlineColor: Theme.accent
                    // Donations gets a red plate so it reads apart from the rest of the rail;
                    // selection keeps the shared active plate and accent border.
                    idleBg: modelData.name === "Donations" ? Theme.dangerSurface : "transparent"
                    idleFg: modelData.name === "Donations" ? Theme.criticalFg : Theme.fg
                    activeBg: modelData.name === "Donations" ? Theme.dangerSurface : Theme.surfaceRaised
                    activeFg: modelData.name === "Donations" ? Theme.criticalFg : Theme.accent
                    borderColor: modelData.name === "Donations" ? Theme.danger : Theme.accent
                    tooltipText: modelData.name === "Donations" ? "Click to open Donations\n<b>＼(o￣∇￣)／</b> — Support the project" : "Click to open " + (modelData.label !== undefined ? modelData.label : modelData.name)
                    onClicked: root.selected(index)
                }
            }
        }
    }
}
