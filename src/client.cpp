/*
  The MIT License (MIT)

  Copyright (c) 2022 Andrea Scarpino <andrea@scarpino.dev>

  Permission is hereby granted, free of charge, to any person obtaining a copy
  of this software and associated documentation files (the "Software"), to deal
  in the Software without restriction, including without limitation the rights
  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
  copies of the Software, and to permit persons to whom the Software is
  furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all
  copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
  SOFTWARE.
*/

#include "client.h"

#include <QDir>
#include <QHostAddress>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QRegularExpression>
#include <QRegularExpressionMatch>
#include <QSettings>
#include <QStandardPaths>
#include <QUrl>

namespace {

QString settingsFilePath()
{
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::AppConfigLocation);
    QDir().mkpath(dir);
    return dir + QStringLiteral("/settings.conf");
}

const QString LoginServerKey = QStringLiteral("loginServer");

// Tailscale's own control server under its various names ("" = default).
QString normalizedControlUrl(const QString &url)
{
    QString normalized = url.trimmed();
    while (normalized.endsWith(QLatin1Char('/'))) {
        normalized.chop(1);
    }
    if (normalized.isEmpty() || normalized == QLatin1String("https://controlplane.tailscale.com")
        || normalized == QLatin1String("https://login.tailscale.com")) {
        return QString();
    }
    return normalized;
}

} // namespace

Client::Client(QObject *parent)
    : QObject(parent)
    , m_cmd(0)
    , m_ping(0)
    , m_loginRequested(false)
{}

Client::~Client()
{
    stopPing();
}

QString Client::getStatus() const
{
    QProcess cmd;
    // JSON output instead of the human-readable table: peer-controlled
    // host names may contain anything, so don't parse them out of columns.
    cmd.start(QStringLiteral("/usr/bin/tailscale"),
              QStringList() << QStringLiteral("status") << QStringLiteral("--json"));
    cmd.waitForFinished();

    return QString::fromUtf8(cmd.readAllStandardOutput());
}

void Client::up()
{
    if (m_cmd) {
        // A "tailscale up" is already running (e.g. waiting for login).
        return;
    }

    QSettings settings(settingsFilePath(), QSettings::IniFormat);
    const QString server = settings.value(LoginServerKey).toString().trimmed();
    const bool acceptRoutes = settings.value(QStringLiteral("acceptRoutes"), false).toBool();

    // Ask tailscaled which control server it is logged in to, rather than
    // trusting what this app last saw: a login that completes after the app
    // was closed (e.g. while approving the node on the Headscale server) is
    // still a valid login and must not be thrown away.
    const NodeLogin current = nodeLogin();

    QStringList args;
    if (current.loggedIn && normalizedControlUrl(current.controlUrl) == normalizedControlUrl(server)) {
        // A bare "tailscale up" just brings the network up again, keeping
        // the node key and every stored preference (exit node, shields-up...).
        args << QStringLiteral("up");
    } else {
        if (current.loggedIn) {
            // The node key belongs to another control server: log out, then
            // "tailscale login" authenticates against the new one.
            QProcess logout;
            logout.start(QStringLiteral("/usr/bin/tailscale"), QStringList("logout"));
            logout.waitForFinished();

            Q_EMIT statusUpdate(false);
        }

        args << QStringLiteral("login")
             << (acceptRoutes ? QStringLiteral("--accept-routes")
                              : QStringLiteral("--accept-routes=false"));
        if (!server.isEmpty()) {
            args << QStringLiteral("--login-server=%1").arg(server);
        }
    }

    m_upOutput.clear();
    m_loginRequested = false;

    m_cmd = new QProcess(this);
    m_cmd->setProcessChannelMode(QProcess::MergedChannels);

    connect(m_cmd, (void (QProcess::*)(int)) &QProcess::finished, this, &Client::onUpFinished);
    connect(m_cmd, &QProcess::readyReadStandardOutput, this, &Client::onUpReadyRead);

    m_cmd->start(QStringLiteral("/usr/bin/tailscale"), args);
}

