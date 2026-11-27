//
//  MenuPopoverTests.swift
//  Mac Cleanup
//
//  Created by Maulesh Vyas on 25/11/2026.
//

import XCTest
@testable import XcodeCleanupApp
import XcodeCleanupCore

final class MenuPopoverTests: XCTestCase {
    @MainActor
    func testScanThenReviewIsReadOnlyAndExpiryIsCheckedAgainOnClick() async throws {
        let fixture = try Fixture()
        defer { fixture.reset() }
        let model = fixture.model
        XCTAssertEqual(model.menuPopoverScanState(at: .now), .missing)
        XCTAssertFalse(model.performMenuPopoverAction(.scan))
        XCTAssertEqual(model.menuPopoverScanState(at: .now), .busy)
        await model.scanTask?.value

        let finished = try XCTUnwrap(model.scanCompletedAt)
        let cutoff = finished.addingTimeInterval(TimeInterval(MenuPopoverScanState.freshnessSeconds))
        XCTAssertEqual(model.menuPopoverScanState(at: cutoff.addingTimeInterval(-0.001)), .ready(bytes: 4096))
        XCTAssertEqual(model.menuPopoverScanState(at: cutoff), .stale)
        XCTAssertEqual(model.menuPopoverScanState(at: finished.addingTimeInterval(-1)), .stale)
        XCTAssertFalse(model.performMenuPopoverAction(.review, now: cutoff))
        XCTAssertNil(model.presentedReview)

        // Reproduce expiry between a fresh UI sample and the shared command's own clock check.
        let oldSample = finished.addingTimeInterval(-600)
        model.scanCompletedAt = oldSample
        XCTAssertFalse(model.performMenuPopoverAction(.review, now: oldSample))
        XCTAssertNil(model.scanTask)
        XCTAssertNil(model.presentedReview)
        model.scanCompletedAt = finished

        XCTAssertTrue(model.performMenuPopoverAction(.review))
        XCTAssertEqual(model.presentedReview?.candidates.map(\.id), ["fixture"])
        XCTAssertEqual(model.presentedReview?.isRecommendedOnly, true)
        XCTAssertFalse(model.performMenuPopoverAction(.scan)) // Don't interrupt the review.
        model.presentedReview = nil // Cancel; the menu never calls apply.
        XCTAssertNil(model.cleanupTask)
        let applied = await fixture.service.appliedIDs
        XCTAssertTrue(applied.isEmpty)

        model.preferences.excludedPaths = ["/private/tmp/fixture"]
        XCTAssertEqual(model.menuPopoverScanState(at: finished), .stale)
        XCTAssertFalse(model.performMenuPopoverAction(.review, now: finished))
    }

    @MainActor
    func testPopoverScanPreservesUnchangedSelections() async throws {
        let fixture = try Fixture()
        defer { fixture.reset() }
        let model = fixture.model
        model.scan()
        await model.scanTask?.value
        model.toggleSelection(try XCTUnwrap(model.candidates.first))
        model.scanCompletedAt = .distantPast
        XCTAssertFalse(model.performMenuPopoverAction(.scan))
        await model.scanTask?.value
        XCTAssertEqual(model.selectedIDs, ["fixture"])
        XCTAssertNil(model.presentedReview)
    }

    @MainActor
    func testCurrentEmptyScanOffersScanNotAnEmptyReview() async throws {
        let fixture = try Fixture()
        defer { fixture.reset() }
        let model = fixture.model
        model.preferences.excludedPaths = ["/private/tmp/nonexistent-mac-cleanup-fixture"]
        model.scan()
        await model.scanTask?.value
        let state = model.menuPopoverScanState(at: .now)
        XCTAssertEqual(state, .empty)
        XCTAssertEqual(state.action, .scan)
        XCTAssertFalse(model.performMenuPopoverAction(.review))
        XCTAssertNil(model.presentedReview)
    }

