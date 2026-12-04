#ifndef CLIENT_H
#define CLIENT_H

#include <QByteArray>
#include <QObject>

class QProcess;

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
    Q_INVOKABLE void setLoginServer(const QString &url);
    Q_INVOKABLE void applyLoginServer();
    Q_INVOKABLE void setExitNode(const QString &node);
    Q_INVOKABLE void unsetExitNode();

Q_SIGNALS:
    void loginRequest(QString url);
    void statusUpdate(bool isUp);

private:
    QProcess *m_cmd;
    QByteArray m_upOutput;
    bool m_loginRequested;

    void onUpReadyRead();
    void onUpFinished(int exitCode);
};

#endif // CLIENT_H
