import QtQuick
import QtQuick.Layouts
import org.kde.kcmutils as KCM
import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

KCM.SimpleKCM {
    property alias cfg_cycleOnScroll: scrollCheck.checked
    property alias cfg_showVolume: volumeCheck.checked

    Kirigami.FormLayout {
        PlasmaComponents3.CheckBox {
            id: scrollCheck
            text: "change packs with the mouse wheel"
        }

        PlasmaComponents3.CheckBox {
            id: volumeCheck
            text: "show the volume slider in the full view"
        }
    }
}
