pragma Singleton
import Quickshell

// The one link between the shell (and the bar widget) and this plugin.
// Entry sets svc on completion and clears it on destruction; consumers
// must check for null because the plugin may be disabled.
Singleton {
    property var svc: null
}
