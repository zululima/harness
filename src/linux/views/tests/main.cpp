#include <gtest/gtest.h>

#include <QApplication>
#include <QIcon>
#include <QQmlExtensionPlugin>
#include <QQuickStyle>
#include <QQuickWindow>

Q_IMPORT_QML_PLUGIN(Harness_ModelsPlugin)
Q_IMPORT_QML_PLUGIN(Harness_ViewsPlugin)

// The window is drawn in memory and never on a screen, whatever the environment says.
int main(int argc, char** argv) {
    qputenv("QT_QPA_PLATFORM", "offscreen");
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    // The offscreen platform loads no platform theme, so the style and the icons Plasma
    // would give are named here.
    if (qEnvironmentVariableIsEmpty("QT_QUICK_CONTROLS_STYLE"))
        QQuickStyle::setStyle("org.kde.desktop");
    QApplication app(argc, argv);
    if (QIcon::themeName().isEmpty() || QIcon::themeName() == "hicolor")
        QIcon::setThemeName("breeze");
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}