void Client::onUpFinished(int exitCode)
{
    if (exitCode == 0) {
        Q_EMIT statusUpdate(true);
    }
    m_cmd->deleteLater();
    m_cmd = 0;
    m_upOutput.clear();
}

void Client::onUpReadyRead()
{
    // Tailscale prints https://login.tailscale.com/a/<id>, Headscale prints
    // https://<host>/register/<key> (older releases: /register?key=<key>).
    // Require trailing whitespace so a URL split across reads is not
    // reported truncated.
    static const QRegularExpression regexp(
        QStringLiteral("To authenticate, visit:\\s*(https?://\\S+)\\s"));

    m_upOutput.append(m_cmd->readAllStandardOutput());
    if (m_loginRequested) {
        return;
    }

    const QRegularExpressionMatch match = regexp.match(QString::fromUtf8(m_upOutput));
    if (match.hasMatch()) {
        m_loginRequested = true;
        const QUrl url(match.captured(1), QUrl::StrictMode);
        if (isTrustedLoginUrl(url)) {
            Q_EMIT loginRequest(url.toString(QUrl::FullyEncoded));
        }
    }
}

void Client::down()
{
    QProcess cmd;
    cmd.start(QStringLiteral("/usr/bin/tailscale"), QStringList("down"));
    cmd.waitForFinished();

    Q_EMIT statusUpdate(false);
}

bool Client::isUp() const
{
    QProcess cmd;
    cmd.start(QStringLiteral("/usr/bin/tailscale"), QStringList("status"));
    cmd.waitForFinished();

    return cmd.exitCode() == 0;
}

QString Client::getVersion() const
{
    QProcess cmd;
    cmd.start(QStringLiteral("/usr/bin/tailscale"), QStringList("version"));
    cmd.waitForFinished();

    return cmd.readAllStandardOutput();
}

bool Client::acceptRoutes() const
{
    QSettings settings(settingsFilePath(), QSettings::IniFormat);
    return settings.value(QStringLiteral("acceptRoutes"), false).toBool();
}

void Client::setAcceptRoutes(bool enabled)
{
    QSettings settings(settingsFilePath(), QSettings::IniFormat);
    settings.setValue(QStringLiteral("acceptRoutes"), enabled);
}

void Client::applyAcceptRoutes()
{
    QSettings settings(settingsFilePath(), QSettings::IniFormat);
    const bool enabled = settings.value(QStringLiteral("acceptRoutes"), false).toBool();

    QProcess cmd;
    cmd.start(QStringLiteral("/usr/bin/tailscale"),
              QStringList() << QStringLiteral("set")
                            << (enabled ? QStringLiteral("--accept-routes")
                                        : QStringLiteral("--accept-routes=false")));
    cmd.waitForFinished();
}

void Client::setExitNode(const QString &node)
{
    QProcess cmd;
    cmd.start(QStringLiteral("/usr/bin/tailscale"),
              QStringList() << QStringLiteral("set") << QStringLiteral("--exit-node=%1").arg(node));
    cmd.waitForFinished();
}

void Client::unsetExitNode()
{
    QProcess cmd;
    cmd.start(QStringLiteral("/usr/bin/tailscale"),
              QStringList() << QStringLiteral("set") << QStringLiteral("--exit-node="));
    cmd.waitForFinished();
}

QString Client::loginServer() const
{
    QSettings settings(settingsFilePath(), QSettings::IniFormat);
    return settings.value(LoginServerKey).toString().trimmed();
}

