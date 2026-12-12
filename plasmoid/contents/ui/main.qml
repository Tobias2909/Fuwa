/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid

// The panel part of Fuwa: the launcher's icon in the panel, in the place of the classic application
// launcher. Fuwa says it is an application launcher (X-Plasma-Provides org.kde.plasma.launchermenu
// in metadata.json), so Plasma's own launcher keys (Meta, Alt+F1) open it, and KDE's "Show
// Alternatives…" on its icon swaps it with Kickoff and back, the icon setting going along.
// The launcher itself is in Fuwa.qml, loaded once and kept, so it opens instantly. With a panel
// on each screen there is a Fuwa in each: the one on Plasma's first screen loads at the start,
// the others when they are first opened (about a second, once), so an unused one costs nothing.
// If Fuwa.qml cannot be loaded, the error goes to the journal; the check at login (./fuwa check)
// finds it there and puts the classic launcher back.
PlasmoidItem {
    id: fuwaApplet

    // Outside the Plasma shell (plasmawindowed, during development) Fuwa opens straight away.
    readonly property bool inShell: Qt.application.name === "plasmashell"
    property bool openWhenReady: !inShell
    // set once and never cleared: a loaded launcher stays loaded
    property bool loadLauncher: false
    readonly property bool onFirstScreen: (Plasmoid.containment?.screen ?? 0) === 0
    onOnFirstScreenChanged: if (onFirstScreen) loadLauncher = true
    readonly property bool inPanel: [PlasmaCore.Types.TopEdge, PlasmaCore.Types.LeftEdge,
                                     PlasmaCore.Types.RightEdge, PlasmaCore.Types.BottomEdge].includes(Plasmoid.location)
    readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical

    Plasmoid.icon: Plasmoid.configuration.icon || "start-here-kde-symbolic"

    // The icon is all there is in the panel: a click opens Fuwa's own window. It is the full
    // representation, shown in the panel itself, and there is no compact one: Plasma then never
    // opens a popup of its own. ("expanded" only follows the focus here; nothing reads it.)
    preferredRepresentation: fullRepresentation
    compactRepresentation: null
    fullRepresentation: launcherIcon

    // Sized like Kickoff's icon, so the panel looks the same after the swap: as thick as the
    // panel, at most a huge icon, square.
    Component {
        id: launcherIcon
        MouseArea {
            id: button
            readonly property int iconSize: Kirigami.Units.iconSizes.large
            Layout.preferredWidth: fuwaApplet.inPanel && !fuwaApplet.vertical ? Math.min(height, Kirigami.Units.iconSizes.huge) : iconSize
            Layout.preferredHeight: fuwaApplet.inPanel && fuwaApplet.vertical ? Math.min(width, Kirigami.Units.iconSizes.huge) : iconSize
            Layout.minimumWidth: Layout.preferredWidth
            Layout.minimumHeight: Layout.preferredHeight
            hoverEnabled: true
            Accessible.name: Plasmoid.title
            Accessible.role: Accessible.Button

            // Fuwa may close on the press itself (its window loses the keyboard when the panel is
            // clicked while it shows the taskbar): the click then must not open it again.
            property bool wasOpen: false
            onPressed: wasOpen = fuwaApplet.isOpen()
            onClicked: {
                if (wasOpen) fuwaApplet.close();
                else fuwaApplet.toggle();
            }

            Kirigami.Icon {
                anchors.centerIn: parent
                width: Math.min(parent.width, parent.height, Kirigami.Units.iconSizes.huge)
                height: width
                source: Plasmoid.icon
                active: button.containsMouse
            }
        }
    }

    Loader {
        id: launcher
        active: fuwaApplet.loadLauncher
        source: "Fuwa.qml"
        onLoaded: {
            if (fuwaApplet.openWhenReady) {
                fuwaApplet.openWhenReady = false;
                fuwaApplet.toggle();
            }
        }
        onStatusChanged: {
            // ./fuwa check looks for this line
            if (status === Loader.Error)
                console.warn("Fuwa: the launcher could not be loaded; the check at login puts the classic launcher back");
        }
    }

    function isOpen(): bool {
        return !!launcher.item && launcher.item.isOpen;
    }

    function close(): void {
        if (launcher.item) launcher.item.close();
    }

    function toggle(): void {
        if (!loadLauncher) {
            openWhenReady = true;
            loadLauncher = true;            // loads Fuwa.qml; it opens when loaded
            return;
        }
        if (launcher.status === Loader.Loading) {
            openWhenReady = true;
            return;
        }
        try {
            if (launcher.item) launcher.item.toggle();
        } catch (e) {
            console.warn("Fuwa: " + e);
        }
    }

    Connections {
        target: Plasmoid
        function onActivated(): void {
            fuwaApplet.toggle();
        }
    }

    Component.onCompleted: {
        Plasmoid.activationTogglesExpanded = false;
        if (!inShell || onFirstScreen) loadLauncher = true;
    }
}
