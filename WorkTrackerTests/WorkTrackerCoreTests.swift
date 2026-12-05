import XCTest
@testable import WorkTracker

final class WorkTrackerCoreTests: XCTestCase {
    func testDailyLogTotalMinutes() {
        let log = DailyServiceLog(
            date: "2026-09-19",
            serviceMinutes: 120,
            afterSalesMinutes: 30,
            storeSupportMinutes: 45
        )

        XCTAssertEqual(log.totalMinutes, 195)
    }

    func testAdjustedServiceMinutesUsesPerCategoryValuesWhenCappingIsEnabled() {
        let log = DailyServiceLog(
            date: "2026-09-19",
            serviceMinutes: 300,
            publicClassMinutes: 45,
            privateClassMinutes: 60,
            quickStartMinutes: 30,
            onlineConsultMinutes: 15,
            inStoreConsultMinutes: 20
        )

        XCTAssertEqual(log.adjustedServiceMinutes(isCappingEnabled: false), 300)
        XCTAssertEqual(log.adjustedServiceMinutes(isCappingEnabled: true), 170)
    }

    func testWeeklyTargetDefaultsRemainCompatibleWithExistingData() {
        let target = WeeklyTarget()

        XCTAssertEqual(target.targetMinutes, 600)
        XCTAssertEqual(target.publicClassTarget, 1)
        XCTAssertEqual(target.privateClassTarget, 2)
    }

    func testDeviceInformationMapsOnlyReturnedFieldsAndKeepsToolbarEntryVisible() {
        let device = DeviceDetector.Device(udid: "TEST-UDID", connection: .usb)
        let snapshot = DeviceInformationService.makeSnapshot(
            device: device,
            root: [
                "DeviceName": "测试 iPhone", "ProductType": "iPhone17,3",
                "ProductVersion": "27.0", "SerialNumber": "TEST-SERIAL",
                "DeviceCertificate": Data([1, 2, 3])
            ],
            disk: ["TotalDiskCapacity": NSNumber(value: 256_000_000_000)],
            battery: [
                "BatteryCurrentCapacity": NSNumber(value: 82),
                "BatteryIsCharging": NSNumber(value: true),
                "BatteryManufacturer": "测试厂商"
            ]
        )
        let fields = snapshot.sections.flatMap(\.fields)
        XCTAssertEqual(snapshot.name, "测试 iPhone")
        XCTAssertEqual(fields.first(where: { $0.key == "BatteryCurrentCapacity" })?.value, "82%")
        XCTAssertEqual(fields.first(where: { $0.key == "BatteryIsCharging" })?.value, "正在充电")
        XCTAssertEqual(fields.first(where: { $0.key == "BatteryManufacturer" })?.value, "测试厂商")
        XCTAssertTrue(fields.first(where: { $0.key == "SerialNumber" })?.sensitive == true)
        XCTAssertNotNil(fields.first(where: { $0.key == "ProductType" })?.explanation)
        XCTAssertFalse(fields.contains { $0.key == "DeviceCertificate" })
        XCTAssertFalse(fields.contains { $0.key.lowercased().contains("factory") })
        XCTAssertFalse(ToolbarButtonID.deviceInformation.defaultCollapsed)
    }

    func testDeviceInformationParsesUserAppListWithoutAppData() {
        let apps = DeviceInformationService.parseApps([
            ["CFBundleIdentifier": "com.example.one", "CFBundleDisplayName": "示例一",
             "CFBundleShortVersionString": "1.2", "Documents": ["private"]],
            ["CFBundleIdentifier": "com.example.two", "CFBundleName": "示例二"]
        ])
        XCTAssertEqual(apps?.count, 2)
        XCTAssertEqual(apps?.first(where: { $0.bundleID == "com.example.one" })?.name, "示例一")
        XCTAssertEqual(apps?.first(where: { $0.bundleID == "com.example.one" })?.version, "1.2")
        XCTAssertNil(DeviceInformationService.parseApps(["unexpected": "format"]))
    }

