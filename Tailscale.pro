TARGET = harbour-tailscale

CONFIG += sailfishapp
QT += network

SOURCES += \
    src/client.cpp \
    src/main.cpp

OTHER_FILES += \
    qml/cover/CoverPage.qml \
    qml/pages/DevicePage.qml \
    qml/pages/MainPage.qml \
    qml/pages/SettingsPage.qml \
    qml/Tailscale.qml \
    harbour-tailscale.desktop \
    rpm/harbour-tailscale.changes \
    rpm/harbour-tailscale.spec \
    rpm/tailscaled.defaults \
    rpm/tailscaled.service \
    rpm/tailscale.sha256 \
    translations/*.ts

CONFIG += sailfishapp_i18n
TRANSLATIONS += \
    translations/harbour-tailscale-es.ts \
    translations/harbour-tailscale-et.ts \
    translations/harbour-tailscale-it.ts \
    translations/harbour-tailscale-nb.ts \
    translations/harbour-tailscale-nl.ts \
    translations/harbour-tailscale-ru.ts \
    translations/harbour-tailscale-ta.ts \
    translations/harbour-tailscale-tr.ts \
    translations/harbour-tailscale-zh_Hans.ts

HEADERS += \
    src/client.h
