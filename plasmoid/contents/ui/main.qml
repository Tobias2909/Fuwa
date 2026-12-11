/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid
import org.kde.plasma.workspace.dbus as DBus

// The panel part of Fuwa. It takes no space in the panel (it only shows in the panel's edit mode)
// and owns the global shortcut. The launcher itself is in Fuwa.qml, loaded once and kept, so it
// opens instantly. If Fuwa.qml cannot be loaded or throws, the shortcut opens the classic launcher
// instead: a broken update never leaves the shortcut doing nothing.
PlasmoidItem {
    id: fuwaApplet

    readonly property bool editMode: Plasmoid.containment?.corona?.editMode ?? false
    // Outside the Plasma shell (plasmawindowed, during development) Fuwa opens straight away.
    readonly property bool inShell: Qt.application.name === "plasmashell"
    property bool openWhenReady: !inShell

    Plasmoid.status: editMode || !inShell ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.HiddenStatus
    Plasmoid.icon: "distribute-graph"

    // A full representation and no compact one: Plasma then never opens a popup of its own.
    preferredRepresentation: fullRepresentation
    compactRepresentation: null
    fullRepresentation: MouseArea {
        readonly property real side: fuwaApplet.editMode || !fuwaApplet.inShell ? Kirigami.Units.iconSizes.medium : 0
        Layout.minimumWidth: side
        Layout.preferredWidth: side
        Layout.minimumHeight: side
        Layout.preferredHeight: side
        onClicked: fuwaApplet.toggle()

        Kirigami.Icon {
            anchors.fill: parent
            source: Plasmoid.icon
            visible: parent.side > 0
        }
    }

    Loader {
        id: launcher
        source: "Fuwa.qml"
        onLoaded: {
            if (fuwaApplet.openWhenReady) {
                fuwaApplet.openWhenReady = false;
                fuwaApplet.toggle();
            }
        }
        onStatusChanged: {
            if (status === Loader.Error) {
                console.warn("Fuwa: the launcher could not be loaded; the shortcut opens the classic launcher");
            }
        }
    }

    function toggle(): void {
        if (launcher.status === Loader.Loading) {
            openWhenReady = true;
            return;
        }
        try {
            if (launcher.item) {
                launcher.item.toggle();
                return;
            }
        } catch (e) {
            console.warn("Fuwa: " + e);
        }
        if (inShell)
            openClassicLauncher();
    }

    // Plasma's own "open the application launcher" action. Fuwa does not count as a launcher for
    // it, so this opens Kickoff, exactly as a click on its panel icon would.
    function openClassicLauncher(): void {
        DBus.SessionBus.asyncCall({
            service: "org.kde.plasmashell",
            path: "/PlasmaShell",
            iface: "org.kde.PlasmaShell",
            member: "activateLauncherMenu",
            arguments: []
        });
    }

    Connections {
        target: Plasmoid
        function onActivated(): void {
            fuwaApplet.toggle();
        }
    }

    Component.onCompleted: Plasmoid.activationTogglesExpanded = false
}