    func testWirelessInstallerUsesNetworkTransport() {
        let ipa = URL(fileURLWithPath: "/tmp/Signed.ipa")
        let wireless = DeviceInstaller.installationArguments(
            ipaURL: ipa,
            udid: "TEST-UDID",
            connection: .wifi
        )
        let wired = DeviceInstaller.installationArguments(
            ipaURL: ipa,
            udid: "TEST-UDID",
            connection: .usb
        )

        XCTAssertTrue(wireless.contains("-n"))
        XCTAssertFalse(wired.contains("-n"))
        XCTAssertEqual(wireless.suffix(2), ["install", "/tmp/Signed.ipa"])
    }

    func testScheduleEventMatchesExactDateInsteadOfSameWeekday() throws {
        let event = ScheduleEvent(
            date: "2026-09-20",
            dayOfWeek: 1,
            startHour: 10,
            startMinute: 0,
            endHour: 11,
            endMinute: 0,
            durationMinutes: 60,
            title: "公开课",
            type: .publicClass
        )

        let today = try XCTUnwrap(DateFormatter.ymd.date(from: "2026-09-20"))
        let previousSunday = try XCTUnwrap(DateFormatter.ymd.date(from: "2026-09-13"))
        XCTAssertTrue(event.occurs(on: today))
        XCTAssertFalse(event.occurs(on: previousSunday))
    }

    func testLegacyScheduleCacheWithoutDateDoesNotLeakIntoToday() throws {
        let legacyJSON = """
        {"dayOfWeek":1,"startHour":10,"startMinute":0,"endHour":11,"endMinute":0,"durationMinutes":60,"title":"旧课程","type":"公开课"}
        """
        let event = try JSONDecoder().decode(ScheduleEvent.self, from: Data(legacyJSON.utf8))
        let today = try XCTUnwrap(DateFormatter.ymd.date(from: "2026-09-20"))

        XCTAssertNil(event.date)
        XCTAssertNil(event.timeState)
        XCTAssertFalse(event.occurs(on: today))
    }

    @MainActor
    func testCoachServiceDurationSeparatesActualMinutesFromCalendarPlaceholder() throws {
        let viewModel = WorkTrackerViewModel()
        let records: [[String: Any]] = [
            ["status": "2", "type": "COACHLESSON", "startTime": "2026-09-24 10:00:00", "endTime": "2026-09-24 10:00:08"],
            ["status": "1", "type": "COACHQA", "startTime": "2026-09-24 11:00:00"],
            ["status": "1", "type": "storecoach", "consultationType": "data_migration", "startTime": "2026-09-24 12:00:00"],
            ["status": "2", "businessType": "storeSupport", "startTime": "2026-09-24 13:00:00", "endTime": "2026-09-24 12:59:00"],
            ["status": "2", "type": "COACHLESSON", "startTime": "2026-09-24 15:00:00", "endTime": "2026-09-24 15:01:00"]
        ]
        let services = viewModel.parseCoachServices(from: ["2026-09-24": records])
        func service(at hour: Int) throws -> WorkTrackerViewModel.CoachService {
            try XCTUnwrap(services.first { $0.startHour == hour })
        }

        let shortLesson = try service(at: 10)
        XCTAssertEqual(shortLesson.durationMinutes, 1)
        XCTAssertEqual(shortLesson.displayDurationMinutes, 1)
        XCTAssertNil(shortLesson.timeState)

        let ongoingConsult = try service(at: 11)
        XCTAssertEqual(ongoingConsult.durationMinutes, 0)
        XCTAssertEqual(ongoingConsult.displayDurationMinutes, 15)
        XCTAssertEqual(ongoingConsult.timeState, .awaitingCheckout)

        let ongoingQuickStart = try service(at: 12)
        XCTAssertEqual(ongoingQuickStart.durationMinutes, 0)
        XCTAssertEqual(ongoingQuickStart.displayDurationMinutes, 30)
        XCTAssertEqual(ongoingQuickStart.timeState, .awaitingCheckout)

        let invalidSupport = try service(at: 13)
        XCTAssertEqual(invalidSupport.durationMinutes, 0)
        XCTAssertEqual(invalidSupport.timeState, .invalidEndTime)
        XCTAssertEqual(try service(at: 15).durationMinutes, 1)
    }

    func testSchedulePlaceholderIsNeverReportedAsActualDuration() {
        let event = ScheduleEvent(
            date: "2026-09-24", dayOfWeek: 5,
            startHour: 11, startMinute: 0, endHour: 11, endMinute: 15,
            durationMinutes: 15, title: "到店答疑", type: .inStoreConsult,
            timeState: .awaitingCheckout
        )
        XCTAssertEqual(event.recordedDurationMinutes, 0)
        XCTAssertTrue(event.timeDescription.contains("未迁出"))
        XCTAssertTrue(event.timeDescription.contains("仅占位"))
    }

