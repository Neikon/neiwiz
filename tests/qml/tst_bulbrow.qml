import QtQuick
import QtTest
import "../../plasmoid/contents/ui" as NeiWiz

TestCase {
    name: "BulbRow"
    id: testCase
    when: windowShown
    visible: true

    Component {
        id: rowComponent
        NeiWiz.BulbRow {
            rowIndex: 3
            bulbName: "Bulb EEFF"
            mac: "aabbccddeeff"
            customName: "Despacho"
            online: true
        }
    }

    Component { id: spyComponent; SignalSpy { signalName: "renameRequested" } }
    Component { id: brightnessSpyComponent; SignalSpy { signalName: "brightnessCommitted" } }
    Component { id: temperatureSpyComponent; SignalSpy { signalName: "temperatureCommitted" } }
    Component { id: temperatureToggleSpyComponent; SignalSpy { signalName: "temperatureToggleRequested" } }

    function test_rename_button_emits_mac() {
        let row = createTemporaryObject(rowComponent, testCase)
        verify(row)
        let button = findChild(row, "renameButton")
        verify(button)
        let spy = spyComponent.createObject(testCase, {target: row})
        verify(spy.valid)
        button.clicked()
        compare(spy.count, 1)
        compare(spy.signalArguments[0][0], "aabbccddeeff")
        compare(spy.signalArguments[0][1], "Despacho")
    }

    function test_moved_commits_without_press() {
        let row = createTemporaryObject(rowComponent, testCase)
        verify(row)
        let slider = findChild(row, "brightnessSlider")
        verify(slider)
        let spy = brightnessSpyComponent.createObject(testCase, {target: row})
        verify(spy.valid)
        slider.value = 51
        slider.moved()
        compare(spy.count, 1)
        compare(spy.signalArguments[0][0], 3)
        compare(spy.signalArguments[0][1], 51)
    }

    function test_slider_has_accessible_name() {
        let row = createTemporaryObject(rowComponent, testCase)
        let slider = findChild(row, "brightnessSlider")
        verify(slider)
        compare(slider.Accessible.name, "Brightness of Bulb EEFF")
    }

    function test_pending_rename_disables_rename_button() {
        const row = createTemporaryObject(rowComponent, testCase)
        const button = findChild(row, "renameButton")
        verify(button.enabled)
        row.renameBusy = true
        verify(!button.enabled)
        row.renameBusy = false
        verify(button.enabled)
    }

    function test_temperature_button_hidden_without_support() {
        const row = createTemporaryObject(rowComponent, testCase)
        compare(findChild(row, "temperatureButton").visible, false)
    }

    function test_temperature_button_asks_for_toggle() {
        const row = createTemporaryObject(rowComponent, testCase,
            {temperature: 2700, isOn: true})
        const button = findChild(row, "temperatureButton")
        verify(button.visible)
        const spy = temperatureToggleSpyComponent.createObject(testCase, {target: row})
        button.clicked()
        compare(spy.count, 1)
        compare(spy.signalArguments[0][0], "aabbccddeeff")
    }

    function test_temperature_slider_commits_on_release() {
        const row = createTemporaryObject(rowComponent, testCase,
            {temperature: 2700, temperatureExpanded: true, isOn: true, width: 400})
        const slider = findChild(row, "temperatureSlider")
        verify(slider)
        verify(slider.visible)
        const spy = temperatureSpyComponent.createObject(testCase, {target: row})
        mousePress(slider, slider.width * 0.2, slider.height / 2)
        verify(slider.pressed)
        mouseMove(slider, slider.width * 0.6, slider.height / 2)
        mouseMove(slider, slider.width * 0.9, slider.height / 2)
        compare(spy.count, 0)
        mouseRelease(slider, slider.width * 0.9, slider.height / 2)
        compare(spy.count, 1)
        compare(spy.signalArguments[0][0], 3)
        verify(spy.signalArguments[0][1] > 2700)
    }

    function test_temperature_unchanged_value_sends_nothing() {
        const row = createTemporaryObject(rowComponent, testCase,
            {temperature: 2700, temperatureExpanded: true, isOn: true})
        const spy = temperatureSpyComponent.createObject(testCase, {target: row})
        row.commitTemperature()
        row.commitPreset(2700)
        compare(spy.count, 0)
    }

    function test_temperature_preset_commits_once() {
        const row = createTemporaryObject(rowComponent, testCase,
            {temperature: 4000, temperatureExpanded: true, isOn: true})
        const warm = findChild(row, "temperaturePreset2700")
        verify(warm)
        const spy = temperatureSpyComponent.createObject(testCase, {target: row})
        warm.clicked()
        compare(spy.count, 1)
        compare(spy.signalArguments[0][0], 3)
        compare(spy.signalArguments[0][1], 2700)
    }

    function test_temperature_slider_has_accessible_name() {
        const row = createTemporaryObject(rowComponent, testCase,
            {temperature: 2700, temperatureExpanded: true, isOn: true})
        compare(findChild(row, "temperatureSlider").Accessible.name,
            "Color temperature of Bulb EEFF")
    }

    function test_temperature_section_hidden_when_off() {
        const row = createTemporaryObject(rowComponent, testCase,
            {temperature: 2700, temperatureExpanded: true, isOn: false})
        compare(findChild(row, "temperatureSection").visible, false)
        compare(findChild(row, "temperatureButton").enabled, false)
    }
}
