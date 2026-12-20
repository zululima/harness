pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import Harness.Models

// The model, effort, permission mode and Chrome switch of one chat. They wrap onto a second
// line in a narrow window.
Flow {
    id: root

    required property Store store
    property string model
    property string effort
    property string mode
    property bool chrome
    // The chat's folder. Empty on the new chat form, which has a folder button of its own.
    property string folder

    signal picked(string key, var value)

    readonly property var modelChoices: {
        const list = [{value: "", name: "Default model"}].concat(root.store.models);
        if (root.model !== "" && !root.store.models.some(each => each.value === root.model))
            list.push({value: root.model, name: root.model});
        return list;
    }
    readonly property var effortChoices: {
        const known = root.store.models.find(each => each.value === root.model);
        const efforts = root.model === "" ? ["low", "medium", "high", "xhigh", "max"] : known ? known.efforts : [];
        const list = [{value: "", name: "Default effort"}].concat(efforts.map(each => ({value: each, name: each})));
        if (root.effort !== "" && !efforts.includes(root.effort))
            list.push({value: root.effort, name: root.effort});
        return list;
    }

    spacing: Kirigami.Units.smallSpacing

    component Choice: QQC2.ComboBox {
        property string chosen

        function sync() {
            currentIndex = Math.max(0, indexOfValue(chosen));
        }

        textRole: "name"
        valueRole: "value"
        onChosenChanged: sync()
        onCountChanged: sync()
        Component.onCompleted: sync()
    }

    Choice {
        objectName: "model"
        Accessible.name: "Model"
        model: root.modelChoices
        chosen: root.model
        onActivated: root.picked("model", currentValue)
    }

    Choice {
        objectName: "effort"
        Accessible.name: "Effort"
        model: root.effortChoices
        chosen: root.effort
        onActivated: root.picked("effort", currentValue)
    }

    Choice {
        objectName: "mode"
        Accessible.name: "Permission mode"
        model: root.store.modes
        chosen: root.mode
        onActivated: root.picked("mode", currentValue)
    }

    QQC2.Button {
        objectName: "chrome"
        text: "Chrome"
        checkable: true
        checked: root.chrome
        onClicked: {
            root.picked("chrome", checked);
            checked = Qt.binding(() => root.chrome);
        }
        QQC2.ToolTip.text: "Let Claude use Claude in Chrome on this computer"
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
    }

    Row {
        visible: root.folder !== ""
        height: folderName.implicitHeight + Kirigami.Units.smallSpacing * 2
        spacing: Kirigami.Units.smallSpacing
        opacity: 0.7

        Kirigami.Icon {
            anchors.verticalCenter: parent.verticalCenter
            source: "folder-symbolic"
            width: Kirigami.Units.iconSizes.small
            height: Kirigami.Units.iconSizes.small
        }

        QQC2.Label {
            id: folderName

            objectName: "chatFolder"
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Kirigami.Units.gridUnit * 14)
            text: root.folder
            elide: Text.ElideLeft
        }
    }
}