    @MainActor
    func testCustomRangeStoreSupportQuotaUsesMinutesAndNewestSession() throws {
        let viewModel = WorkTrackerViewModel()
        viewModel.dailyLogs = ["2026-09-24": DailyServiceLog(
            date: "2026-09-24", serviceMinutes: 350, afterSalesMinutes: 50,
            storeSupportMinutes: 200, storeSupportCount: 2, publicClassMinutes: 350
        )]
        viewModel.scheduleEvents = [ScheduleEvent(
            date: "2026-09-24", dayOfWeek: 5, startHour: 15, startMinute: 0,
            endHour: 16, endMinute: 0, durationMinutes: 60,
            title: "门店支持", type: .storeSupport
        )]
        let date = try XCTUnwrap(DateFormatter.ymd.date(from: "2026-09-24"))
        let summary = viewModel.customRangeSummary(from: date, to: date)

        XCTAssertEqual(summary.totalMinutes, 600)
        XCTAssertEqual(summary.storeSupportQuotaMinutes, 180)
        XCTAssertTrue(summary.storeSupportOverQuota)
        XCTAssertEqual(summary.estimatedExcludedMinutes, 60)
        XCTAssertFalse(summary.exclusionUsesAverage)
    }

    @MainActor
    func testOldRangeUsesLabeledAverageWhenSessionCacheUnavailable() throws {
        let viewModel = WorkTrackerViewModel()
        viewModel.dailyLogs = ["2026-09-17": DailyServiceLog(
            date: "2026-09-17", serviceMinutes: 50, storeSupportMinutes: 70,
            storeSupportCount: 2, publicClassMinutes: 50
        )]
        viewModel.scheduleEvents = []
        let date = try XCTUnwrap(DateFormatter.ymd.date(from: "2026-09-17"))
        let summary = viewModel.customRangeSummary(from: date, to: date)

        XCTAssertEqual(summary.storeSupportQuotaMinutes, 36)
        XCTAssertEqual(summary.estimatedExcludedMinutes, 35)
        XCTAssertTrue(summary.exclusionUsesAverage)
    }

    @MainActor
    func testOldRangeUsesNewestDaysActualMinutesWhenItHasOneSession() throws {
        let viewModel = WorkTrackerViewModel()
        viewModel.dailyLogs = [
            "2026-09-16": DailyServiceLog(date: "2026-09-16", serviceMinutes: 50,
                                          storeSupportMinutes: 85, storeSupportCount: 2,
                                          publicClassMinutes: 50),
            "2026-09-17": DailyServiceLog(date: "2026-09-17", serviceMinutes: 50,
                                          storeSupportMinutes: 166, storeSupportCount: 1,
                                          publicClassMinutes: 50)
        ]
        viewModel.scheduleEvents = []
        let start = try XCTUnwrap(DateFormatter.ymd.date(from: "2026-09-16"))
        let end = try XCTUnwrap(DateFormatter.ymd.date(from: "2026-09-17"))
        let summary = viewModel.customRangeSummary(from: start, to: end)

        XCTAssertEqual(summary.estimatedExcludedMinutes, 166)
        XCTAssertTrue(summary.exclusionUsesDailyTotal)
        XCTAssertFalse(summary.exclusionUsesAverage)
    }

    @MainActor
    func testMissingSessionCountDoesNotInventExcludedDuration() throws {
        let viewModel = WorkTrackerViewModel()
        viewModel.dailyLogs = ["2026-09-17": DailyServiceLog(
            date: "2026-09-17", serviceMinutes: 50,
            storeSupportMinutes: 70, publicClassMinutes: 50
        )]
        viewModel.scheduleEvents = []
        let date = try XCTUnwrap(DateFormatter.ymd.date(from: "2026-09-17"))
        let summary = viewModel.customRangeSummary(from: date, to: date)

        XCTAssertTrue(summary.storeSupportOverQuota)
        XCTAssertTrue(summary.exclusionEstimateUnavailable)
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
            return nil
        }
        return arguments[index + 1]
    }
}
