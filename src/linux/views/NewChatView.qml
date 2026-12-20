pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Dialogs
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import Harness.Models

// A new chat: its folder, its first message and its options, kept for the next new chat.
Item {
    id: root

    required property Store store
    property string cwd: store.choice("cwd") ?? ""
    property string model: store.choice("model") ?? ""
    property string effort: store.choice("effort") ?? ""
    property string mode: store.choice("mode") ?? ""
    property bool chrome: String(store.choice("chrome")) === "true"
    readonly property string folder: cwd !== "" ? cwd : store.home

    function choose(key: string, value: var) {
        root[key] = value;
        root.store.setChoice(key, value);
    }

    ColumnLayout {
        width: Math.min(parent.width - Kirigami.Units.gridUnit * 3, Kirigami.Units.gridUnit * 42)
        x: (parent.width - width) / 2
        y: Math.max(Kirigami.Units.gridUnit, (parent.height - height) / 3)
        spacing: Kirigami.Units.largeSpacing

        Kirigami.Heading {
            Layout.alignment: Qt.AlignHCenter
            level: 1
            text: "New chat"
        }

        QQC2.Button {
            id: folderButton

            objectName: "folder"
            Layout.alignment: Qt.AlignHCenter
            icon.name: "folder"
            text: root.store.shortFolder(root.folder)
            onClicked: folders.popup(folderButton, 0, folderButton.height)
            QQC2.ToolTip.text: "The folder Claude Code works in"
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay

            QQC2.Menu {
                id: folders

                Instantiator {
                    model: root.store.recentFolders

                    delegate: QQC2.MenuItem {
                        required property string modelData

                        text: root.store.shortFolder(modelData)
                        onTriggered: root.choose("cwd", modelData)
                    }

                    onObjectAdded: (index, object) => folders.insertItem(index, object)
                    onObjectRemoved: (index, object) => folders.removeItem(object)
                }

                QQC2.MenuSeparator {}

                QQC2.MenuItem {
                    icon.name: "user-home"
                    text: "Home folder"
                    onTriggered: root.choose("cwd", root.store.home)
                }

                QQC2.MenuItem {
                    icon.name: "folder-open"
                    text: "Choose a folder..."
                    onTriggered: dialog.open()
                }
            }
        }

        Composer {
            id: composer

            Layout.fillWidth: true
            onSend: {
                const text = composer.text;
                composer.text = "";
                root.store.create(root.folder, root.model, root.effort, root.mode, root.chrome, text);
            }
        }

        OptionsBar {
            Layout.fillWidth: true
            store: root.store
            model: root.model
            effort: root.effort
            mode: root.mode
            chrome: root.chrome
            onPicked: (key, value) => root.choose(key, value)
        }
    }

    FolderDialog {
        id: dialog

        currentFolder: root.store.folderAddress(root.folder)
        onAccepted: root.choose("cwd", root.store.localPath(selectedFolder))
    }
}
