/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick

// Takes wheel events over its area, so they do not reach the graph underneath and zoom it.
MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.NoButton
    onWheel: w => w.accepted = true
}
