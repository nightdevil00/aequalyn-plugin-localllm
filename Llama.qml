import QtQuick
import Quickshell
import QtQuick.Controls
import "root:/i18n"

// Local LLM models: a click opens its quick panel (load a model from
// ~/Models, unload it, or chat with it in OpenCode). Hidden while there is
// nothing to load, and not on the bar while its plugin is off.

Rectangle {
  // the bar this widget sits in: theme, font, shared state and actions (Bar.qml)
  required property var bar
  // the colour the bar gives it (Bar page: the widgets' colours), transparent for its own
  property color ink: "transparent"
  id: llamaButton
  objectName: "aequalyn-llama-button"
  Accessible.role: Accessible.Button
  Accessible.name: LocalLlamaService.busy ? LocalLlamaService.busyLabel
      : LocalLlamaService.running ? Tr.t("Local model loaded: %1", [LocalLlamaService.shortName(LocalLlamaService.loadedAlias)])
      : "Local models: nothing loaded"
  readonly property bool wanted: LocalLlamaService.ready && LocalLlamaService.models.length > 0
  height: 24
  width: bar.vertical ? bar.chipAcross : llamaContent.width + 12
  radius: 12
  color: llamaHover.containsMouse || quick.visible ? bar.theme.bgSelected : bar.chipColor
  Grid {
    id: llamaContent
    anchors.centerIn: parent
    columns: bar.vertical ? 1 : 99
    columnSpacing: 6
    rowSpacing: 1
    horizontalItemAlignment: Grid.AlignHCenter
    verticalItemAlignment: Grid.AlignVCenter
    Text {
      text: Tr.maybe("\u{F0EE0}")
      color: LocalLlamaService.busy ? bar.inked(ink, bar.theme.accentOrange)
          : LocalLlamaService.running ? bar.inked(ink, bar.theme.accentPrimary) : bar.theme.textMuted
      font.pixelSize: 14
      font.family: bar.iconFont
    }
    Text {
      visible: !bar.vertical
      readonly property string full: LocalLlamaService.busy ? Tr.maybe("Loading…")
          : LocalLlamaService.running ? LocalLlamaService.shortName(LocalLlamaService.loadedAlias)
          : Tr.maybe("LLM")
      color: LocalLlamaService.running ? bar.theme.textPrimary : bar.theme.textMuted
      font.pixelSize: 11
      font.family: bar.font
      text: full
      horizontalAlignment: Text.AlignHCenter
    }
  }
  MouseArea {
    id: llamaHover
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
    onClicked: (mouse) => {
      const role = llamaButton.bar.clickRole("localllm", mouse.button);
      if (role === "quick" || role === "main") llamaButton.toggleQuick();
      else if (role === "right") LocalLlamaService.running ? LocalLlamaService.unload() : LocalLlamaService.loadDefault();
      else if (role === "middle" && LocalLlamaService.running && !LocalLlamaService.busy) LocalLlamaService.chat();
    }
  }

  // its quick panel (LlamaQuick.qml), on the click you chose (Bar page)
  function toggleQuick() {
    const w = llamaButton.QsWindow.window;
    llamaButton.bar.toggleWidgetPopup("localllm", w ? w.screen : null);
  }
  LlamaQuick {
    id: quick
    bar: llamaButton.bar
    anchorItem: llamaButton
    open: llamaButton.bar.widgetPopup === "localllm" && !!llamaButton.QsWindow.window
          && llamaButton.QsWindow.window.screen === llamaButton.bar.popupScreen
    onDismissed: llamaButton.bar.widgetPopup = ""
  }
}
