import QtQuick

// Store preview: inert. About 360x220, fed the shell's theme, no windows,
// processes, sockets, files or state — a still of the plugin's own look.
Item {
    id: preview
    property var theme: null
    width: 360
    height: 220
    implicitWidth: 360
    implicitHeight: 220

    readonly property color bg:      theme ? theme.bgBase        : "#141414"
    readonly property color surface: theme ? theme.bgSurface     : "#1e1e1e"
    readonly property color hover:   theme ? theme.bgHover       : "#2a2a2a"
    readonly property color border:  theme ? theme.bgBorder      : "#333333"
    readonly property color text:    theme ? theme.textPrimary   : "#e0e0e0"
    readonly property color muted:   theme ? theme.textMuted     : "#8a8a8a"
    readonly property color accent:  theme ? theme.accentPrimary : "#7aa2f7"
    readonly property color green:   theme && theme.accentGreen ? theme.accentGreen : "#9ece6a"

    Rectangle {
        anchors.fill: parent
        color: preview.bg
        radius: 6
        border.color: preview.border
        border.width: 1

        // title bar
        Rectangle {
            id: title
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 30
            color: preview.surface
            Rectangle { anchors.left: parent.left; anchors.leftMargin: 9; anchors.verticalCenter: parent.verticalCenter
                        width: 12; height: 12; radius: 3; color: preview.accent }
            Text { anchors.left: parent.left; anchors.leftMargin: 28; anchors.verticalCenter: parent.verticalCenter
                   text: "Local LLM"; color: preview.text; font.pixelSize: 11; font.bold: true }
            Rectangle { anchors.right: parent.right; anchors.rightMargin: 9; anchors.verticalCenter: parent.verticalCenter
                        width: 46; height: 14; radius: 7; color: preview.hover
                        Text { anchors.centerIn: parent; text: "ready"; color: preview.green; font.pixelSize: 8 } }
        }

        // icon rail
        Rectangle {
            id: rail
            anchors.top: title.bottom
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            width: 44
            color: preview.surface
            Column {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 12
                spacing: 9
                Repeater {
                    model: 4
                    Rectangle { width: 24; height: 24; radius: 6
                                color: index === 0 ? preview.hover : "transparent"
                                border.color: index === 0 ? preview.accent : preview.border
                                border.width: index === 0 ? 2 : 1
                                Text { anchors.centerIn: parent; text: ["\uF06A9", "\uF07B8", "\uF02FD", "\uF05A0"][index]
                                       color: index === 0 ? preview.accent : preview.muted; font.pixelSize: 11 } }
                }
            }
        }

        // chat area
        Column {
            anchors.left: rail.right
            anchors.right: parent.right
            anchors.top: title.bottom
            anchors.bottom: composer.top
            anchors.margins: 10
            spacing: 7
            Rectangle { width: Math.min(210, parent.width - 20); height: 34; radius: 6; color: preview.hover
                        Text { anchors.centerIn: parent; text: "What is on this machine?"; color: preview.text; font.pixelSize: 9 } }
            Rectangle { width: Math.min(250, parent.width - 20); height: 60; radius: 6; color: preview.surface
                        border.color: preview.border; border.width: 1
                        Column { anchors.fill: parent; anchors.margins: 7; spacing: 4
                                 Rectangle { width: 52; height: 8; radius: 2; color: preview.accent }
                                 Rectangle { width: parent.width - 8; height: 5; radius: 2; color: preview.muted }
                                 Rectangle { width: parent.width - 22; height: 5; radius: 2; color: preview.muted }
                                 Rectangle { width: parent.width - 4; height: 5; radius: 2; color: preview.muted } } }
        }

        // composer
        Rectangle {
            id: composer
            anchors.left: rail.right
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 10
            height: 26
            radius: 6
            color: preview.surface
            border.color: preview.border
            border.width: 1
            Text { anchors.left: parent.left; anchors.leftMargin: 9; anchors.verticalCenter: parent.verticalCenter
                   text: "Ask the local model…"; color: preview.muted; font.pixelSize: 9 }
            Rectangle { anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter
                        width: 28; height: 16; radius: 4; color: preview.accent
                        Text { anchors.centerIn: parent; text: "send"; color: preview.bg; font.pixelSize: 8 } }
        }
    }
}
