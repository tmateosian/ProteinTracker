//
//  ProteinTrackerTests.swift
//  ProteinTrackerTests
//
//  Created by Tim Mateosian on 12/8/26.
//

import Foundation
import Testing
@testable import ProteinTracker

@MainActor
struct ProteinTrackerTests {

    private var testCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return testCalendar.date(from: components)!
    }

    @Test func emptyStoreEvaluatesEveryDayToZeroWithNoFakeData() {
        let store: [String: [ProteinEntry]] = [:]
        let today = makeDate(year: 2026, month: 12, day: 13)

        #expect(ProteinLogCodec.totalGrams(for: today, in: store, calendar: testCalendar) == 0)
        #expect(ProteinLogCodec.entries(for: today, in: store, calendar: testCalendar).isEmpty)

        let chartDays = ProteinLogCodec.chartDays(
            endingOn: today,
            selectedDate: today,
            minimumDaySpan: 7,
            in: store,
            calendar: testCalendar
        )
        #expect(chartDays.count == 7)
        #expect(chartDays.allSatisfy { $0.totalGrams == 0 && $0.entryCount == 0 })
    }

    @Test func newDayResetsConsumedToZeroWhilePreservingPastDayRecords() {
        let dec12Morning = makeDate(year: 2026, month: 12, day: 12, hour: 8, minute: 30)
        let dec12Night = makeDate(year: 2026, month: 12, day: 12, hour: 21, minute: 15)
        let dec13Morning = makeDate(year: 2026, month: 12, day: 13, hour: 7, minute: 0)

        var store: [String: [ProteinEntry]] = [:]
        store = ProteinLogCodec.adding(
            ProteinEntry(name: "Shake", grams: 25, timestamp: dec12Morning),
            on: dec12Morning,
            to: store,
            calendar: testCalendar
        )
        store = ProteinLogCodec.adding(
            ProteinEntry(name: "Chicken", grams: 35, timestamp: dec12Night),
            on: dec12Night,
            to: store,
            calendar: testCalendar
        )

        #expect(ProteinLogCodec.totalGrams(for: dec12Morning, in: store, calendar: testCalendar) == 60)
        #expect(ProteinLogCodec.totalGrams(for: dec13Morning, in: store, calendar: testCalendar) == 0)
        #expect(ProteinLogCodec.entries(for: dec13Morning, in: store, calendar: testCalendar).isEmpty)
    }

    @Test func clampToTodayPreventsFutureDateSelection() {
        let today = makeDate(year: 2026, month: 12, day: 13, hour: 20)
        let tomorrow = makeDate(year: 2026, month: 12, day: 14, hour: 9)
        let pastDay = makeDate(year: 2026, month: 12, day: 10, hour: 15)

        let clampedFuture = ProteinDayKey.clampToToday(tomorrow, today: today, calendar: testCalendar)
        let clampedPast = ProteinDayKey.clampToToday(pastDay, today: today, calendar: testCalendar)

        #expect(testCalendar.isDate(clampedFuture, inSameDayAs: today))
        #expect(testCalendar.isDate(clampedPast, inSameDayAs: pastDay))
        #expect(clampedFuture == testCalendar.startOfDay(for: today))
        #expect(clampedPast == testCalendar.startOfDay(for: pastDay))
    }

    @Test func addEditDeleteAndResetOnPastDayOnlyAffectsThatDay() {
        let dec10 = makeDate(year: 2026, month: 12, day: 10)
        let dec13 = makeDate(year: 2026, month: 12, day: 13)

        let todayEntry = ProteinEntry(name: "Greek Yogurt", grams: 20, timestamp: dec13)
        let pastEntry = ProteinEntry(name: "Eggs", grams: 12, timestamp: dec10)

        var store: [String: [ProteinEntry]] = [:]
        store = ProteinLogCodec.adding(todayEntry, on: dec13, to: store, calendar: testCalendar)
        store = ProteinLogCodec.adding(pastEntry, on: dec10, to: store, calendar: testCalendar)

        var editedPast = pastEntry
        editedPast.name = "Eggs & Toast"
        editedPast.grams = 18
        store = ProteinLogCodec.updating(editedPast, on: dec10, in: store, calendar: testCalendar)

        #expect(ProteinLogCodec.totalGrams(for: dec10, in: store, calendar: testCalendar) == 18)
        #expect(ProteinLogCodec.entries(for: dec10, in: store, calendar: testCalendar).first?.name == "Eggs & Toast")
        #expect(ProteinLogCodec.totalGrams(for: dec13, in: store, calendar: testCalendar) == 20)

        store = ProteinLogCodec.deleting(entryID: pastEntry.id, on: dec10, from: store, calendar: testCalendar)
        #expect(ProteinLogCodec.totalGrams(for: dec10, in: store, calendar: testCalendar) == 0)
        #expect(ProteinLogCodec.totalGrams(for: dec13, in: store, calendar: testCalendar) == 20)

        store = ProteinLogCodec.adding(pastEntry, on: dec10, to: store, calendar: testCalendar)
        store = ProteinLogCodec.clearingDay(dec10, in: store, calendar: testCalendar)
        #expect(ProteinLogCodec.totalGrams(for: dec10, in: store, calendar: testCalendar) == 0)
        #expect(ProteinLogCodec.totalGrams(for: dec13, in: store, calendar: testCalendar) == 20)
    }

    @Test func legacyMigrationGroupsEntriesByCalendarDay() throws {
        let dec11 = makeDate(year: 2026, month: 12, day: 11, hour: 13)
        let dec12 = makeDate(year: 2026, month: 12, day: 12, hour: 18)
        let legacy = [
            ProteinEntry(name: "Salmon", grams: 40, timestamp: dec12),
            ProteinEntry(name: "Shake", grams: 25, timestamp: dec11)
        ]

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(legacy)
        let json = String(decoding: data, as: UTF8.self)

        let migrated = ProteinLogCodec.migrateLegacyEntries(from: json, calendar: testCalendar)
        #expect(ProteinLogCodec.totalGrams(for: dec11, in: migrated, calendar: testCalendar) == 25)
        #expect(ProteinLogCodec.totalGrams(for: dec12, in: migrated, calendar: testCalendar) == 40)
        #expect(ProteinLogCodec.migrateLegacyEntries(from: "[]", calendar: testCalendar).isEmpty)
    }

    @Test func chartWindowDefaultsToSevenDaysEndingOnTodayAndSynchronizesSelection() {
        let dec13 = makeDate(year: 2026, month: 12, day: 13)
        let dec07 = makeDate(year: 2026, month: 12, day: 7)
        let dec03 = makeDate(year: 2026, month: 12, day: 3)

        var store: [String: [ProteinEntry]] = [:]
        store = ProteinLogCodec.adding(ProteinEntry(name: "Steak", grams: 50, timestamp: dec03), on: dec03, to: store, calendar: testCalendar)
        store = ProteinLogCodec.adding(ProteinEntry(name: "Shake", grams: 30, timestamp: dec13), on: dec13, to: store, calendar: testCalendar)

        let chartDays = ProteinLogCodec.chartDays(
            endingOn: dec13,
            selectedDate: dec13,
            minimumDaySpan: 30,
            in: store,
            calendar: testCalendar
        )

        #expect(chartDays.last?.dayKey == "2026-12-13")
        #expect(chartDays.last?.totalGrams == 30)

        let defaultLeading = ProteinLogCodec.defaultScrollPositionKey(
            endingOn: dec13,
            in: chartDays,
            calendar: testCalendar
        )
        #expect(defaultLeading == ProteinDayKey.key(for: dec07, calendar: testCalendar))

        // Dec 10 is already inside Dec 7...Dec 13, so scroll window stays put.
        let dec10 = makeDate(year: 2026, month: 12, day: 10)
        let unchanged = ProteinLogCodec.adjustedScrollPositionKey(
            currentLeadingKey: defaultLeading,
            toReveal: dec10,
            in: chartDays,
            calendar: testCalendar
        )
        #expect(unchanged == defaultLeading)

        // Dec 3 is earlier than Dec 7, so leading edge shifts left to reveal Dec 3.
        let revealedEarlier = ProteinLogCodec.adjustedScrollPositionKey(
            currentLeadingKey: defaultLeading,
            toReveal: dec03,
            in: chartDays,
            calendar: testCalendar
        )
        #expect(revealedEarlier == "2026-12-03")

        // Jumping back to Today shifts window back so Today is at trailing edge (leading = Dec 7).
        let revealedToday = ProteinLogCodec.adjustedScrollPositionKey(
            currentLeadingKey: revealedEarlier,
            toReveal: dec13,
            in: chartDays,
            calendar: testCalendar
        )
        #expect(revealedToday == "2026-12-07")
    }

    @Test func inputParserAcceptsValidPositiveGramsAndRejectsInvalid() {
        #expect(ProteinInputParser.parseGrams(from: "25") == 25)
        #expect(ProteinInputParser.parseGrams(from: " 30g ") == 30)
        #expect(ProteinInputParser.parseGrams(from: "12.6") == 13)
        #expect(ProteinInputParser.parseGrams(from: "0") == nil)
        #expect(ProteinInputParser.parseGrams(from: "-10") == nil)
        #expect(ProteinInputParser.parseGrams(from: "abc") == nil)
    }

    @Test func externalHealthEntriesCombineWithLocalChartDaysWithoutOverwritingLocalOnly() {
        let dec12 = makeDate(year: 2026, month: 12, day: 12, hour: 12)
        let dec13 = makeDate(year: 2026, month: 12, day: 13, hour: 9)

        var store: [String: [ProteinEntry]] = [:]
        store = ProteinLogCodec.adding(
            ProteinEntry(name: "Shake", grams: 25, timestamp: dec13),
            on: dec13,
            to: store,
            calendar: testCalendar
        )

        let externalEntries = [
            ExternalProteinEntry(
                id: "ext-1",
                title: "Lunch",
                sourceName: "MyFitnessPal",
                grams: 40,
                timestamp: dec13
            ),
            ExternalProteinEntry(
                id: "ext-2",
                title: "Dinner",
                sourceName: "Cronometer",
                grams: 35,
                timestamp: dec12
            )
        ]
        let grouped = HealthKitProteinMerge.groupExternalEntries(externalEntries, calendar: testCalendar)
        let extraByDay = HealthKitProteinMerge.externalGramsByDay(from: grouped)

        let localOnlyDays = ProteinLogCodec.chartDays(
            endingOn: dec13,
            selectedDate: dec13,
            minimumDaySpan: 7,
            in: store,
            calendar: testCalendar
        )
        #expect(localOnlyDays.last?.totalGrams == 25)
        #expect(localOnlyDays[localOnlyDays.count - 2].totalGrams == 0)

        let combinedDays = ProteinLogCodec.chartDays(
            endingOn: dec13,
            selectedDate: dec13,
            minimumDaySpan: 7,
            in: store,
            extraGramsByDay: extraByDay,
            calendar: testCalendar
        )
        #expect(combinedDays.last?.totalGrams == 65)
        #expect(combinedDays[combinedDays.count - 2].totalGrams == 35)
    }

    @Test func externalEntryGroupingAndRoundingBehavesCorrectly() {
        let morning = makeDate(year: 2026, month: 12, day: 13, hour: 8)
        let evening = makeDate(year: 2026, month: 12, day: 13, hour: 19)

        #expect(HealthKitProteinMerge.roundedGrams(from: 24.6) == 25)
        #expect(HealthKitProteinMerge.roundedGrams(from: 0.4) == nil)
        #expect(HealthKitProteinMerge.roundedGrams(from: 0) == nil)
        #expect(HealthKitProteinMerge.roundedGrams(from: .nan) == nil)

        #expect(HealthKitProteinMerge.externalTitle(foodTypeMetadata: "  Greek Yogurt ", sourceName: "MyFitnessPal") == "Greek Yogurt")
        #expect(HealthKitProteinMerge.externalTitle(foodTypeMetadata: nil, sourceName: "Cronometer") == "Cronometer")
        #expect(HealthKitProteinMerge.externalTitle(foodTypeMetadata: "", sourceName: "") == "Apple Health")

        let entries = [
            ExternalProteinEntry(id: "1", title: "Eggs", sourceName: "MFP", grams: 12, timestamp: morning),
            ExternalProteinEntry(id: "2", title: "Steak", sourceName: "MFP", grams: 42, timestamp: evening)
        ]
        let grouped = HealthKitProteinMerge.groupExternalEntries(entries, calendar: testCalendar)
        let dec13Key = ProteinDayKey.key(for: morning, calendar: testCalendar)
        #expect(grouped[dec13Key]?.map(\.id) == ["2", "1"])
        #expect(HealthKitProteinMerge.externalGramsByDay(from: grouped)[dec13Key] == 54)
    }

    @Test func reconciliationPlanHandlesUnchangedEditedOrphanedAndNewEntries() {
        let dec13 = makeDate(year: 2026, month: 12, day: 13, hour: 10)
        let unchanged = ProteinEntry(name: "Shake", grams: 25, timestamp: dec13)
        let edited = ProteinEntry(name: "Chicken Breast", grams: 40, timestamp: dec13)
        let unsynced = ProteinEntry(name: "Eggs", grams: 18, timestamp: dec13)

        let existingOwnSamples = [
            OwnHealthSampleRecord(sampleIndex: 0, externalUUID: unchanged.id.uuidString, grams: 25, foodName: "Shake", timestamp: dec13),
            OwnHealthSampleRecord(sampleIndex: 1, externalUUID: unchanged.id.uuidString, grams: 25, foodName: "Shake", timestamp: dec13),
            OwnHealthSampleRecord(sampleIndex: 2, externalUUID: edited.id.uuidString, grams: 30, foodName: "Chicken", timestamp: dec13),
            OwnHealthSampleRecord(sampleIndex: 3, externalUUID: UUID().uuidString, grams: 15, foodName: "Deleted Item", timestamp: dec13)
        ]

        let plan = HealthKitProteinMerge.makeReconciliationPlan(
            localEntries: [unchanged, edited, unsynced],
            existingOwnSamples: existingOwnSamples,
            calendar: testCalendar
        )

        // Index 0 kept; index 1 (duplicate), 2 (stale edited), 3 (orphaned) deleted.
        #expect(plan.deleteIndices == [1, 2, 3])
        // `edited` and `unsynced` need to be saved; `unchanged` is already up to date.
        #expect(plan.entriesToSave == [edited, unsynced])
    }

    @Test func quickAddPresetsMatchRequestedSixAndRoundTripCodably() {
        let defaults = QuickAddPreset.defaultPresets
        #expect(defaults.count == 6)
        #expect(defaults.map { "\($0.title):\($0.grams)" } == [
            "Protein bar or Yogurt:20",
            "RX Bar:12",
            "Protein Shake:30",
            "1 Egg/Egg White:6",
            "4oz Chicken/Steak:30",
            "1/2 Cup Cottage Cheese:14"
        ])
        #expect(defaults[2].symbol == "waterbottle.fill")

        let updated = QuickAddPresetCodec.recordingUsage(of: defaults[2].id, in: defaults)
        let encoded = QuickAddPresetCodec.encode(updated)
        let decoded = QuickAddPresetCodec.decode(from: encoded)
        #expect(decoded == updated)
        #expect(decoded[2].usageCount == 1)
        #expect(QuickAddPresetCodec.decode(from: "") == defaults)

        var legacyDefaults = defaults
        legacyDefaults[0].title = "Protein Bar"
        legacyDefaults[2].symbol = "cup.and.saucer.fill"
        let migrated = QuickAddPresetCodec.decode(from: QuickAddPresetCodec.encode(legacyDefaults))
        #expect(migrated[0].title == "Protein bar or Yogurt")
        #expect(migrated[2].symbol == "waterbottle.fill")
    }

    @Test func estimationParserExtractsPositiveWholeIntegerGrams() {
        #expect(ProteinEstimationParser.parseEstimatedGrams(from: "28") == 28)
        #expect(ProteinEstimationParser.parseEstimatedGrams(from: " 28\n") == 28)
        #expect(ProteinEstimationParser.parseEstimatedGrams(from: "28g") == 28)
        #expect(ProteinEstimationParser.parseEstimatedGrams(from: "Approx. 27.6 grams") == 28)
        #expect(ProteinEstimationParser.parseEstimatedGrams(from: "") == nil)
        #expect(ProteinEstimationParser.parseEstimatedGrams(from: "0") == nil)
        #expect(ProteinEstimationParser.parseEstimatedGrams(from: "Unknown") == nil)
        #expect(ProteinEstimationParser.parseEstimatedGrams(from: "6000") == nil)
    }

    @Test func estimatorServiceRejectsBlankFoodDescription() async {
        #expect(ProteinEstimatorService.modelName == "gemini-3.5-flash-lite")

        let service = ProteinEstimatorService()
        do {
            _ = try await service.estimateProteinGrams(for: "   ")
            Issue.record("Expected emptyFoodDescription error")
        } catch let error as ProteinEstimatorError {
            #expect(error == .emptyFoodDescription)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
