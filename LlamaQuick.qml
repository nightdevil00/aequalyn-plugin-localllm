// Local models' quick panel: what is loaded now first, then the models in
// ~/Models to load (click, or arrows + Enter), then chat/unload. Loading a
// model wires it into OpenCode (see LocalLlamaService), so the next plain
// `opencode` run starts on it.
import QtQuick
import QtQuick.Layouts
import Quickshell
import "root:/plugins/bar/quick"
import "root:/i18n"

QuickPopup {
    id: q
    required property var bar
    readonly property var svc: LocalLlamaService
    property int sel: 0

    glyph: "\u{F0EE0}"
    title: "Local models"
    sub: svc.busy ? svc.busyLabel
        : svc.running ? Tr.t("%1 · %2", [svc.shortName(svc.loadedAlias), svc.healthy ? Tr.maybe("ready") : Tr.maybe("starting…")])
        : Tr.maybe("No model loaded")
    panelWidth: 420

    actions: [
        QuickRound {
            small: true; glyph: "\u{F011}"; tip: Tr.maybe("Unload the model")
            enabled: q.svc.running && !q.svc.busy
            onClicked: q.svc.unload()
        },
        QuickRound {
            small: true; glyph: "\u{F120}"; tip: Tr.maybe("Chat in OpenCode")
            accent: q.svc.running
            enabled: q.svc.running && !q.svc.busy
            onClicked: { q.svc.chat(); q.dismissed(); }
        }
    ]

    onOpenChanged: {
        if (!open) return
        let i = q.svc.models.findIndex(m => m.id === q.svc.loadedAlias)
        q.sel = i >= 0 ? i : 0
    }

    function activate(index) {
        const m = q.svc.models[index]
        if (!m || q.svc.busy) return
        if (q.svc.loadedAlias === m.id) q.svc.unload()
        else q.svc.load(m.name)
    }

    QuickCard {
        Text {
            Layout.fillWidth: true
            text: q.svc.running ? q.svc.shortName(q.svc.loadedAlias) : Tr.maybe("No model loaded")
            color: Quick.theme.textPrimary
            font.family: Quick.sans
            font.pixelSize: 13
            font.bold: true
            elide: Text.ElideRight
        }
        Text {
            Layout.fillWidth: true
            visible: q.svc.running
            text: Tr.t("127.0.0.1:%1 · OpenCode default: %2", [q.svc.port, q.svc.wired !== "" ? q.svc.wired : Tr.maybe("not set")])
            color: Quick.theme.textMuted
            font.family: Quick.sans
            font.pixelSize: 11
            elide: Text.ElideRight
        }
        Text {
            Layout.fillWidth: true
            visible: !q.svc.running && !q.svc.busy
            text: Tr.maybe("Pick a model below to load it.")
            color: Quick.theme.textMuted
            font.family: Quick.sans
            font.pixelSize: 11
        }
    }

    QuickTile {
        glyph: "\u{F0C1}"
        title: Tr.maybe("Wire into OpenCode")
        sub: q.svc.wireOnLoad ? Tr.maybe("After loading, the next opencode run starts on this model")
                              : Tr.maybe("Off — loading only starts the server")
        on: q.svc.wireOnLoad
        onToggled: q.svc.setWireOnLoad(!q.svc.wireOnLoad)
    }

    QuickWide {
        visible: q.svc.running
        glyph: "\u{F086}"
        accent: true
        label: q.svc.healthy ? Tr.maybe("Chat in OpenCode") : Tr.maybe("OpenCode (model starting…)")
        enabled: q.svc.running && !q.svc.busy
        onClicked: { q.svc.chat(); q.dismissed(); }
    }

    QuickLabel {
        visible: q.svc.notice !== ""
        text: q.svc.notice
    }
    QuickLabel { text: Tr.maybe("Load a model") }

    Flickable {
        id: list
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(300, Math.max(48, q.svc.models.length * 48))
        contentHeight: listCol.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        focus: true
        Keys.onEscapePressed: q.dismissed()
        Keys.onUpPressed: {
            q.sel = Math.max(0, q.sel - 1)
            list.contentY = Math.min(list.contentY, q.sel * 48)
        }
        Keys.onDownPressed: {
            q.sel = Math.min(q.svc.models.length - 1, q.sel + 1)
            if ((q.sel + 1) * 48 > list.contentY + list.height)
                list.contentY = Math.min(list.contentHeight - list.height, q.sel * 48)
        }
        Keys.onReturnPressed: q.activate(q.sel)
        Keys.onEnterPressed: q.activate(q.sel)

        Column {
            id: listCol
            width: list.width
            spacing: 6
            Repeater {
                model: q.svc.models
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool isLoaded: q.svc.loadedAlias === modelData.id
                    width: listCol.width
                    height: 42
                    radius: 9
                    color: isLoaded ? Quick.theme.bgSelected
                        : rowArea.containsMouse ? Quick.theme.bgHover : Quick.theme.bgSurface
                    border.width: index === q.sel ? 2 : 1
                    border.color: isLoaded || index === q.sel ? Quick.theme.accentPrimary : Quick.theme.bgBorder
                    opacity: q.svc.busy ? 0.55 : 1

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 9
                        Text {
                            text: Tr.maybe(modelData.mmproj ? "\u{F03E}" : "\u{F0EE0}")
                            color: isLoaded ? Quick.theme.accentPrimary : Quick.theme.textMuted
                            font.family: Quick.mono
                            font.pixelSize: 14
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Text {
                                Layout.fillWidth: true
                                text: q.svc.shortName(modelData.id)
                                color: Quick.theme.textPrimary
                                font.family: Quick.sans
                                font.pixelSize: 12
                                font.bold: isLoaded
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: Tr.t("%1 GB · %2%3%4", [modelData.size_gb, modelData.quant,
                                    modelData.mmproj ? Tr.maybe(" · vision") : "",
                                    modelData.fit ? "" : Tr.maybe(" · too big for RAM right now")])
                                color: isLoaded ? Quick.theme.accentPrimary : Quick.theme.textMuted
                                font.family: Quick.sans
                                font.pixelSize: 10
                                elide: Text.ElideRight
                            }
                        }
                        Text {
                            visible: isLoaded
                            text: Tr.maybe(q.svc.healthy ? "●" : "◐")
                            color: Quick.theme.accentPrimary
                            font.pixelSize: 11
                        }
                    }
                    MouseArea {
                        id: rowArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        enabled: !q.svc.busy
                        onClicked: { q.sel = index; q.activate(index); }
                        onEntered: q.sel = index
                    }
                }
            }
        }
    }

    QuickWide {
        glyph: "\u{F011}"
        label: q.svc.running ? Tr.maybe("Unload model") : Tr.maybe("Load the default model")
        enabled: !q.svc.busy && (q.svc.running || q.svc.models.length > 0)
        onClicked: q.svc.running ? q.svc.unload() : q.svc.loadDefault()
    }
}
