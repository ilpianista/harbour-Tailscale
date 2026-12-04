/*
    Copyright (C) 2026 harbour-tailscale contributors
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

Page {
    id: page
    allowedOrientations: Orientation.All

    property string hostname
    property string ip
    property string os
    property string statusLabel
    property bool isOnline
    property bool isSelf

    // Ping history, oldest first: { "ok": bool, "ms": number }
    readonly property int maxSamples: 60
    property var samples: []
    property bool pinging: false
    property string pathText: ""
    property string errorText: ""

    property real lastMs: -1
    property real avgMs: -1
    property real minMs: -1
    property real maxMs: -1
    property int lossPercent: -1

    function formatMs(ms) {
        if (ms < 0)
            return "–";
        if (ms < 10)
            return ms.toFixed(1) + " ms";
        return Math.round(ms) + " ms";
    }

    function startPing() {
        errorText = "";
        pinging = client.startPing(ip);
        if (!pinging)
            errorText = qsTr("Cannot ping this device");
    }

    function stopPing() {
        client.stopPing();
        pinging = false;
    }

    function addSample(sample) {
        var list = samples.slice();
        list.push(sample);
        if (list.length > maxSamples)
            list.splice(0, list.length - maxSamples);
        samples = list;

        var count = 0, sum = 0, lost = 0;
        var min = -1, max = -1;
        for (var i = 0; i < list.length; i++) {
            if (!list[i].ok) {
                lost++;
                continue;
            }
            var ms = list[i].ms;
            count++;
            sum += ms;
            if (min < 0 || ms < min)
                min = ms;
            if (max < 0 || ms > max)
                max = ms;
        }
        lastMs = sample.ok ? sample.ms : -1;
        avgMs = count > 0 ? sum / count : -1;
        minMs = min;
        maxMs = max;
        lossPercent = Math.round(lost * 100 / list.length);
        graph.requestPaint();
    }

    Connections {
        target: client

        onPingReply: {
            if (!page.pinging)
                return;
            if (via === "derp")
                page.pathText = qsTr("Relayed via DERP (%1)").arg(detail);
            else if (via === "peer-relay")
                page.pathText = qsTr("Relayed via peer relay");
            else
                page.pathText = qsTr("Direct (%1)").arg(detail);
            page.addSample({
                "ok": true,
                "ms": latencyMs
            });
        }

        onPingTimeout: {
            if (page.pinging)
                page.addSample({
                    "ok": false,
                    "ms": 0
                });
        }

        onPingStopped: {
            if (!page.pinging)
                return;
            page.pinging = false;
            page.errorText = error;
        }
    }

    onStatusChanged: {
        if (status === PageStatus.Active && !pinging && isOnline && !isSelf && samples.length === 0)
            startPing();
        else if (status === PageStatus.Deactivating && pinging)
            stopPing();
    }

    Component.onDestruction: {
        if (pinging)
            client.stopPing();
    }

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: content.height + Theme.paddingLarge

        PullDownMenu {
            MenuItem {
                text: qsTr("Copy IP address")
                onClicked: Clipboard.text = page.ip
            }

            MenuItem {
                visible: !page.isSelf
                text: page.pinging ? qsTr("Stop ping") : qsTr("Start ping")
                onClicked: page.pinging ? page.stopPing() : page.startPing()
            }
        }

        Column {
            id: content
            width: parent.width

            PageHeader {
                title: page.hostname
                description: page.os
            }

            DetailItem {
                label: qsTr("IP address")
                value: page.ip
            }

            DetailItem {
                label: qsTr("Status")
                value: page.statusLabel
            }

            SectionHeader {
                visible: !page.isSelf
                text: qsTr("Ping")
            }

            Label {
                visible: !page.isSelf
                x: Theme.horizontalPageMargin
                width: parent.width - Theme.horizontalPageMargin * 2
                wrapMode: Text.Wrap
                font.pixelSize: Theme.fontSizeSmall
                color: page.errorText !== "" ? Theme.errorColor : Theme.highlightColor
                text: {
                    if (page.errorText !== "")
                        return page.errorText;
                    if (page.pathText !== "")
                        return page.pathText;
                    if (page.pinging)
                        return qsTr("Waiting for reply…");
                    return page.isOnline ? qsTr("Pull down to start pinging") : qsTr("Device is offline");
                }
            }

            Item {
                visible: !page.isSelf
                width: parent.width
                height: Theme.paddingMedium
            }

            Canvas {
                id: graph
                visible: !page.isSelf
                x: Theme.horizontalPageMargin
                width: parent.width - Theme.horizontalPageMargin * 2
                height: Theme.itemSizeExtraLarge * 2

                // Rounds the scale up to 1, 2 or 5 times a power of ten
                function niceCeiling(value) {
                    if (value <= 1)
                        return 1;
                    var power = Math.pow(10, Math.floor(Math.log(value) / Math.LN10));
                    var steps = [1, 2, 5, 10];
                    for (var i = 0; i < steps.length; i++) {
                        if (value <= steps[i] * power)
                            return steps[i] * power;
                    }
                    return 10 * power;
                }

                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()

                onPaint: {
                    var ctx = getContext("2d");
                    ctx.reset();

                    var labelSize = Theme.fontSizeTiny;
                    var top = labelSize;
                    var bottom = height - Theme.paddingSmall;
                    var plotHeight = bottom - top;
                    var scale = niceCeiling(page.maxMs > 0 ? page.maxMs * 1.1 : 10);

                    // Grid with labels at 0, half and full scale
                    ctx.font = labelSize + "px sans-serif";
                    ctx.lineWidth = 1;
                    for (var g = 0; g <= 2; g++) {
                        var gy = bottom - plotHeight * g / 2;
                        ctx.globalAlpha = 0.25;
                        ctx.strokeStyle = String(Theme.secondaryColor);
                        ctx.beginPath();
                        ctx.moveTo(0, gy);
                        ctx.lineTo(width, gy);
                        ctx.stroke();
                        if (g > 0) {
                            ctx.globalAlpha = 0.8;
                            ctx.fillStyle = String(Theme.secondaryColor);
                            ctx.fillText(Math.round(scale * g / 2) + " ms", 0, gy - Theme.paddingSmall / 2);
                        }
                    }
                    ctx.globalAlpha = 1;

                    var list = page.samples;
                    if (list.length === 0)
                        return;

                    // Newest sample at the right edge
                    var step = width / (page.maxSamples - 1);
                    var offset = page.maxSamples - list.length;
                    function xAt(i) {
                        return (offset + i) * step;
                    }
                    function yAt(ms) {
                        return bottom - plotHeight * Math.min(ms, scale) / scale;
                    }

                    // Line, broken at timeouts
                    ctx.strokeStyle = String(Theme.highlightColor);
                    ctx.lineWidth = Math.max(2, Theme.paddingSmall / 2);
                    ctx.lineJoin = "round";
                    ctx.beginPath();
                    var drawing = false;
                    for (var i = 0; i < list.length; i++) {
                        if (!list[i].ok) {
                            drawing = false;
                            continue;
                        }
                        if (drawing)
                            ctx.lineTo(xAt(i), yAt(list[i].ms));
                        else
                            ctx.moveTo(xAt(i), yAt(list[i].ms));
                        drawing = true;
                    }
                    ctx.stroke();

                    // Points, and a mark at the bottom for each lost ping
                    var radius = Math.max(2, Theme.paddingSmall / 2);
                    for (var j = 0; j < list.length; j++) {
                        ctx.beginPath();
                        if (list[j].ok) {
                            ctx.fillStyle = String(Theme.highlightColor);
                            ctx.arc(xAt(j), yAt(list[j].ms), radius, 0, 2 * Math.PI);
                        } else {
                            ctx.fillStyle = String(Theme.errorColor);
                            ctx.rect(xAt(j) - radius, bottom - radius * 4, radius * 2, radius * 4);
                        }
                        ctx.fill();
                    }
                }
            }

            Item {
                width: parent.width
                height: Theme.paddingLarge
            }

            Row {
                id: stats
                visible: !page.isSelf
                x: Theme.horizontalPageMargin
                width: parent.width - Theme.horizontalPageMargin * 2

                property real cellWidth: width / 4

                Repeater {
                    model: [
                        {
                            "label": qsTr("Last"),
                            "value": page.formatMs(page.lastMs)
                        },
                        {
                            "label": qsTr("Average"),
                            "value": page.formatMs(page.avgMs)
                        },
                        {
                            "label": qsTr("Min / max"),
                            "value": page.minMs < 0 ? "–" : Math.round(page.minMs) + " / " + Math.round(page.maxMs)
                        },
                        {
                            "label": qsTr("Lost"),
                            "value": page.lossPercent < 0 ? "–" : page.lossPercent + " %"
                        }
                    ]

                    Column {
                        width: stats.cellWidth

                        Label {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: modelData.value
                            font.pixelSize: Theme.fontSizeMedium
                            color: Theme.highlightColor
                            truncationMode: TruncationMode.Fade
                        }

                        Label {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: modelData.label
                            font.pixelSize: Theme.fontSizeExtraSmall
                            color: Theme.secondaryHighlightColor
                        }
                    }
                }
            }
        }

        VerticalScrollDecorator {}
    }
}
