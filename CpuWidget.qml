import QtQuick
import Quickshell
import Quickshell.Io

import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    property bool showLabel: pluginData.showLabel !== false
    property bool showLoadAvg: pluginData.showLoadAvg === true
    property bool loadInBar: pluginData.loadInBar === true
    property int loadFullScale: pluginData.loadFullScale || 0
    property string labelText: pluginData.labelText || "CPU"
    property int topCount: pluginData.topCount || 30
    property var rows: []
    property bool popoutOpen: false
    // Killing any of these ends or breaks the session, so their rows get no kill button.
    readonly property var sessionCritical: ["driftwm", "Hyprland", "niri", "sway", "river", "labwc", "wayfire", "kwin_wayland", "kwin_x11", "gnome-shell", "plasmashell", "Xwayland", "xwayland-satell", "Xorg", "qs", "quickshell", "dms", "pipewire", "wireplumber", "dbus-daemon", "dbus-broker", "systemd"]

    // Bar-aware sizing: the DankBar carries its own font scale and thickness,
    // and a pill that ignores them stays put while everything else resizes.
    readonly property real load1: parseFloat(DgopService.loadAverage) || 0
    readonly property real loadPercent: {
        const fullScale = loadFullScale > 0 ? loadFullScale : Math.max(1, DgopService.cpuCores)
        return 100 * load1 / fullScale
    }
    readonly property real cpuPercent: showLoadAvg ? loadPercent : DgopService.cpuUsage

    Component.onCompleted: {
        DgopService.addRef(["cpu", "system"])
        refreshRows()
    }
    Component.onDestruction: DgopService.removeRef(["cpu", "system"])

    readonly property real pillFont: Theme.barTextSize(barThickness, barConfig ? barConfig.fontScale : undefined, barConfig ? barConfig.maximizeWidgetText : undefined)

    function usageColor(percent) {
        if (percent > 90) return Theme.error
        if (percent > 75) return Theme.warning
        return Theme.primary
    }

    // Cooling rows report duty, where full is the healthy state rather than
    // saturation, so the usage scale's warning colours do not apply to them.
    function isCoolingRow(name) {
        return name === "Pump" || name.indexOf("Fan ") === 0
    }

    // Reserve exactly the width of the widest value so the pill never resizes
    // as digits change, without parking short values far from the bar.
    TextMetrics {
        id: pctMetrics
        font.pixelSize: root.pillFont
        text: root.loadInBar ? "88.88" : "100%"
    }

    // Process scans only while someone is looking; the last list stays shown until the first refresh.
    Timer {
        interval: 2000
        running: root.popoutOpen
        repeat: true
        triggeredOnStart: true
        onTriggered: rowsProcess.running = true
    }

    Process {
        id: rowsProcess
        command: ["sh", Qt.resolvedUrl("collect.sh").toString().replace("file://", ""), String(root.loadFullScale)]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const out = []
                for (const line of text.trim().split("\n")) {
                    const f = line.split("\t")
                    if (f.length < 4) continue
                    if (f[0] === "T") continue
                    out.push({
                        value: parseInt(f[1]),
                        pid: f[2],
                        name: f[3],
                        detail: f[4] || "",
                        unit: f[5] || "%",
                        display: f[6] || "",
                        colorPct: parseInt(f[7]) || 0,
                        killable: f[0] === "P" && root.sessionCritical.indexOf(f[3]) === -1,
                        free: f[0] === "F" || f[0] === "L",
                        pinned: f[0] === "F" || f[0] === "L",
                        share: parseInt(f[1]) / 100
                    })
                }
                out.sort((a, b) => (a.pinned !== b.pinned) ? (a.pinned ? -1 : 1) : (a.pinned ? 0 : b.value - a.value))
                root.rows = out.slice(0, root.topCount)
            }
        }
    }

    Process {
        id: killProcess
        running: false
        onExited: rowsProcess.running = true
    }

    function killPid(pid) {
        killProcess.command = ["kill", pid]
        killProcess.running = true
    }

    // A rebuilt bar (after a lock or monitors off) starts with no rows; scan once so the first open is never empty.
    function refreshRows() {
        if (!rowsProcess.running)
            rowsProcess.running = true
    }

    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingS

            // Hovering starts a scan, so the list is fresh by the time the click opens it.
            HoverHandler {
                onHoveredChanged: if (hovered) root.refreshRows()
            }

            DankIcon {
                name: "memory"
                size: root.iconSizeLarge
                color: Theme.surfaceText
                anchors.verticalCenter: parent.verticalCenter
            }

            StyledText {
                visible: root.showLabel
                text: root.labelText
                font.pixelSize: root.pillFont
                color: Theme.surfaceText
                anchors.verticalCenter: parent.verticalCenter
            }

            Row {
                spacing: 4
                anchors.verticalCenter: parent.verticalCenter

                Rectangle {
                    width: Math.round(root.pillFont * 3.7)
                    height: Math.max(4, Math.round(root.pillFont / 2))
                    radius: height / 2
                    color: Qt.rgba(Theme.surfaceText.r, Theme.surfaceText.g, Theme.surfaceText.b, 0.25)
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        width: parent.width * Math.min(root.cpuPercent, 100) / 100
                        height: parent.height
                        radius: parent.radius
                        color: root.usageColor(root.cpuPercent)
                        Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
                        Behavior on color { ColorAnimation { duration: 400 } }
                    }
                }

                StyledText {
                    width: pctMetrics.width
                    horizontalAlignment: Text.AlignLeft
                    text: root.loadInBar && !root.popoutOpen ? root.load1.toFixed(2) : `${root.cpuPercent.toFixed(0)}%`
                    font.pixelSize: root.pillFont
                    color: Theme.surfaceText
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
    }

    popoutWidth: 340

    popoutContent: Component {
        PopoutComponent {
            id: popout

            Binding {
                target: root
                property: "popoutOpen"
                value: popout.parentPopout ? popout.parentPopout.shouldBeVisible : false
            }

            Item {
                width: parent.width
                implicitHeight: rows.implicitHeight + Theme.spacingM * 2

                Column {
                    id: rows
                    x: Theme.spacingM
                    y: Theme.spacingM
                    width: parent.width - Theme.spacingM * 2
                    spacing: Theme.spacingXS

                    Repeater {
                        model: root.rows

                        Row {
                            width: parent.width
                            spacing: Theme.spacingS

                            Row {
                                width: parent.width - stats.width - 16 - Theme.spacingS * 2
                                spacing: 5
                                anchors.verticalCenter: parent.verticalCenter

                                StyledText {
                                    id: procName
                                    width: Math.min(implicitWidth, parent.width)
                                    text: modelData.name
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: modelData.free ? Theme.primary : (modelData.killable ? Theme.surfaceText : Theme.surfaceVariantText)
                                    elide: Text.ElideRight
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                StyledText {
                                    width: parent.width - procName.width - parent.spacing
                                    visible: modelData.detail.length > 0
                                    text: modelData.detail
                                    font.pixelSize: Theme.fontSizeSmall - 1
                                    color: Theme.surfaceVariantText
                                    opacity: 0.55
                                    wrapMode: Text.NoWrap
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            Row {
                                id: stats
                                spacing: 4
                                anchors.verticalCenter: parent.verticalCenter

                                StyledText {
                                    width: 46
                                    horizontalAlignment: Text.AlignRight
                                    text: modelData.display.length > 0 ? modelData.display : `${modelData.value}${modelData.unit}`
                                    wrapMode: Text.NoWrap
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                    font.pixelSize: Theme.fontSizeSmall - 1
                                    color: modelData.free ? Theme.primary : Theme.surfaceVariantText
                                    opacity: modelData.free ? 1.0 : 0.7
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                Rectangle {
                                    width: 40
                                    height: 4
                                    radius: 2
                                    color: Qt.rgba(Theme.surfaceText.r, Theme.surfaceText.g, Theme.surfaceText.b, 0.25)
                                    anchors.verticalCenter: parent.verticalCenter

                                    Rectangle {
                                        width: parent.width * Math.min(modelData.share || 0, 1)
                                        height: parent.height
                                        radius: parent.radius
                                        color: (modelData.name === "Idle right now" || root.isCoolingRow(modelData.name)) ? Theme.primary : root.usageColor(modelData.colorPct > 0 ? modelData.colorPct : modelData.value)
                                    }
                                }
                            }

                            Item {
                                width: 16
                                height: 16
                                anchors.verticalCenter: parent.verticalCenter

                                DankIcon {
                                    anchors.fill: parent
                                    visible: modelData.killable
                                    name: "close"
                                    size: 16
                                    color: killArea.containsMouse ? Theme.error : Theme.surfaceVariantText

                                    MouseArea {
                                        id: killArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.killPid(modelData.pid)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
