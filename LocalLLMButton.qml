import QtQuick
import Quickshell
import "."

// Local LLM's bar widget, drawn by the plugin's own walled process over the slot
// the bar keeps for it (boxed: plugin.json "widget" + "slot"). A click calls the
// main file's toggle() through the bar (aequalyn-watchdog plugin-call does the
// same for a keybind); highlighted while the chat window is open.
Rectangle {
    required property var bar
    property color ink: "transparent"
    id: llmButton
    objectName: "aequalyn-localllm-button"
    Accessible.role: Accessible.Button
    Accessible.name: "Local LLM"

    readonly property var svc: LocalLLMH.svc
    readonly property bool active: !!svc && !!svc.panel && svc.panel.visible === true

    width: bar.vertical ? 24 : 26
    height: bar.vertical ? 26 : 24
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
        onClicked: llmButton.bar.call("toggle")
    }
}
