// Net.qml -- the plugin's only network channel: our own loopback HTTP helper,
// started as a Process, never an in-QML HTTP client. Every request goes through
// bin/llm-http, which refuses anything that is not http://127.0.0.1 (etc).
import QtQuick
import Quickshell.Io

Item {
    id: net

    readonly property string helper:
        Qt.resolvedUrl("bin/llm-http").toString().replace("file://", "")

    // argv: [method, target, body-json-or-empty, timeout-seconds]
    // h: { onStatus(code), onData(chunk), onDone(exitCode, stderr) }
    // returns { abort() } so callers can cancel a stream exactly as before.
    function stream(argv, h) {
        var p = Qt.createQmlObject('import Quickshell.Io; Process { }', net)
        var col = Qt.createQmlObject('import Quickshell.Io; StdioCollector { waitForEnd: false }', p)
        var err = Qt.createQmlObject('import Quickshell.Io; StdioCollector { }', p)
        var started = false, pending = ""

        var seen = 0
        col.dataChanged.connect(function () {
            var all = String(col.text)
            pending += all.slice(seen)
            seen = all.length
            if (!started) {
                var nl = pending.indexOf("\n")
                if (nl < 0) return
                var head = pending.slice(0, nl)
                pending = pending.slice(nl + 1)
                if (head.indexOf("STATUS ") === 0 && h.onStatus)
                    h.onStatus(parseInt(head.slice(7), 10) || 0)
                started = true
            }
            if (pending.length && h.onData) h.onData(pending)
            pending = ""
        })

        p.stdout = col
        p.stderr = err
        p.command = [helper].concat(argv)
        p.onExited.connect(function (code) {
            var e = String(err.text || "")
            try { if (h.onDone) h.onDone(code, e) } catch (x) { console.warn("Net cb:", x) }
            p.destroy()
        })
        p.running = true
        return { abort: function () { try { p.running = false } catch (x) {} } }
    }
}
