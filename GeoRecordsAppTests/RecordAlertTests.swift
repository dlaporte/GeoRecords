//
//  RecordAlertTests.swift
//  GeoRecordsTests
//

import Testing
import CoreData
import CoreLocation
@testable import GeoRecords

// A record alerts when it beats one that was standing before today. On Jan 1, 2027
// a drive up Route 2 alerted on every fix: the year's records were minutes old.
@MainActor
struct RecordAlertTests {

    private let west = RecordType.west.rawValue

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Runs one Furthest West fix the way the app does: find the baseline, decide, save
    private func fix(_ lon: Double, _ timeFrame: TimeFrame, _ date: Date, in ctx: NSManagedObjectContext) -> RecordAlert? {
        let previous = RecordHistoryManager.baseline(slot: nil, type: west, timeFrame: timeFrame, around: date, in: ctx)
        if let previous, lon >= previous.value { return nil }
        let result = RecordAlert.forNewRecord(beating: previous, type: west, timeFrame: timeFrame, at: date, in: ctx)
        insertRow(ctx, type: west, timeFrame: timeFrame.rawValue, value: lon, lat: 42.42, lon: lon, timestamp: date)
        return result
    }

    @Test(arguments: [TimeFrame.year, .month])
    func firstDriveOfAPeriodNeverAlerts(timeFrame: TimeFrame) async throws {
        let ctx = try makeInMemoryContext()
        insertRow(ctx, type: west, timeFrame: timeFrame.rawValue, value: -71.0, lat: 42, lon: -71.0, timestamp: at(2026, 12, 20, 12))
        #expect(fix(-71.1763, timeFrame, at(2027, 1, 1, 15, 45), in: ctx) == RecordAlert.none)
        #expect(fix(-71.2285, timeFrame, at(2027, 1, 1, 15, 50), in: ctx) == .quiet)
        #expect(fix(-71.3500, timeFrame, at(2027, 1, 1, 16, 5), in: ctx) == .quiet)
    }

    @Test func lifetimeStillAlertsOnNewYearsDayOnce() async throws {
        let ctx = try makeInMemoryContext()
        insertRow(ctx, type: west, timeFrame: "Lifetime", value: -71.2, lat: 42, lon: -71.2, timestamp: at(2024, 5, 1, 12))
        #expect(fix(-71.2285, .allTime, at(2027, 1, 1, 15, 50), in: ctx) == .alert)
        #expect(fix(-71.3500, .allTime, at(2027, 1, 1, 16, 5), in: ctx) == .quiet)
    }

    @Test func aStandingRecordAlertsOnceADay() async throws {
        let ctx = try makeInMemoryContext()
        insertRow(ctx, type: west, timeFrame: "Yearly", value: -71.2, lat: 42, lon: -71.2, timestamp: at(2027, 1, 1, 23, 59))
        #expect(fix(-72.0, .year, at(2027, 1, 2, 0, 1), in: ctx) == .alert)
        #expect(fix(-73.0, .year, at(2027, 1, 2, 9), in: ctx) == .quiet)
        #expect(fix(-74.0, .year, at(2027, 1, 3, 9), in: ctx) == .alert)
    }

    @Test func januarysYearlyRecordAlertsOnTheFirstOfFebruary() async throws {
        let ctx = try makeInMemoryContext()
        insertRow(ctx, type: west, timeFrame: "Yearly", value: -71.2, lat: 42, lon: -71.2, timestamp: at(2027, 1, 20, 12))
        insertRow(ctx, type: west, timeFrame: "Monthly", value: -71.2, lat: 42, lon: -71.2, timestamp: at(2027, 1, 20, 12))
        #expect(fix(-72.0, .year, at(2027, 2, 1, 9), in: ctx) == .alert)
        #expect(fix(-72.0, .month, at(2027, 2, 1, 9), in: ctx) == RecordAlert.none)
    }

    // A wizard-chosen record takes its slot back on every relaunch, so the record
    // being beaten can be years old although today's drive already alerted
    @Test func aRelaunchMidDriveDoesNotAlertAgain() async throws {
        let ctx = try makeInMemoryContext()
        let chosen = insertRow(ctx, type: west, timeFrame: "Lifetime", value: -71.2, lat: 42, lon: -71.2, timestamp: at(2024, 5, 1, 12), source: "wizard")
        insertRow(ctx, type: west, timeFrame: "Lifetime", value: -72.0, lat: 42, lon: -72.0, timestamp: at(2027, 7, 4, 9))
        let result = RecordAlert.forNewRecord(beating: RecordDetail(from: chosen), type: west, timeFrame: .allTime, at: at(2027, 7, 4, 10), in: ctx)
        #expect(result == .quiet)
    }

