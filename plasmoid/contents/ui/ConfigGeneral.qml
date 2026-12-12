import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.iconthemes as KIconThemes

KCM.SimpleKCM {
    id: page
    property string cfg_icon
    property string cfg_iconDefault
    property string cfg_classicLauncher
    property string cfg_classicLauncherDefault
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
        // like Kickoff's: the icon in the panel, chosen from the icon theme
        QQC2.Button {
            id: iconButton
            Kirigami.FormData.label: "Icon:"
            implicitWidth: Kirigami.Units.iconSizes.large + Kirigami.Units.largeSpacing * 2
            implicitHeight: implicitWidth
            Accessible.name: "Change Fuwa's icon in the panel"
            QQC2.ToolTip.text: "Icon name is \"" + page.cfg_icon + "\""
            QQC2.ToolTip.visible: hovered && page.cfg_icon.length > 0
            QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
            onPressed: iconMenu.opened ? iconMenu.close() : iconMenu.open()

            Kirigami.Icon {
                anchors.centerIn: parent
                width: Kirigami.Units.iconSizes.large
                height: width
                source: page.cfg_icon || page.cfg_iconDefault
            }

            KIconThemes.IconDialog {
                id: iconDialog
                onAccepted: page.cfg_icon = iconName || page.cfg_iconDefault
            }

            QQC2.Menu {
                id: iconMenu
                y: parent.height
                QQC2.MenuItem {
                    text: "Choose…"
                    icon.name: "document-open-folder"
                    onClicked: iconDialog.open()
                }
                QQC2.MenuItem {
                    text: "Reset to default icon"
                    icon.name: "edit-clear"
                    enabled: page.cfg_icon !== page.cfg_iconDefault
                    onClicked: page.cfg_icon = page.cfg_iconDefault
                }
            }
        }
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
