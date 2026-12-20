pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

// Text in the fixed-width font on a tinted box: code, a command or a file's content.
Rectangle {
    id: root

    property string text
    property bool selectable: true
    // 0 shows every line.
    property int maximumLines: 0
    readonly property string shown: maximumLines > 0 ? text.split("\n").slice(0, maximumLines).join("\n") : text

    implicitHeight: (root.selectable ? chosen.height : plain.height) + Kirigami.Units.largeSpacing * 1.5
    radius: Kirigami.Units.cornerRadius
    color: Kirigami.ColorUtils.tintWithAlpha(Kirigami.Theme.backgroundColor, Kirigami.Theme.textColor, 0.07)

    Kirigami.SelectableLabel {
        id: chosen

        visible: root.selectable
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.largeSpacing * 2
        text: root.shown
        textFormat: TextEdit.PlainText
        wrapMode: TextEdit.Wrap
        font: Kirigami.Theme.fixedWidthFont
    }

    QQC2.Label {
        id: plain

        visible: !root.selectable
        anchors.centerIn: parent
        width: parent.width - Kirigami.Units.largeSpacing * 2
        text: root.selectable ? "" : root.shown
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font: Kirigami.Theme.fixedWidthFont
    }
}
