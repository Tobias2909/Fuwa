/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick
import org.kde.kirigami as Kirigami

// A faint round button for the top corners; it brightens under the pointer.
MouseArea {
    id: b
    property string icon
    property string tip
    property color accent
    property bool active: false
    width: 44
    height: 44
    hoverEnabled: true

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: b.accent
        opacity: b.active ? 0.3 : (b.containsMouse ? 0.18 : 0)
    }
    Kirigami.Icon {
        anchors.centerIn: parent
        width: 28
        height: 28
        source: b.icon
        opacity: b.containsMouse || b.active ? 1 : 0.45
    }
}
