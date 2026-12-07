import QtQuick
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents3

Item {
    id: root

    property int rowIndex: -1
    property string bulbName: ""
    property string ip: ""
    property string mac: ""
    property string customName: ""
    property bool online: false
    property bool isOn: false
    property int brightness: 100
    property int temperature: 0
    property bool temperatureExpanded: false
    property bool bulbBusy: false
    property bool renameBusy: false
    property bool controlsEnabled: true

    signal powerToggled(int index, bool on)
    signal brightnessCommitted(int index, int value)
    signal temperatureCommitted(int index, int value)
    signal temperatureToggleRequested(string mac)
    signal renameRequested(string mac, string currentName)

    function commitBrightness() {
        const committed = Math.round(brightnessSlider.value);
        if (committed !== root.brightness) {
            root.brightnessCommitted(root.rowIndex, committed);
        }
    }

    function commitTemperature() {
        const committed = Math.round(temperatureSlider.value);
        if (committed !== root.temperature) {
            root.temperatureCommitted(root.rowIndex, committed);
        }
    }

    function commitPreset(kelvin) {
        if (root.temperature !== kelvin) {
            root.temperatureCommitted(root.rowIndex, kelvin);
        }
    }

    width: ListView.view ? ListView.view.width : implicitWidth
    implicitHeight: content.implicitHeight + Kirigami.Units.smallSpacing * 2
    opacity: online ? 1 : 0.55

    ColumnLayout {
        id: content

        anchors.fill: parent
        anchors.margins: Kirigami.Units.smallSpacing
        spacing: 0

        RowLayout {
            id: mainRow

            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            PlasmaComponents3.Switch {
                id: powerSwitch

                Layout.alignment: Qt.AlignVCenter
                enabled: root.controlsEnabled && root.online && !root.bulbBusy
                onToggled: {
                    if (checked !== root.isOn) {
                        root.powerToggled(root.rowIndex, checked);
                    }
                }

                Binding {
                    target: powerSwitch
                    property: "checked"
                    value: root.isOn
                    restoreMode: Binding.RestoreBindingOrValue
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 0

                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    text: root.bulbName
                    font.bold: true
                    elide: Text.ElideRight
                }

                PlasmaComponents3.Label {
                    Layout.fillWidth: true
                    text: root.online ? root.ip : (root.ip ? root.ip + " · Offline" : "Offline")
                    color: root.online ? Kirigami.Theme.textColor : Kirigami.Theme.negativeTextColor
                    font: Kirigami.Theme.smallFont
                    elide: Text.ElideRight
                }
            }

            PlasmaComponents3.Slider {
                id: brightnessSlider
                objectName: "brightnessSlider"
                Accessible.name: "Brightness of " + root.bulbName

                Layout.alignment: Qt.AlignVCenter
                Layout.minimumWidth: Kirigami.Units.gridUnit * 4
                Layout.preferredWidth: Kirigami.Units.gridUnit * 5
                Layout.maximumWidth: Kirigami.Units.gridUnit * 7
                from: 1
                to: 100
                stepSize: 1
                enabled: root.controlsEnabled && root.online && root.isOn && !root.bulbBusy
                opacity: enabled ? 1 : 0.4
                onMoved: if (!brightnessSlider.pressed) commitBrightness()
                onPressedChanged: if (!brightnessSlider.pressed) commitBrightness()

                Binding {
                    target: brightnessSlider
                    property: "value"
                    value: root.brightness
                    when: !brightnessSlider.pressed
                    restoreMode: Binding.RestoreBindingOrValue
                }
            }

            PlasmaComponents3.Label {
                Layout.alignment: Qt.AlignVCenter
                Layout.minimumWidth: Kirigami.Units.gridUnit * 2
                horizontalAlignment: Text.AlignRight
                text: root.online && root.isOn ? Math.round(brightnessSlider.value) + " %" : "—"
                font: Kirigami.Theme.smallFont
                opacity: root.online && root.isOn ? 1 : 0.5
            }

            PlasmaComponents3.ToolButton {
                id: temperatureButton
                objectName: "temperatureButton"
                Layout.alignment: Qt.AlignVCenter
                visible: root.temperature > 0
                enabled: root.controlsEnabled && root.online && root.isOn && !root.bulbBusy
                icon.name: "temperature-normal-symbolic"
                text: "Color temperature"
                display: PlasmaComponents3.AbstractButton.IconOnly
                onClicked: root.temperatureToggleRequested(root.mac)

                PlasmaComponents3.ToolTip {
                    text: "Color temperature"
                    visible: temperatureButton.hovered
                }
            }

            PlasmaComponents3.ToolButton {
                id: renameButton
                objectName: "renameButton"

                Layout.alignment: Qt.AlignVCenter
                icon.name: "edit-rename"
                text: "Rename"
                display: PlasmaComponents3.AbstractButton.IconOnly
                enabled: root.mac.length > 0 && !root.renameBusy
                opacity: enabled ? 1 : 0.4
                onClicked: root.renameRequested(root.mac, root.customName)

                PlasmaComponents3.ToolTip {
                    text: "Rename"
                    visible: renameButton.hovered
                }
            }

            PlasmaComponents3.BusyIndicator {
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Kirigami.Units.iconSizes.small
                visible: root.bulbBusy
                running: visible
            }
        }

        ColumnLayout {
            id: temperatureSection
            objectName: "temperatureSection"
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.gridUnit * 3
            spacing: 0
            visible: root.temperatureExpanded && root.temperature > 0
                && root.online && root.isOn

            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents3.Slider {
                    id: temperatureSlider
                    objectName: "temperatureSlider"
                    Accessible.name: "Color temperature of " + root.bulbName
                    Layout.fillWidth: true
                    from: 2200
                    to: 6500
                    stepSize: 100
                    enabled: root.controlsEnabled && !root.bulbBusy
                    onMoved: if (!temperatureSlider.pressed) commitTemperature()
                    onPressedChanged: if (!temperatureSlider.pressed) commitTemperature()
                    background: Item {
                        x: temperatureSlider.leftPadding
                        y: temperatureSlider.topPadding + (temperatureSlider.availableHeight - height) / 2
                        width: temperatureSlider.availableWidth
                        height: Kirigami.Units.smallSpacing
                        Rectangle {
                            anchors.fill: parent
                            radius: height / 2
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: "#ff9a3c" }
                                GradientStop { position: 0.35; color: "#ffd6a5" }
                                GradientStop { position: 0.5; color: "#fff6e8" }
                                GradientStop { position: 0.7; color: "#d7e8ff" }
                                GradientStop { position: 1.0; color: "#9fc3ff" }
                            }
                        }
                    }
                    Binding {
                        target: temperatureSlider
                        property: "value"
                        value: root.temperature
                        when: !temperatureSlider.pressed
                        restoreMode: Binding.RestoreBindingOrValue
                    }
                }

                PlasmaComponents3.Label {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.minimumWidth: Kirigami.Units.gridUnit * 2
                    horizontalAlignment: Text.AlignRight
                    text: Math.round(temperatureSlider.value) + " K"
                    font: Kirigami.Theme.smallFont
                }
            }

            RowLayout {
                spacing: Kirigami.Units.smallSpacing
                PlasmaComponents3.ToolButton {
                    objectName: "temperaturePreset2700"
                    text: "Warm"
                    display: PlasmaComponents3.AbstractButton.TextOnly
                    font.bold: Math.abs(root.temperature - 2700) <= 100
                    enabled: root.controlsEnabled && !root.bulbBusy
                    onClicked: root.commitPreset(2700)
                    Accessible.name: "Warm light for " + root.bulbName
                }
                PlasmaComponents3.ToolButton {
                    objectName: "temperaturePreset4000"
                    text: "Neutral"
                    display: PlasmaComponents3.AbstractButton.TextOnly
                    font.bold: Math.abs(root.temperature - 4000) <= 100
                    enabled: root.controlsEnabled && !root.bulbBusy
                    onClicked: root.commitPreset(4000)
                    Accessible.name: "Neutral light for " + root.bulbName
                }
                PlasmaComponents3.ToolButton {
                    objectName: "temperaturePreset6500"
                    text: "Cool"
                    display: PlasmaComponents3.AbstractButton.TextOnly
                    font.bold: Math.abs(root.temperature - 6500) <= 100
                    enabled: root.controlsEnabled && !root.bulbBusy
                    onClicked: root.commitPreset(6500)
                    Accessible.name: "Cool light for " + root.bulbName
                }
            }
        }
    }
}
