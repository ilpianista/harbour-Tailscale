#ifndef CLIENT_H
#define CLIENT_H

#include <QByteArray>
#include <QObject>

class QProcess;
class QUrl;

class Client : public QObject
{
    Q_OBJECT
public:
    explicit Client(QObject *parent = nullptr);
    virtual ~Client();

    Q_INVOKABLE void down();
    Q_INVOKABLE QString getStatus() const;
    Q_INVOKABLE bool isUp() const;
    Q_INVOKABLE QString getVersion() const;
    Q_INVOKABLE void up();
    Q_INVOKABLE bool acceptRoutes() const;
    Q_INVOKABLE void setAcceptRoutes(bool enabled);
    Q_INVOKABLE void applyAcceptRoutes();
    Q_INVOKABLE QString loginServer() const;
    Q_INVOKABLE bool isValidLoginServer(const QString &url) const;
    Q_INVOKABLE bool setLoginServer(const QString &url);
    Q_INVOKABLE void applyLoginServer();
    Q_INVOKABLE void setExitNode(const QString &node);
    Q_INVOKABLE void unsetExitNode();
    Q_INVOKABLE bool startPing(const QString &ip);
    Q_INVOKABLE void stopPing();

Q_SIGNALS:
    void loginRequest(QString url);
    void statusUpdate(bool isUp);
    // via: "direct", "derp" or "peer-relay"; detail: endpoint or region
    void pingReply(double latencyMs, const QString &via, const QString &detail);
    void pingTimeout();
    void pingStopped(const QString &error);

private:
    struct NodeLogin
    {
        bool loggedIn = false;
        QString controlUrl;
    };

    NodeLogin nodeLogin() const;

    QProcess *m_cmd;
    QProcess *m_ping;
    QByteArray m_pingOutput;
    QString m_pingError;
    QByteArray m_upOutput;
    bool m_loginRequested;

    bool isTrustedLoginUrl(const QUrl &url) const;
    void onUpReadyRead();
    void onUpFinished(int exitCode);
    void onPingReadyRead();
    void onPingFinished(int exitCode);
};

#endif // CLIENT_H