    @Test func todaysRecordOfAnotherTypeOrTimeframeDoesNotSilenceThisOne() async throws {
        let ctx = try makeInMemoryContext()
        insertRow(ctx, type: west, timeFrame: "Lifetime", value: -71.2, lat: 42, lon: -71.2, timestamp: at(2024, 5, 1, 12))
        insertRow(ctx, type: west, timeFrame: "Yearly", value: -71.1, lat: 42, lon: -71.1, timestamp: at(2027, 7, 4, 9))
        insertRow(ctx, type: "Furthest Up", timeFrame: "Lifetime", value: 900, lat: 42, lon: -71.1, timestamp: at(2027, 7, 4, 9))
        #expect(fix(-72.0, .allTime, at(2027, 7, 4, 10), in: ctx) == .alert)
    }

    // The app can stay in memory across midnight on Dec 31, so the slot may still
    // hold last year's record when the first fix of the new year arrives
    @Test func aSlotLeftOverFromLastPeriodIsNotTheBaseline() async throws {
        let ctx = try makeInMemoryContext()
        let old = RecordDetail(from: insertRow(ctx, type: west, timeFrame: "Yearly", value: -120, lat: 42, lon: -120, timestamp: at(2026, 8, 1, 12)))
        #expect(RecordHistoryManager.baseline(slot: old, type: west, timeFrame: .year, around: at(2027, 1, 1, 9), in: ctx) == nil)
        #expect(RecordHistoryManager.baseline(slot: old, type: west, timeFrame: .year, around: at(2026, 12, 31, 9), in: ctx)?.value == -120)
        #expect(RecordHistoryManager.baseline(slot: old, type: west, timeFrame: .allTime, around: at(2027, 1, 1, 9), in: ctx)?.value == -120)
    }

    @Test func onlyTodaysBannerForAnImprovedTimeframeIsRefreshed() async throws {
        let now = at(2027, 7, 4, 15)
        #expect(RecordAlert.shouldRefresh(banner: .year, deliveredAt: at(2027, 7, 4, 9), improved: [.year, .month], now: now))
        #expect(!RecordAlert.shouldRefresh(banner: .allTime, deliveredAt: at(2027, 7, 4, 9), improved: [.year, .month], now: now))
        #expect(!RecordAlert.shouldRefresh(banner: .year, deliveredAt: at(2027, 7, 3, 9), improved: [.year], now: now))
    }

    @Test func theBiggestFallenRecordIsTheOnePosted() async throws {
        #expect(RecordAlert.announcement(for: [.month: .alert, .year: .alert, .allTime: .alert]) == .post(.allTime))
        #expect(RecordAlert.announcement(for: [.month: .alert, .year: .alert, .allTime: .none]) == .post(.year))
    }

    @Test func aFallenRecordStillAlertsAlongsideQuietOnes() async throws {
        #expect(RecordAlert.announcement(for: [.month: .quiet, .year: .quiet, .allTime: .alert]) == .post(.allTime))
    }

    @Test func improvementsAloneOnlyRefresh() async throws {
        #expect(RecordAlert.announcement(for: [.month: .quiet, .year: .quiet]) == .refresh([.month, .year]))
    }

    @Test func nothingToSayPostsNothing() async throws {
        #expect(RecordAlert.announcement(for: [:]) == nil)
        #expect(RecordAlert.announcement(for: [.month: .none, .year: .none]) == nil)
    }

    // A switched-off timeframe stays silent even when its standing record falls
    @Test func aSwitchedOffTimeframeContributesNothing() async throws {
        #expect(RecordAlert.alert.ifEnabled(false) == RecordAlert.none)
        #expect(RecordAlert.quiet.ifEnabled(false) == RecordAlert.none)
        #expect(RecordAlert.alert.ifEnabled(true) == .alert)
        #expect(RecordAlert.quiet.ifEnabled(true) == .quiet)
    }

    // A Jan 1 drive would otherwise run the icon's count into the dozens, silently
    @Test func onlyAFallenRecordCountsTowardTheBadge() async throws {
        let manager = RecordManager.shared
        let before = manager.newYearlyRecordCount
        defer {
            manager.newYearlyRecordCount = before
        }
        manager.incrementBadge(for: .year, alert: .none)
        manager.incrementBadge(for: .year, alert: .quiet)
        #expect(manager.newYearlyRecordCount == before)
        manager.incrementBadge(for: .year, alert: .alert)
        #expect(manager.newYearlyRecordCount == before + 1)
    }
}
