import AltSign
import XCTest
@testable import WorkTracker

final class IPASigningDeviceRegistrationTests: XCTestCase {
    private let udid = "00008101-001A2BCD3EF45678"

    func testListedIPadDoesNotRegisterAgain() async throws {
        let device = try XCTUnwrap(ALTDevice(responseDictionary: [
            "name": "Test iPad",
            "deviceNumber": " 00008101001a2bcd3ef45678\n",
            "deviceClass": "iPad"
        ]))
        XCTAssertEqual(device.type, .iPad)
        try await IPASigningService.ensureDeviceRegistered(udid: udid, fetchDevices: { [device] }, registerDevice: {
            XCTFail("An existing device should not be registered again.")
        }, onProgress: { _ in })
    }

    func testAppleDuplicateRegistrationContinuesAfterListMiss() async throws {
        let duplicate = NSError(domain: ALTAppleAPIErrorDomain, code: ALTAppleAPIError.deviceAlreadyRegistered.rawValue)
        var attempted = false
        try await IPASigningService.ensureDeviceRegistered(udid: udid, fetchDevices: { [] }, registerDevice: {
            attempted = true
            throw duplicate
        }, onProgress: { _ in })
        XCTAssertTrue(attempted)
    }

    func testOtherRegistrationErrorsAreStillPropagated() async {
        let errors = [
            NSError(domain: ALTAppleAPIErrorDomain, code: ALTAppleAPIError.invalidDeviceID.rawValue),
            NSError(domain: NSURLErrorDomain, code: ALTAppleAPIError.deviceAlreadyRegistered.rawValue)
        ]
        for expected in errors {
            do {
                try await IPASigningService.ensureDeviceRegistered(udid: udid, fetchDevices: { [] }, registerDevice: {
                    throw expected
                }, onProgress: { _ in })
                XCTFail("Unexpected registration errors must not allow signing to proceed.")
            } catch let actual as NSError {
                XCTAssertEqual(actual, expected)
            }
        }
    }
}