    @MainActor
    func testARecordedSuccessCanSupplyATimestampButNeverReviewAuthority() throws {
        let fixture = try Fixture()
        defer { fixture.reset() }
        let model = fixture.model
        let previous = Date(timeIntervalSince1970: 10)
        model.schedule.succeeded(at: previous, intervalHours: 1)
        XCTAssertEqual(model.menuLastAcceptedScanDate, previous)
        XCTAssertEqual(model.menuPopoverScanState(at: .now), .missing)
        XCTAssertFalse(model.performMenuPopoverAction(.review))
        XCTAssertNil(model.presentedReview)
        XCTAssertNil(model.scanTask)
    }

    @MainActor
    func testGrowthUsesLatestComparableLocationsNotPickerOrLargestNewLocation() throws {
        let fixture = try Fixture()
        defer { fixture.reset() }
        let model = fixture.model
        let base = Date(timeIntervalSince1970: 10)
        func snapshot(_ id: String, _ seconds: TimeInterval, _ sizes: [String: UInt64], scope: String = "fixture") -> StorageSnapshot {
            StorageSnapshot(id: id, date: base.addingTimeInterval(seconds), scope: scope, measurements: sizes.map { key, value in
                StorageMeasurement(id: key, label: key, category: "fixture", path: "/private/tmp/" + key, bytes: value)
            })
        }
        XCTAssertEqual(model.menuPopoverGrowth, .needsBaseline)
        model.history.record(snapshot("oldest", 0, ["a": 1, "b": 200]))
        XCTAssertEqual(model.menuPopoverGrowth, .needsBaseline)
        model.history.record(snapshot("previous", 1, ["a": 100, "b": 10]))
        model.history.record(snapshot("unmatched", 2, ["unmeasured": 1]))
        model.history.record(snapshot("foreign", 3, ["a": 1, "b": 300], scope: "foreign"))
        model.history.record(snapshot("current", 4, ["a": 101, "b": 110, "new": 10000]))
        model.growthBaselineID = "oldest"
        guard case let .increase(change, since) = model.menuPopoverGrowth else {
            return XCTFail("Expected a positive matched location")
        }
        XCTAssertEqual(change.measurement.id, "b")
        XCTAssertEqual(change.magnitude, 100)
        XCTAssertEqual(since, base.addingTimeInterval(1))
        XCTAssertEqual(model.growthBaselineID, "oldest")

        model.history.record(snapshot("decline", 5, ["b": 109, "newer": 20000]))
        XCTAssertEqual(model.menuPopoverGrowth, .noIncrease)
        model.history.record(snapshot("disjoint", 6, ["other": 100]))
        XCTAssertEqual(model.menuPopoverGrowth, .noMatches)
    }

    @MainActor
    func testCapacityDistinguishesFullDiskFromUnavailableWithoutAnAudit() throws {
        var sample: (UInt64?, UInt64?) = (0, 100)
        let storage = MenuBarStorage(capacityReader: { sample })
        XCTAssertEqual(storage.freeBytes, 0)
        XCTAssertEqual(storage.totalBytes, 100)
        XCTAssertNotNil(storage.updatedAt)
        sample = (nil, nil)
        storage.refresh()
        XCTAssertNil(storage.freeSpaceText)
        XCTAssertNil(storage.updatedAt)
    }

    @MainActor
    private struct Fixture {
        let suiteName: String
        let defaults: UserDefaults
        let model: CleanupModel
        let service: FakeCleanup

        init() throws {
            let name = "mac-cleanup-popover-" + UUID().uuidString
            suiteName = name
            defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            service = try FakeCleanup()
            model = CleanupModel(defaults: defaults, service: service, notificationDelivery: NoNotifications(),
                                 loadPersistedData: false, startMonitoring: false,
                                 storage: MenuBarStorage(capacityReader: { (10, 100) }))
        }

        func reset() { defaults.removePersistentDomain(forName: suiteName) }
    }

    private struct NoNotifications: StorageNotificationDelivery {
        func isAuthorized() async -> Bool { false }
        func send(id: String, title: String, body: String, route: StorageAlertRoute?) async throws {
            XCTFail("Unexpected notification")
        }
    }
}
