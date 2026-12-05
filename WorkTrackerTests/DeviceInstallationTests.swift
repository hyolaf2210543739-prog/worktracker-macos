import XCTest
@testable import WorkTracker

final class DeviceInstallationTests: XCTestCase {
    func testAutomaticInstallFollowsFreshConnectionAfterUSBUnplug() {
        let wifi = DeviceDetector.Device(udid: "TARGET", connection: .wifi)
        XCTAssertEqual(DeviceInstaller.resolveConnection(udid: "TARGET", transport: .automatic, devices: [wifi]), .wifi)
        XCTAssertNil(DeviceInstaller.resolveConnection(udid: "TARGET", transport: .usb, devices: [wifi]))
        XCTAssertNil(DeviceInstaller.resolveConnection(udid: "OTHER", transport: .automatic, devices: [wifi]))
    }
    func testExplicitWiFiDoesNotSilentlyInstallOverUSB() {
        let usb = DeviceDetector.Device(udid: "TARGET", connection: .usb)
        let wifi = DeviceDetector.Device(udid: "TARGET", connection: .wifi)
        XCTAssertEqual(DeviceInstaller.resolveConnection(udid: "TARGET", transport: .automatic, devices: [wifi, usb]), .usb)
        XCTAssertEqual(DeviceInstaller.resolveConnection(udid: "TARGET", transport: .wifi, devices: [wifi, usb]), .wifi)
        XCTAssertNil(DeviceInstaller.resolveConnection(udid: "TARGET", transport: .wifi, devices: [usb]))
    }
    func testDiscoveryNeverTreatsErrorMessagesAsUDIDs() {
        let current = "00008150-0016102E2EF0401C"
        let old = String(repeating: "a", count: 40)
        XCTAssertEqual(DeviceDetector.parseUDIDs("\(current)\nERROR: cannot connect\n\(old)\n"), [current, old])
    }
    func testRunnerCapturesCarriageReturnProgressAndFinalTail() {
        let result = DeviceCommandRunner.run(path: "/usr/bin/printf", arguments: ["准备\\rInstall: Installing (50%%)\\rInstall: Complete"])
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.lines, ["准备", "Install: Installing (50%)", "Install: Complete"])
        XCTAssertTrue(DeviceInstaller.hasCompletionConfirmation(result.lines))
        XCTAssertFalse(DeviceInstaller.hasCompletionConfirmation(["Uploading IPA", "Install: Installing (90%)"]))
    }
    func testProbeTimeoutTerminatesOnlyItsOwnChild() {
        let result = DeviceCommandRunner.run(path: "/bin/sleep", arguments: ["10"], timeout: 0.1)
        XCTAssertTrue(result.timedOut)
        XCTAssertFalse(result.succeeded)
    }
    func testCancellationBeforeStartDoesNotRunCommand() {
        let cancellation = DeviceOperationCancellation()
        cancellation.cancel()
        let result = DeviceCommandRunner.run(path: "/usr/bin/printf", arguments: ["unexpected"], cancellation: cancellation)
        XCTAssertTrue(result.cancelled)
        XCTAssertTrue(result.lines.isEmpty)
    }
}
