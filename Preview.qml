// Store preview: what the plugin's panel looks like, drawn inertly with
// the shell's theme. No processes, no state, nothing loaded from disk.
import QtQuick
import QtQuick.Layouts

Item {
    property var theme
    width: 360
    height: 220

    readonly property color surf: (theme && theme.bgSurface) || "#24283b"
    readonly property color sel: (theme && theme.bgSelected) || "#283457"
    readonly property color bord: (theme && theme.bgBorder) || "#32364a"
    readonly property color acc: (theme && theme.accentPrimary) || "#7aa2f7"
    readonly property color tpri: (theme && theme.textPrimary) || "#c0caf5"
    readonly property color tmut: (theme && theme.textMuted) || "#565f89"

    Rectangle {
        anchors.fill: parent
        radius: 14
        color: surf
        border.width: 1
        border.color: bord

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Text {
                    text: "\u{F0EE0}"
                    color: acc
                    font.pixelSize: 20
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1
                    Text {
                        Layout.fillWidth: true
                        text: "Local models"
                        color: acc
                        font.pixelSize: 14
                        font.bold: true
                        elide: Text.ElideRight
                    }
                    Text {
                        Layout.fillWidth: true
                        text: "9B heretic · ready"
                        color: tmut
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 42
                radius: 9
                color: sel
                border.width: 1
                border.color: acc
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8
                    Text { text: "\u{F03E}"; color: acc; font.pixelSize: 14 }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text { Layout.fillWidth: true; text: "9B heretic Q5 K M"; color: tpri; font.pixelSize: 12; font.bold: true; elide: Text.ElideRight }
                        Text { Layout.fillWidth: true; text: "6.6 GB · Q5_K_M · vision"; color: acc; font.pixelSize: 10; elide: Text.ElideRight }
                    }
                    Text { text: "●"; color: acc; font.pixelSize: 11 }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 42
                radius: 9
                color: surf
                border.width: 1
                border.color: bord
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8
                    Text { text: "\u{F0EE0}"; color: tmut; font.pixelSize: 14 }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0
                        Text { Layout.fillWidth: true; text: "gpt-oss-20b Q4 K M"; color: tpri; font.pixelSize: 12; elide: Text.ElideRight }
                        Text { Layout.fillWidth: true; text: "11.6 GB · Q4_K_M"; color: tmut; font.pixelSize: 10; elide: Text.ElideRight }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 38
                radius: 9
                color: sel
                border.width: 1
                border.color: acc
                Text {
                    anchors.centerIn: parent
                    text: "Chat in OpenCode"
                    color: acc
                    font.pixelSize: 12
                    font.bold: true
                }
            }
        }
    }
}
