pragma Singleton

import QtQuick
import Quickshell

// The link to the running plugin (see PLUGINS.md): the service singleton
// while the plugin is on, null while it is off.
Singleton {
    property var svc: null
}