bool Client::isTrustedLoginUrl(const QUrl &url) const
{
    // Only hand the browser a login page served by the control server the
    // user chose (or Tailscale's own when none is set).
    if (!url.isValid() || !url.userInfo().isEmpty()) {
        return false;
    }

    const QString server = loginServer();
    if (server.isEmpty()) {
        return url.scheme() == QLatin1String("https")
               && (url.host() == QLatin1String("login.tailscale.com")
                   || url.host() == QLatin1String("controlplane.tailscale.com"));
    }

    const QUrl serverUrl(server);
    return url.scheme() == serverUrl.scheme() && url.host() == serverUrl.host()
           && url.port(-1) == serverUrl.port(-1);
}

bool Client::isValidLoginServer(const QString &url) const
{
    const QString trimmed = url.trimmed();
    if (trimmed.isEmpty()) {
        return true; // default Tailscale control server
    }

    // The control server decides which peers, routes and DNS settings the
    // node trusts, so require TLS. Plain http is only allowed for a server
    // on this very device.
    const QUrl parsed(trimmed, QUrl::StrictMode);
    if (!parsed.isValid() || parsed.host().isEmpty() || !parsed.userInfo().isEmpty()) {
        return false;
    }
    if (parsed.scheme() == QLatin1String("https")) {
        return true;
    }
    return parsed.scheme() == QLatin1String("http")
           && (parsed.host() == QLatin1String("localhost")
               || parsed.host() == QLatin1String("127.0.0.1")
               || parsed.host() == QLatin1String("::1"));
}

bool Client::setLoginServer(const QString &url)
{
    if (!isValidLoginServer(url)) {
        return false;
    }

    QSettings settings(settingsFilePath(), QSettings::IniFormat);
    settings.setValue(LoginServerKey, url.trimmed());
    return true;
}

Client::NodeLogin Client::nodeLogin() const
{
    NodeLogin login;

    QProcess cmd;
    cmd.start(QStringLiteral("/usr/bin/tailscale"),
              QStringList() << QStringLiteral("debug") << QStringLiteral("prefs"));
    cmd.waitForFinished();
    if (cmd.exitStatus() != QProcess::NormalExit || cmd.exitCode() != 0) {
        return login;
    }

    const QJsonObject prefs = QJsonDocument::fromJson(cmd.readAllStandardOutput()).object();
    const QJsonObject persist = prefs.value(QStringLiteral("Config")).toObject();
    login.controlUrl = prefs.value(QStringLiteral("ControlURL")).toString();
    // LoggedOut is set by "tailscale logout"; a profile that never finished
    // logging in has neither a node ID nor a user profile.
    const bool hasNodeId = !persist.value(QStringLiteral("NodeID")).toString().isEmpty();
    const bool hasUser = !persist.value(QStringLiteral("UserProfile"))
                              .toObject()
                              .value(QStringLiteral("LoginName"))
                              .toString()
                              .isEmpty();
    login.loggedIn = !prefs.value(QStringLiteral("LoggedOut")).toBool() && (hasNodeId || hasUser);
    return login;
}

void Client::applyLoginServer()
{
    // When down, the next up() picks up the new server by itself.
    if (m_cmd || !isUp()) {
        return;
    }

    const NodeLogin current = nodeLogin();
    if (current.loggedIn && normalizedControlUrl(current.controlUrl) == normalizedControlUrl(loginServer())) {
        return;
    }

    up();
}

namespace {

// Parses a Go time.Duration as printed by "tailscale ping" ("42ms",
// "1.234s", "850µs", "0s") into milliseconds; returns -1 if unknown.
double durationToMs(const QString &text)
{
    static const QRegularExpression re(QStringLiteral("^([0-9.]+)(ns|us|\u00b5s|\u03bcs|ms|s|m)$"));
    const QRegularExpressionMatch match = re.match(text);
    if (!match.hasMatch()) {
        return -1;
    }
    bool ok = false;
    const double value = match.captured(1).toDouble(&ok);
    if (!ok) {
        return -1;
    }
    const QString unit = match.captured(2);
    if (unit == QLatin1String("ns")) {
        return value / 1000000.0;
    }
    if (unit == QLatin1String("ms")) {
        return value;
    }
    if (unit == QLatin1String("s")) {
        return value * 1000.0;
    }
    if (unit == QLatin1String("m")) {
        return value * 60000.0;
    }
    return value / 1000.0; // micro seconds
}

} // namespace

