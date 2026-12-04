/*
    Copyright (C) 2022-2026 Andrea Scarpino <andrea@scarpino.dev>
    All rights reserved.

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <http://www.gnu.org/licenses/>.
*/
import QtQuick 2.0
import Sailfish.Silica 1.0
import Nemo.DBus 2.0

Page {
    id: page
    allowedOrientations: Orientation.All

    property string exitNodeName: ""

    function relativeTime(isoTime) {
        var then = Date.parse(isoTime);
        // Go's zero time ("0001-01-01T00:00:00Z") means "never seen"
        if (isNaN(then) || then <= 0)
            return "";
        var minutes = Math.floor((Date.now() - then) / 60000);
        if (minutes < 60)
            return Math.max(minutes, 1) + "m";
        if (minutes < 60 * 24)
            return Math.floor(minutes / 60) + "h";
        return Math.floor(minutes / (60 * 24)) + "d";
    }

    function toDevice(node, isSelf) {
        if (!node || !node.TailscaleIPs || node.TailscaleIPs.length === 0)
            return null;
        // Prefer the MagicDNS short name, which is unique in the tailnet
        var name = (node.DNSName || "").split(".")[0] || node.HostName || "";
        var isOnline = isSelf || node.Online === true;
        var seen = relativeTime(node.LastSeen);
        return {
            "ip": String(node.TailscaleIPs[0]),
            "hostname": String(name),
            "os": String(node.OS || ""),
            "statusLabel": isSelf ? qsTr("This device") : isOnline ? qsTr("Online") : (seen !== "" ? qsTr("Seen ") + seen + " ago" : qsTr("Offline")),
            "isOnline": isOnline,
            "isExitNode": node.ExitNodeOption === true,
            "isCurrentExitNode": node.ExitNode === true,
            "isSelf": isSelf
        };
    }

    function parseStatus(statusText) {
        var result = [];
        var status;
        try {
            status = JSON.parse(statusText);
        } catch (e) {
            console.log("Unable to parse tailscale status");
            return result;
        }
        if (!status || status.BackendState !== "Running")
            return result;

        var self = toDevice(status.Self, true);
        if (self)
            result.push(self);

        var peers = status.Peer || {};
        for (var key in peers) {
            var peer = toDevice(peers[key], false);
            if (peer)
                result.push(peer);
        }

        return result;
    }

    function refreshStatus() {
        var raw = client.getStatus();
        var parsed = parseStatus(raw);
        deviceModel.clear();
        page.exitNodeName = "";
        for (var i = 0; i < parsed.length; i++) {
            deviceModel.append(parsed[i]);
            if (parsed[i].isCurrentExitNode)
                page.exitNodeName = parsed[i].hostname;
        }
    }

    DBusInterface {
        id: systemd
        bus: DBus.SystemBus
        service: 'org.freedesktop.systemd1'
        path: '/org/freedesktop/systemd1'
        iface: 'org.freedesktop.systemd1.Manager'
    }

    Connections {
        target: client

        onLoginRequest: {
            Qt.openUrlExternally(url);
        }

        onStatusUpdate: {
            refreshStatus();
            up.enabled = !isUp;
            down.enabled = isUp;
            refresh.enabled = isUp;
            if (isUp) {
                client.applyAcceptRoutes();
            }
        }
    }

    ListModel {
        id: deviceModel
    }

    SilicaListView {
        id: listView
        anchors.fill: parent
        model: deviceModel

        PullDownMenu {
            MenuItem {
                text: qsTr("Settings")
                onClicked: pageStack.push(Qt.resolvedUrl("SettingsPage.qml"))
            }

            MenuItem {
                id: refresh
                text: qsTr("Refresh devices")
                onClicked: refreshStatus()
                enabled: client.isUp()
            }

            MenuItem {
                id: down
                text: qsTr("Down")
                enabled: client.isUp()

                onClicked: {
                    client.down();
                    appWindow.restartBrowser();
                    refreshStatus();
                }
            }

            MenuItem {
                id: up
                text: qsTr("Up")
                enabled: !client.isUp()

                onClicked: {
                    client.up();
                    appWindow.restartBrowser();
                }
            }
        }

        header: PageHeader {
            title: "Tailscale"
        }

        ViewPlaceholder {
            enabled: deviceModel.count === 0
            text: qsTr("No devices found")
            hintText: qsTr("Pull down to bring Tailscale up")
        }

        delegate: ListItem {
            id: listItem
            width: listView.width
            contentHeight: innerColumn.implicitHeight + Theme.paddingLarge * 2

            menu: model.isExitNode && !model.isSelf ? exitNodeMenu : null

            onClicked: pageStack.push(Qt.resolvedUrl("DevicePage.qml"), {
                    "hostname": model.hostname,
                    "ip": model.ip,
                    "os": model.os,
                    "statusLabel": model.statusLabel,
                    "isOnline": model.isOnline,
                    "isSelf": model.isSelf
                })

            ContextMenu {
                id: exitNodeMenu

                MenuItem {
                    text: model.hostname === page.exitNodeName ? qsTr("Reset exit node") : qsTr("Use as exit node")

                    onClicked: {
                        if (model.hostname === page.exitNodeName) {
                            client.unsetExitNode();
                        } else {
                            // Select by Tailscale IP: unambiguous, unlike
                            // the peer-chosen host name
                            client.setExitNode(model.ip);
                        }
                        refreshStatus();
                    }
                }
            }

            Rectangle {
                anchors {
                    left: parent.left
                    verticalCenter: parent.verticalCenter
                }
                width: Theme.paddingSmall / 2
                height: parent.contentHeight * 0.55
                radius: width / 2
                color: model.isOnline ? (model.isSelf ? Theme.highlightColor : Theme.rgba(Theme.highlightColor, 0.75)) : "transparent"
            }

            Column {
                id: innerColumn

                anchors {
                    left: parent.left
                    right: parent.right
                    leftMargin: Theme.horizontalPageMargin
                    rightMargin: Theme.horizontalPageMargin
                    verticalCenter: parent.verticalCenter
                }
                spacing: Theme.paddingSmall / 2

                Row {
                    width: parent.width
                    spacing: Theme.paddingSmall

                    Label {
                        id: hostnameLabel
                        text: model.hostname
                        font.pixelSize: Theme.fontSizeMedium
                        font.bold: model.isSelf
                        color: model.isOnline ? Theme.primaryColor : Theme.secondaryColor
                        truncationMode: TruncationMode.Fade
                        width: parent.width - osTag.width - exitNodeTag.width - parent.spacing * (exitNodeTag.visible ? 2 : 1)
                    }

                    Rectangle {
                        id: osTag
                        anchors.verticalCenter: hostnameLabel.verticalCenter
                        width: osLabel.implicitWidth + Theme.paddingSmall * 2
                        height: osLabel.implicitHeight + Theme.paddingSmall * 0.75
                        radius: height / 2
                        color: model.isOnline ? Theme.rgba(Theme.highlightBackgroundColor, Theme.highlightBackgroundOpacity * 0.6) : Theme.rgba(Theme.primaryColor, 0.07)

                        Label {
                            id: osLabel
                            anchors.centerIn: parent
                            text: model.os
                            font.pixelSize: Theme.fontSizeExtraSmall
                            color: model.isOnline ? Theme.secondaryHighlightColor : Theme.rgba(Theme.primaryColor, 0.45)
                        }
                    }

                    Rectangle {
                        id: exitNodeTag
                        visible: model.hostname === page.exitNodeName
                        anchors.verticalCenter: hostnameLabel.verticalCenter
                        width: visible ? exitNodeLabel.implicitWidth + Theme.paddingSmall * 2 : 0
                        height: visible ? exitNodeLabel.implicitHeight + Theme.paddingSmall * 0.75 : 0
                        radius: height / 2
                        color: Theme.highlightColor

                        Label {
                            id: exitNodeLabel
                            anchors.centerIn: parent
                            text: qsTr("Exit node")
                            font.pixelSize: Theme.fontSizeExtraSmall
                            color: Theme.highlightDimmerColor
                        }
                    }
                }

                Label {
                    text: model.ip
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.rgba(Theme.primaryColor, model.isOnline ? 0.75 : 0.4)
                }

                Label {
                    text: model.statusLabel
                    font.pixelSize: Theme.fontSizeExtraSmall
                    color: model.isOnline ? Theme.highlightColor : Theme.secondaryColor
                }
            }
        }

        VerticalScrollDecorator {}
    }

    Component.onCompleted: {
        systemd.typedCall('StartUnit', [
            {
                "type": 's',
                "value": 'tailscaled.service'
            },
            {
                "type": 's',
                "value": 'fail'
            }
        ], function (result) {
            refreshStatus();
            if (client.isUp()) {
                client.applyAcceptRoutes();
            }
        }, function (error, message) {
            console.log("StartUnit failed (" + error + "):", message);
        });
    }

    Component.onDestruction: {
        systemd.typedCall('StopUnit', [
            {
                "type": 's',
                "value": 'tailscaled.service'
            },
            {
                "type": 's',
                "value": 'fail'
            }
        ], function (result) {}, function (error, message) {
            console.log("StopUnit failed (" + error + "):", message);
        });
    }
}
