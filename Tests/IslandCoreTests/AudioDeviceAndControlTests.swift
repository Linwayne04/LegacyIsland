import XCTest
@testable import IslandCore

final class AudioDeviceAndControlTests: XCTestCase {
    func testAudioDeviceSortingPlacesDefaultFirstThenTransportRank() {
        let speaker = AudioOutputDeviceItem(id: 10, name: "內建揚聲器", transport: .builtIn, isDefault: false)
        let airpods = AudioOutputDeviceItem(id: 20, name: "AirPods Pro", transport: .bluetooth, isDefault: false)
        let hdmi = AudioOutputDeviceItem(id: 30, name: "Dell Monitor", transport: .hdmi, isDefault: true)
        let usb = AudioOutputDeviceItem(id: 40, name: "USB DAC", transport: .usb, isDefault: false)

        let sorted = AudioDeviceSorter.sorted([usb, speaker, hdmi, airpods])
        XCTAssertEqual(sorted.map(\.id), [30, 20, 10, 40])
        XCTAssertEqual(airpods.transport.symbolName, "headphones")
        XCTAssertEqual(speaker.transport.symbolName, "laptopcomputer")
    }

    func testAudioAndMicControlCommandsValidAndCodable() throws {
        let audioCmd = IslandControlCommand(action: .toggleAudioOutputs)
        let micCmd = IslandControlCommand(action: .toggleMicMute)
        XCTAssertTrue(audioCmd.isValid)
        XCTAssertTrue(micCmd.isValid)

        let encoded = try JSONEncoder().encode(audioCmd)
        let decoded = try JSONDecoder().decode(IslandControlCommand.self, from: encoded)
        XCTAssertEqual(decoded, audioCmd)
    }

    func testAudioOutputsModePlacementGeometry() {
        let display = IslandDisplay(
            id: 1,
            visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 785),
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 810),
            notch: nil
        )
        let expanded = IslandPlacement.topCenteredLayout(in: display, expanded: true, mode: .audioOutputs)
        XCTAssertEqual(expanded?.frame.width, 332)
        XCTAssertEqual(expanded?.frame.height, 194)
    }
}
