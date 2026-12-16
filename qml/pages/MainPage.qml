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

    function parseStatus(statusText) {
        var result = [];
        var lines = statusText.trim().split('\n');
        var isFirst = true;

        for (var i = 0; i < lines.length; i++) {
            var line = lines[i].trim();
            if (line === '')
                continue;

            // Collapse runs of 2+ spaces into a single tab so we can split cleanly
            var parts = line.replace(/\s{2,}/g, '\t').split('\t');
            if (parts.length < 4)
                continue;
            var ip = parts[0].trim();
            // Skip lines that don't start with a dotted-quad IP (e.g. error messages)
            if (!/^\d+\.\d+\.\d+\.\d+$/.test(ip))
                continue;
            var hostname = parts[1].trim();
            var os = parts[3].trim();
            var rawStatus = parts.slice(4).join(' ').trim();
            var isOnline = rawStatus.indexOf("offline") === -1;
            var isExitNode = rawStatus.indexOf("exit node") !== -1;
            var statusLabel = '';

            if (isOnline) {
                statusLabel = isFirst ? qsTr("This device") : qsTr("Online");
            } else {
                // "offline, last seen 3d ago"  →  "Seen 3d ago"
                var seen = rawStatus.match(/last seen ([^,]+)/);
                statusLabel = seen ? qsTr("Seen ") + seen[1].trim() : rawStatus;
            }

            result.push({
                "ip": ip,
                "hostname": hostname,
                "os": os,
                "statusLabel": statusLabel,
                "isOnline": isOnline,
                "isExitNode": isExitNode,
                "isSelf": isFirst
            });

            isFirst = false;
        }

        return result;
    }

    function lastSeenFmt(timestamp) {
        if (!timestamp)
            return "Offline";

        var time = Date.parse(timestamp);
        if (isNaN(time))
            return "Offline";

        var minute = 60 * 1000;
        var hour = 60 * minute;
        var day = 24 * hour;
        var elapsed = Math.max(Date.now() - time, minute); //at least 1 minute

        if (elapsed < hour)
            return "Seen " + Math.floor(elapsed / minute) + "m ago";
        if (elapsed < day)
            return "Seen " + Math.floor(elapsed / hour) + "h ago";
        return "Seen " + Math.floor(elapsed / day) + "d ago";
    }

    function refreshStatus() {
        var status = client.getJsonStatus();
        deviceModel.clear();

        deviceModel.append({
            "ip": status.Self.TailscaleIPs[0],
            "ipv6": status.Self.TailscaleIPs[1],
            "dnsName": status.Self.DNSName,
            "hostname": status.Self.HostName,
            "os": status.Self.OS,
            "statusLabel": "This device",
            "isOnline": status.Self.Online,
            "isExitNode": status.Self.ExitNode,
            "isSelf": true
        })

        var peers = status.Peer || {};
        for (var key in peers) {
            deviceModel.append({
                "ip": peers[key].TailscaleIPs[0],
                "ipv6": peers[key].TailscaleIPs[1],
                "dnsName": peers[key].DNSName,
                "hostname": peers[key].HostName,
                "os": peers[key].OS,
                "statusLabel": peers[key].Online ? "Online" : lastSeenFmt(peers[key].LastSeen),
                "isOnline": peers[key].Online,
                "isExitNode": peers[key].ExitNode,
                "isSelf": false
            })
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
            console.log("Opening browser at", url);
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

            menu: nodeMenu

            ContextMenu {
                id: nodeMenu

                MenuItem {
                    text: qsTr("Copy %1").arg(model.ip)
                    onClicked: Clipboard.text = model.ip
                }
                MenuItem {
                    text: qsTr("Copy %1").arg(model.ipv6)
                    onClicked: Clipboard.text = model.ipv6
                }

                MenuItem {
                    text: qsTr("Copy %1").arg(model.dnsName)
                    onClicked: Clipboard.text = model.dnsName
                }

                MenuItem {
                    text: model.hostname === page.exitNodeName ? qsTr("Reset exit node") : qsTr("Use as exit node")
                    visible: model.isExitNode && !model.isSelf

                    onClicked: {
                        if (model.hostname === page.exitNodeName) {
                            client.unsetExitNode();
                            page.exitNodeName = "";
                        } else {
                            client.setExitNode(model.hostname);
                            page.exitNodeName = model.hostname;
                        }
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