bool Client::startPing(const QString &ip)
{
    stopPing();

    // Only ever pass a literal Tailscale IP: never something that could be
    // read as a command line flag.
    const QHostAddress address(ip);
    if (address.isNull()) {
        return false;
    }

    m_pingOutput.clear();
    m_ping = new QProcess(this);
    m_ping->setProcessChannelMode(QProcess::MergedChannels);

    connect(m_ping, &QProcess::readyReadStandardOutput, this, &Client::onPingReadyRead);
    connect(m_ping, (void (QProcess::*)(int)) &QProcess::finished, this, &Client::onPingFinished);

    // Ping forever (one per second, as the CLI does), and keep going after
    // a direct path is found so the history shows it.
    m_ping->start(QStringLiteral("/usr/bin/tailscale"),
                  QStringList() << QStringLiteral("ping") << QStringLiteral("--c=0")
                                << QStringLiteral("--until-direct=false")
                                << QStringLiteral("--timeout=2s") << address.toString());
    return true;
}

void Client::stopPing()
{
    if (!m_ping) {
        return;
    }

    QProcess *ping = m_ping;
    m_ping = 0;
    ping->disconnect(this);
    ping->kill();
    ping->waitForFinished(1000);
    ping->deleteLater();
    m_pingOutput.clear();
}

void Client::onPingReadyRead()
{
    // pong from <name> (<ip>[, <port>]) via <endpoint|DERP(xx)|peer-relay(..)> in <duration>
    static const QRegularExpression pongRe(
        QStringLiteral("^pong from .* via (\\S+) in (\\S+)$"));
    static const QRegularExpression timeoutRe(QStringLiteral("^ping \".*\" timed out$"));
    static const QRegularExpression derpRe(QStringLiteral("^DERP\\((.*)\\)$"));
    static const QRegularExpression relayRe(QStringLiteral("^peer-relay\\((.*)\\)$"));

    if (!m_ping) {
        return;
    }
    m_pingOutput.append(m_ping->readAllStandardOutput());

    int newline;
    while ((newline = m_pingOutput.indexOf('\n')) >= 0) {
        const QString line = QString::fromUtf8(m_pingOutput.left(newline)).trimmed();
        m_pingOutput.remove(0, newline + 1);

        const QRegularExpressionMatch pong = pongRe.match(line);
        if (pong.hasMatch()) {
            const QString via = pong.captured(1);
            const double ms = durationToMs(pong.captured(2));
            if (ms < 0) {
                continue;
            }
            const QRegularExpressionMatch derp = derpRe.match(via);
            const QRegularExpressionMatch relay = relayRe.match(via);
            if (derp.hasMatch()) {
                Q_EMIT pingReply(ms, QStringLiteral("derp"), derp.captured(1));
            } else if (relay.hasMatch()) {
                Q_EMIT pingReply(ms, QStringLiteral("peer-relay"), relay.captured(1));
            } else {
                Q_EMIT pingReply(ms, QStringLiteral("direct"), via);
            }
        } else if (timeoutRe.match(line).hasMatch()) {
            Q_EMIT pingTimeout();
        } else if (!line.isEmpty()) {
            m_pingError = line;
        }
    }
}

void Client::onPingFinished(int exitCode)
{
    if (!m_ping) {
        return;
    }
    onPingReadyRead();

    const QString error = exitCode == 0 ? QString() : m_pingError;
    m_ping->deleteLater();
    m_ping = 0;
    m_pingOutput.clear();
    m_pingError.clear();

    Q_EMIT pingStopped(error);
}
