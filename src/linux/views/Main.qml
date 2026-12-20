pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import Harness.Models

QQC2.ApplicationWindow {
    id: window

    required property Store store

    width: 1040
    height: 700
    minimumWidth: 640
    minimumHeight: 420
    visible: true
    title: store.selectedChat.title ?? "Harness"
    color: Kirigami.Theme.backgroundColor

    QQC2.SplitView {
        anchors.fill: parent

        Sidebar {
            store: window.store
            QQC2.SplitView.preferredWidth: Kirigami.Units.gridUnit * 14
            QQC2.SplitView.minimumWidth: Kirigami.Units.gridUnit * 10
            QQC2.SplitView.maximumWidth: Kirigami.Units.gridUnit * 26
        }

        ColumnLayout {
            spacing: 0
            QQC2.SplitView.fillWidth: true
            QQC2.SplitView.minimumWidth: Kirigami.Units.gridUnit * 18

            Kirigami.InlineMessage {
                objectName: "link"
                Layout.fillWidth: true
                position: Kirigami.InlineMessage.Position.Header
                type: Kirigami.MessageType.Warning
                visible: !window.store.connected
                text: window.store.linkText
            }

            Loader {
                Layout.fillWidth: true
                Layout.fillHeight: true
                sourceComponent: window.store.selected === "" ? newChat : chat
            }
        }
    }

    Component {
        id: newChat

        NewChatView {
            store: window.store
        }
    }

    Component {
        id: chat

        ChatView {
            store: window.store
            chatId: window.store.selected
        }
    }

    Kirigami.PromptDialog {
        id: failure

        objectName: "failure"
        title: "Harness"
        subtitle: window.store.failure
        standardButtons: Kirigami.Dialog.Ok
        onClosed: window.store.failure = ""
    }

    Connections {
        target: window.store

        function onFailureChanged() {
            if (window.store.failure !== "")
                failure.open();
        }
    }
}
