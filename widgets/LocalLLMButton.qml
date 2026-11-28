import QtQuick
import Quickshell
import localllm 1.0

// Local LLM: a click toggles the real app window (FloatingWindow, like aequalynfm),
// not a layer over your apps. Highlighted while the window is open. Hidden when
// the `localllm` plugin is off (Widgets.js `plugins`).
Rectangle {
    required property var bar
    property color ink: "transparent"
    id: llmButton
    objectName: "aequalyn-localllm-button"
    Accessible.role: Accessible.Button
    Accessible.name: "Local LLM"

    readonly property var svc: LocalLLMH.svc
    readonly property bool active: !!svc && !!svc.panel && svc.panel.visible === true

    height: 24
    width: 26
    radius: 12
    color: hover.containsMouse || active ? bar.theme.bgSelected : bar.chipColor

    Text {
        anchors.centerIn: parent
        text: "\u{F06A9}"            // nf-md-robot
        color: active ? bar.inked(ink, bar.theme.accentPrimary) : bar.theme.textMuted
        font.pixelSize: 14
        font.family: bar.iconFont
    }
    MouseArea {
        id: hover
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { if (llmButton.svc && llmButton.svc.toggle) llmButton.svc.toggle() }
    }
}
