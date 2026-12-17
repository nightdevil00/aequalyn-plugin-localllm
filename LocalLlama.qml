// Local LLM models plugin entry: loads the shared service (model list,
// llama-server state, load/unload/wire actions) for the bar widget, its
// quick panel and the control-center page. Its window is the bar widget's
// quick panel; commands: qs ipc call localllm load|unload|chat|refresh.
import QtQuick
import Quickshell

Scope {
    // bound to the shell's palette by PluginManager, like every plugin entry
    property var theme

    Component.onCompleted: LocalLlamaHost.svc = LocalLlamaService
    Component.onDestruction: LocalLlamaHost.svc = null
}
