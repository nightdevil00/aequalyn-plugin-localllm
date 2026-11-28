// ContextReader.qml -- REAL, read-only file/folder reading for context.
//
// Runs the shipped helper/read-context.sh (read-only; skips VCS/build dirs,
// binaries, sensitive files; bounded size) on a path the caller has ALREADY
// verified is allowed (Backend.isPathAllowed). Returns the emitted text.
// Nothing is written. Uses `sh <script>` so no exec bit is needed.
import QtQuick
import Quickshell.Io

Item {
    id: cr
    property int maxBytesPerFile: 16384
    property int maxFiles: 200
    property int timeoutSec: 20

    readonly property string helperPath:
        Qt.resolvedUrl("helper/read-context.sh").toString().replace("file://", "")

    // read one allowed path; cb(string)
    function readPath(path, cb) {
        var p = Qt.createQmlObject('import Quickshell.Io; Process { }', cr)
        var col = Qt.createQmlObject('import Quickshell.Io; StdioCollector { }', p)
        p.stdout = col
        p.command = ["timeout", String(cr.timeoutSec), "sh", cr.helperPath,
                     String(path), String(cr.maxBytesPerFile), String(cr.maxFiles)]
        p.onExited.connect(function (code) {
            var t = String(col.text || "")
            try { cb(t) } catch (e) { console.warn("ContextReader cb error:", e) }
            p.destroy()
        })
        p.running = true
    }

    // stat a path: cb({ sizeGB, isFolder, files }) best-effort
    function statPath(path, cb) {
        var p = Qt.createQmlObject('import Quickshell.Io; Process { }', cr)
        var col = Qt.createQmlObject('import Quickshell.Io; StdioCollector { }', p)
        p.stdout = col
        var script =
            'if [ -d "$1" ]; then echo type=folder; ' +
            'n=$(find "$1" -type f -not -path "*/.git/*" -not -path "*/node_modules/*" 2>/dev/null | wc -l); echo files=$n; echo size=-; ' +
            'elif [ -f "$1" ]; then echo type=file; s=$(stat -c%s "$1" 2>/dev/null || echo 0); echo size=$s; echo files=; fi'
        p.command = ["sh", "-c", script, "sh", String(path)]
        p.onExited.connect(function (code) {
            var out = String(col.text || ""), type = "file", size = null, files = null
            out.split("\n").forEach(function (line) {
                var eq = line.indexOf("="); if (eq < 0) return
                var k = line.slice(0, eq), v = line.slice(eq + 1).trim()
                if (k === "type") type = v
                else if (k === "size" && v !== "-") size = parseInt(v, 10) || 0
                else if (k === "files" && v !== "") files = parseInt(v, 10) || 0
            })
            var sizeGB = size != null ? Math.round(size / 1e9 * 100) / 100 : null
            var sizeH = size != null ? human(size) : (type === "folder" ? "—" : "unknown")
            try { cb({ type: type, sizeGB: sizeGB, size: sizeH, files: files }) } catch (e) {}
            p.destroy()
        })
        p.running = true
    }


    readonly property string writeScript:
        Qt.resolvedUrl("helper/write-file.sh").toString().replace("file://", "")

    // REAL write; caller MUST have verified editing + allowed + not sensitive.
    // content passed as single argv (no shell injection). backs up to .localllm-bak.
    function writeFile(path, content, cb) {
        var p = Qt.createQmlObject('import Quickshell.Io; Process { }', cr)
        var col = Qt.createQmlObject('import Quickshell.Io; StdioCollector { }', p)
        p.stdout = col
        p.command = ["sh", cr.writeScript, String(path), String(content)]
        p.onExited.connect(function (code) {
            try { cb(code === 0, String(col.text || "")) } catch (e) { cb(false, "") }
            p.destroy()
        })
        p.running = true
    }

    // run an arbitrary read-only command (for service detection); cb(text, code)
    function run(argv, cb, timeoutSec) {
        var p = Qt.createQmlObject('import Quickshell.Io; Process { }', cr)
        var col = Qt.createQmlObject('import Quickshell.Io; StdioCollector { }', p)
        var err = Qt.createQmlObject('import Quickshell.Io; StdioCollector { }', p)
        p.stdout = col; p.stderr = err
        p.command = (timeoutSec ? ["timeout", String(timeoutSec)].concat(argv) : argv)
        p.onExited.connect(function (code) {
            var out = String(col.text || ""), e = String(err.text || "")
            if (code !== 0 && out === "" && e !== "") out = e
            try { cb(out, code) } catch (x) { console.warn("ContextReader.run cb:", x) }
            p.destroy()
        })
        p.running = true
    }

    function human(bytes) {
        if (bytes < 1024) return bytes + " B"
        if (bytes < 1048576) return Math.round(bytes / 1024) + " KB"
        if (bytes < 1073741824) return Math.round(bytes / 1048576 * 10) / 10 + " MB"
        return Math.round(bytes / 1073741824 * 100) / 100 + " GB"
    }
}
