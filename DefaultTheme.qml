// Default/fallback theme palette for this module.
// Each shell module keeps its own DefaultTheme so it can run independently
// even if the shared ThemeSwitcher/theme is unavailable. When the shell is
// fully wired, modules receive `theme: ts.theme` from shell.qml
// (ThemeSwitcher), which overrides these defaults.
import QtQuick

QtObject {
  readonly property color bgBase: "#1a1b26"
  readonly property color bgSurface: "#24283b"
  readonly property color bgOverlay: "#88000000"
  readonly property color bgHover: "#1e2235"
  readonly property color bgSelected: "#283457"
  readonly property color bgBorder: "#32364a"

  readonly property color textPrimary: "#c0caf5"
  readonly property color textSecondary: "#a9b1d6"
  readonly property color textMuted: "#565f89"

  readonly property color accentPrimary: "#7aa2f7"
  readonly property color accentCyan: "#7dcfff"
  readonly property color accentGreen: "#9ece6a"
  readonly property color accentOrange: "#ff9e64"
  readonly property color accentRed: "#f7768e"
}
