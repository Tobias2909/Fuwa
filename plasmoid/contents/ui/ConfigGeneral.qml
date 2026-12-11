import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM

KCM.SimpleKCM {
    property bool cfg_hintsSeen
    property bool cfg_hintsSeenDefault
    property int cfg_recentCount
    property int cfg_recentCountDefault
    property int cfg_darkness
    property int cfg_darknessDefault
    property bool cfg_dotNames
    property bool cfg_dotNamesDefault
    property int cfg_accentMode
    property int cfg_accentModeDefault

    Kirigami.FormLayout {
        QQC2.CheckBox {
            Kirigami.FormData.label: "Key hints:"
            text: "Show them the next time Fuwa opens"
            checked: !cfg_hintsSeen
            onToggled: cfg_hintsSeen = !checked
        }
        QQC2.SpinBox {
            Kirigami.FormData.label: "Recent apps:"
            from: 0
            to: 8
            value: cfg_recentCount
            onValueModified: cfg_recentCount = value
        }
        RowLayout {
            Kirigami.FormData.label: "Background darkness:"
            QQC2.Slider {
                from: 0
                to: 90
                stepSize: 5
                value: cfg_darkness
                onMoved: cfg_darkness = value
            }
            QQC2.Label {
                text: cfg_darkness + " %"
            }
        }
        QQC2.CheckBox {
            Kirigami.FormData.label: "Overview:"
            text: "Show names on small dots"
            checked: cfg_dotNames
            onToggled: cfg_dotNames = checked
        }
        QQC2.ComboBox {
            Kirigami.FormData.label: "Accent colour:"
            model: ["KDE accent colour", "Fuwa blue"]
            currentIndex: cfg_accentMode
            onActivated: cfg_accentMode = currentIndex
        }
    }
}
