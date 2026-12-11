/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick
import org.kde.kirigami as Kirigami

// One row of Fuwa's menus: { text, icon } or { separator: true }.
MouseArea {
    id: row
    property var entry
    property color accent
    property string fontFamily
    readonly property bool separator: !!entry && !!entry.separator
    height: separator ? 9 : 36
    hoverEnabled: !separator
    enabled: !separator

    Rectangle {
        visible: row.separator
        anchors.verticalCenter: parent.verticalCenter
        x: 8
        width: parent.width - 16
        height: 1
        color: "#3a3550"
    }
    Rectangle {
        visible: !row.separator
        anchors.fill: parent
        radius: 8
        color: row.accent
        opacity: row.containsMouse ? 0.28 : 0
    }
    Kirigami.Icon {
        visible: !row.separator
        x: 10
        width: 20
        height: 20
        anchors.verticalCenter: parent.verticalCenter
        source: row.entry && row.entry.icon ? row.entry.icon : ""
    }
    Text {
        visible: !row.separator
        x: 40
        width: parent.width - 48
        anchors.verticalCenter: parent.verticalCenter
        text: row.entry && row.entry.text ? row.entry.text : ""
        elide: Text.ElideRight
        font.family: row.fontFamily
        font.pixelSize: 14
        color: "#ece8f8"
    }
}
