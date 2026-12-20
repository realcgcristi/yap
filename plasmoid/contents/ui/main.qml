import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import "code/yap.js" as Yap

PlasmoidItem {
    id: root

    readonly property bool planar: Plasmoid.formFactor === PlasmaCore.Types.Planar

    Plasmoid.icon: "preferences-desktop-keyboard"
    Plasmoid.title: "yap"
    toolTipMainText: "yap"
    toolTipSubText: root.toolTipText()
    toolTipTextFormat: Text.PlainText

    preferredRepresentation: root.planar ? root.fullRepresentation : null

    function toolTipText() {
        if (!yapController.yapAvailable)
            return "yap is not on path"
        const lines = []
        lines.push(yapController.mode.length > 0 ? "pack: " + yapController.mode : "no pack selected")
        lines.push(yapController.running ? "service: running" : "service: stopped")
        if (yapController.quiet)
            lines.push("quiet mode enabled")
        lines.push("volume: " + yapController.volume + "%")
        if (yapController.note.length > 0)
            lines.push(yapController.note)
        if (yapController.canPreview)
            lines.push("click previews")
        if (Plasmoid.configuration.cycleOnScroll !== false)
            lines.push("wheel changes packs")
        return lines.join("\n")
    }

    compactRepresentation: MouseArea {
        id: compact

        implicitWidth: Kirigami.Units.iconSizes.smallMedium
        implicitHeight: Kirigami.Units.iconSizes.smallMedium

        Layout.minimumWidth: implicitWidth
        Layout.preferredWidth: implicitWidth
        Layout.maximumWidth: implicitWidth
        Layout.minimumHeight: implicitHeight
        Layout.preferredHeight: implicitHeight
        Layout.maximumHeight: implicitHeight

        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor

        onClicked: mouse => {
            if (mouse.button === Qt.MiddleButton)
                root.expanded = !root.expanded
            else
                yapController.previewCurrent()
        }

        onWheel: wheel => {
            if (Plasmoid.configuration.cycleOnScroll === false)
                return
            const delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : -wheel.angleDelta.x
            if (delta === 0)
                return
            wheel.accepted = true
            yapController.cycle(delta > 0 ? -1 : 1)
        }

        Kirigami.Icon {
            anchors.fill: parent
            source: Plasmoid.icon
            opacity: yapController.running ? 1 : 0.5
            active: compact.containsMouse
        }
    }

    fullRepresentation: ColumnLayout {
        id: full

        Layout.preferredWidth: Kirigami.Units.gridUnit * 18
        Layout.preferredHeight: Kirigami.Units.gridUnit * 18
        spacing: Kirigami.Units.smallSpacing

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.gridUnit / 2
            Layout.rightMargin: Kirigami.Units.gridUnit / 2
            Layout.topMargin: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing

            Kirigami.Icon {
                source: Plasmoid.icon
                implicitWidth: Kirigami.Units.iconSizes.small
                implicitHeight: Kirigami.Units.iconSizes.small
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    text: yapController.mode.length > 0 ? yapController.mode : "no pack selected"
                    font.bold: true
                    elide: Text.ElideRight
                }

                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    text: yapController.running ? "service running" : "service stopped"
                    font: Kirigami.Theme.smallFont
                    opacity: 0.7
                }
            }
        }

        PlasmaComponents3.Label {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.gridUnit / 2
            Layout.rightMargin: Kirigami.Units.gridUnit / 2
            visible: text.length > 0
            text: yapController.note
            textFormat: Text.PlainText
            wrapMode: Text.WordWrap
            opacity: 0.7
            font: Kirigami.Theme.smallFont
        }

        ListView {
            id: packView
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: Kirigami.Units.smallSpacing
            Layout.rightMargin: Kirigami.Units.smallSpacing
            Layout.minimumHeight: Kirigami.Units.gridUnit * 6
            clip: true
            model: yapController.packs
            currentIndex: yapController.currentIndex
            boundsBehavior: Flickable.StopAtBounds

            QQC2.ScrollBar.vertical: PlasmaComponents3.ScrollBar { }

            delegate: PlasmaComponents3.ItemDelegate {
                id: packRow
                width: packView.width
                text: modelData.title
                highlighted: modelData.name === yapController.mode
                onClicked: yapController.preview(modelData.name)

                PlasmaComponents3.ToolTip {
                    text: modelData.name + ", " + modelData.clips + " clips"
                    visible: packRow.hovered
                    delay: 500
                }
            }

            PlasmaComponents3.Label {
                anchors.centerIn: parent
                visible: packView.count === 0
                text: "no packs found"
                opacity: 0.7
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.gridUnit / 2
            Layout.rightMargin: Kirigami.Units.gridUnit / 2
            spacing: Kirigami.Units.smallSpacing

            PlasmaComponents3.Button {
                Layout.fillWidth: true
                text: "preview"
                icon.name: "media-playback-start"
                enabled: Yap.indexOf(yapController.packs, yapController.pickedName) >= 0
                onClicked: yapController.preview(yapController.pickedName)
            }

            PlasmaComponents3.Button {
                Layout.fillWidth: true
                text: "use"
                icon.name: "dialog-ok-apply"
                enabled: Yap.indexOf(yapController.packs, yapController.pickedName) >= 0 && (yapController.pickedName !== yapController.mode || !yapController.running)
                onClicked: yapController.use(yapController.pickedName)
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.gridUnit / 2
            Layout.rightMargin: Kirigami.Units.gridUnit / 2
            Layout.bottomMargin: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing
            visible: Plasmoid.configuration.showVolume !== false

            PlasmaComponents3.Label {
                text: "volume"
                opacity: 0.7
            }

            PlasmaComponents3.Slider {
                id: volumeSlider
                Layout.fillWidth: true
                from: 0
                to: 100
                stepSize: 1
                value: yapController.volume
                onMoved: yapController.setVolume(value)
            }

            PlasmaComponents3.Label {
                Layout.minimumWidth: Kirigami.Units.gridUnit * 2
                horizontalAlignment: Text.AlignRight
                text: Math.round(volumeSlider.value) + "%"
            }
        }
    }

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: "open yap ui"
            icon.name: "window-new"
            visible: yapController.uiAvailable
            onTriggered: yapController.openUi()
        },
        PlasmaCore.Action {
            text: "preview current pack"
            icon.name: "media-playback-start"
            enabled: yapController.canPreview
            onTriggered: yapController.previewCurrent()
        },
        PlasmaCore.Action {
            text: "next pack"
            icon.name: "go-next"
            enabled: yapController.packs.length > 1
            onTriggered: yapController.cycle(1)
        },
        PlasmaCore.Action {
            text: "previous pack"
            icon.name: "go-previous"
            enabled: yapController.packs.length > 1
            onTriggered: yapController.cycle(-1)
        },
        PlasmaCore.Action {
            text: "refresh"
            icon.name: "view-refresh"
            onTriggered: yapController.refresh()
        }
    ]

    YapController {
        id: yapController
    }
}
