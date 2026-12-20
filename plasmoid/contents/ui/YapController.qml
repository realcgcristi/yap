import QtQuick
import org.kde.plasma.plasma5support as Plasma5Support
import "code/yap.js" as Yap

Item {
    id: controller

    readonly property string packsCommand: "yap --json packs"
    readonly property string statusCommand: "yap --json status"
    readonly property string previewPrefix: "yap preview "
    readonly property string volumePrefix: "yap volume "
    readonly property string uiProbeCommand: 'command -v yap-ui >/dev/null 2>&1 || test -x "$HOME/.local/bin/yap-ui"'
    readonly property string uiCommand: "nohup yap ui >/dev/null 2>&1 &"

    property var packs: []
    property string mode: ""
    property bool running: false
    property bool quiet: false
    property int volume: 100
    property bool uiAvailable: false
    property bool yapAvailable: true
    property string note: ""
    property string picked: ""
    property string switching: ""
    property string requested: ""
    property int writing: -1

    readonly property bool canPreview: currentIndex >= 0
    readonly property int currentIndex: Yap.indexOf(packs, mode)
    readonly property string pickedName: picked.length > 0 ? picked : mode

    visible: false
    width: 0
    height: 0

    function refresh() {
        note = ""
        shell.run(packsCommand)
        shell.run(statusCommand)
        shell.run(uiProbeCommand)
    }

    function refreshStatus() {
        shell.run(statusCommand)
    }

    function previewCurrent() {
        if (!canPreview) {
            note = "no pack selected yet"
            return
        }
        preview(mode)
    }

    function preview(name) {
        const command = Yap.previewCommand(name)
        if (command.length === 0)
            return
        picked = name
        note = "previewing " + name
        shell.run(command)
    }

    function use(name) {
        const command = Yap.selectCommand(name)
        if (command.length === 0 || Yap.indexOf(packs, name) < 0)
            return
        requested = name
        note = "switching to " + name
        if (switching.length > 0)
            return
        switching = name
        shell.run(command)
    }

    function cycle(delta) {
        const name = Yap.step(packs, requested || mode, delta)
        if (name.length === 0)
            return
        use(name)
    }

    function setVolume(level) {
        const value = Math.round(level)
        if (!Yap.isVolume(value))
            return
        volume = value
        volumeTimer.restart()
    }

    function commitVolume() {
        const command = Yap.volumeCommand(volume)
        if (command.length === 0 || writing >= 0)
            return
        writing = volume
        shell.run(command)
    }

    function openUi() {
        if (!uiAvailable) {
            note = "yap-ui is not installed"
            return
        }
        note = "opening yap ui"
        shell.run(uiCommand)
    }

    function handle(command, output, code, error) {
        if (command === statusCommand) {
            if (code !== 0) {
                if (code === 127)
                    yapAvailable = false
                note = Yap.firstLine(error, "could not read yap status")
                return
            }
            const status = Yap.parseStatus(output)
            if (status === null) {
                note = "yap printed bad json"
                return
            }
            yapAvailable = true
            if (!switching)
                mode = status.mode
            running = status.active
            quiet = status.quiet
            if (!volumeTimer.running && writing < 0)
                volume = status.volume
            return
        }

        if (command === packsCommand) {
            if (code !== 0) {
                if (code === 127)
                    yapAvailable = false
                note = Yap.firstLine(error, "could not read the pack list")
                return
            }
            const list = Yap.parsePacks(output)
            if (list === null) {
                note = "yap printed bad json"
                return
            }
            yapAvailable = true
            controller.packs = list
            if (picked.length > 0 && Yap.indexOf(list, picked) < 0)
                picked = ""
            if (mode.length === 0) {
                for (let i = 0; i < list.length; ++i) {
                    if (list[i].current) {
                        mode = list[i].name
                        break
                    }
                }
            }
            if (list.length === 0)
                note = "no packs found"
            return
        }

        if (command === uiProbeCommand) {
            uiAvailable = code === 0
            return
        }

        if (command.indexOf(previewPrefix) === 0) {
            const name = command.slice(previewPrefix.length)
            if (!Yap.isPackName(name))
                return
            if (code === 127)
                yapAvailable = false
            if (note === "previewing " + name)
                note = code === 0 ? "" : Yap.firstLine(error, "could not preview " + name)
            return
        }

        if (command.indexOf(volumePrefix) === 0) {
            const level = Number(command.slice(volumePrefix.length))
            if (writing !== level)
                return
            writing = -1
            if (volume !== level) {
                if (!volumeTimer.running)
                    commitVolume()
            } else if (code !== 0) {
                note = Yap.firstLine(error, "could not set the volume")
                refreshStatus()
            }
            return
        }

        if (command.indexOf("yap ") === 0) {
            const name = command.slice(4)
            if (name !== switching)
                return
            switching = ""
            if (code === 0)
                mode = name
            const next = requested
            requested = ""
            if (next !== name) {
                use(next)
                return
            }
            if (code !== 0) {
                if (code === 127)
                    yapAvailable = false
                note = Yap.firstLine(error, "could not switch to " + name)
                return
            }
            if (note === "switching to " + name) {
                picked = name
                note = ""
            }
            refreshStatus()
        }
    }

    Plasma5Support.DataSource {
        id: shell
        engine: "executable"
        connectedSources: []
        onNewData: function (source, data) {
            shell.disconnectSource(source)
            controller.handle(source, String(data["stdout"] || ""), Number(data["exit code"] || 0), String(data["stderr"] || ""))
        }
        function run(command) {
            if (command.length === 0)
                return
            disconnectSource(command)
            connectSource(command)
        }
    }

    Timer {
        id: volumeTimer
        interval: 200
        repeat: false
        onTriggered: controller.commitVolume()
    }

    Timer {
        interval: 30000
        repeat: true
        running: true
        onTriggered: controller.refresh()
    }

    Component.onCompleted: refresh()
}
