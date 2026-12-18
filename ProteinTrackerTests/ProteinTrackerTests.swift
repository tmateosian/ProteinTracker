//
//  ProteinTrackerTests.swift
//  ProteinTrackerTests
//
//  Created by Tim Mateosian on 12/8/26.
//

import Foundation
import SwiftData
import Testing
@testable import ProteinTracker

private final class MockUbiquitousKeyValueStore: UbiquitousKeyValueStoring {
    var storage: [String: Any] = [:]
    var synchronizeCallCount = 0

    func object(forKey aKey: String) -> Any? {
        storage[aKey]
    }

    func set(_ anObject: Any?, forKey aKey: String) {
        if let anObject {
            storage[aKey] = anObject
        } else {
            storage.removeValue(forKey: aKey)
        }
    }

    func synchronize() -> Bool {
        synchronizeCallCount += 1
        return true
    }
}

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

    @Test func chartWindowAlwaysBuildsSevenConsecutiveDaysEndingOnSelectedDate() {
        let dec17 = makeDate(year: 2026, month: 12, day: 17) // Thursday
        let dec16 = makeDate(year: 2026, month: 12, day: 16) // Wednesday
        let dec15 = makeDate(year: 2026, month: 12, day: 15) // Tuesday

        var store: [String: [ProteinEntry]] = [:]
        store = ProteinLogCodec.adding(ProteinEntry(name: "Steak", grams: 50, timestamp: dec15), on: dec15, to: store, calendar: testCalendar)
        store = ProteinLogCodec.adding(ProteinEntry(name: "Chicken", grams: 35, timestamp: dec16), on: dec16, to: store, calendar: testCalendar)
        store = ProteinLogCodec.adding(ProteinEntry(name: "Shake", grams: 30, timestamp: dec17), on: dec17, to: store, calendar: testCalendar)

        // Viewing Thu (Dec 17): Fri Dec 11 ... Thu Dec 17 (Thu on far right)
        let thuWindow = ProteinLogCodec.chartDays(endingOn: dec17, in: store, calendar: testCalendar)
        #expect(thuWindow.map(\.dayKey) == [
            "2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17"
        ])
        #expect(thuWindow.map(\.totalGrams) == [0, 0, 0, 0, 50, 35, 30])

        // Navigating back 1 day to Wed (Dec 16): Thu Dec 10 ... Wed Dec 16 (Wed on far right)
        let wedWindow = ProteinLogCodec.chartDays(endingOn: dec16, in: store, calendar: testCalendar)
        #expect(wedWindow.map(\.dayKey) == [
            "2026-12-10", "2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14", "2026-12-15", "2026-12-16"
        ])
        #expect(wedWindow.map(\.totalGrams) == [0, 0, 0, 0, 0, 50, 35])

        // Navigating back 2 days to Tue (Dec 15): Wed Dec 09 ... Tue Dec 15 (Tue on far right)
        let tueWindow = ProteinLogCodec.chartDays(endingOn: dec15, in: store, calendar: testCalendar)
        #expect(tueWindow.map(\.dayKey) == [
            "2026-12-09", "2026-12-10", "2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14", "2026-12-15"
        ])
        #expect(tueWindow.map(\.totalGrams) == [0, 0, 0, 0, 0, 0, 50])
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
            in: store,
            calendar: testCalendar
        )
        #expect(localOnlyDays.last?.totalGrams == 25)
        #expect(localOnlyDays[localOnlyDays.count - 2].totalGrams == 0)

        let combinedDays = ProteinLogCodec.chartDays(
            endingOn: dec13,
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

    @Test func swiftDataMigrationPreservesLocalBackupAndDeduplicates() throws {
        let suiteName = "ProteinTrackerTests.migration.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let dec16 = makeDate(year: 2026, month: 12, day: 16, hour: 13)
        let dec17 = makeDate(year: 2026, month: 12, day: 17, hour: 9)
        let existingID = UUID()
        let newID = UUID()

        let localEntries: [String: [ProteinEntry]] = [
            "2026-12-16": [ProteinEntry(id: existingID, name: "Chicken", grams: 35, timestamp: dec16)],
            "2026-12-17": [ProteinEntry(id: newID, name: "Shake", grams: 30, timestamp: dec17)]
        ]
        let originalJSON = ProteinLogCodec.encodeByDay(localEntries)
        defaults.set(originalJSON, forKey: ProteinSwiftDataMapper.entriesByDayStorageKey)

        let container = ProteinModelContainerFactory.makeContainer(inMemory: true)
        let context = container.mainContext

        // Simulate CloudKit already having synced `existingID` before migration runs.
        context.insert(
            StoredProteinEntry(
                id: existingID,
                name: "Chicken",
                grams: 35,
                timestamp: dec16,
                dayKey: "2026-12-16"
            )
        )
        try context.save()

        ProteinSwiftDataMapper.migrateLocalDefaultsIfNeeded(
            in: context,
            userDefaults: defaults,
            calendar: testCalendar
        )
        // Re-running must be a no-op.
        ProteinSwiftDataMapper.migrateLocalDefaultsIfNeeded(
            in: context,
            userDefaults: defaults,
            calendar: testCalendar
        )

        let fetched = try context.fetch(FetchDescriptor<StoredProteinEntry>())
        #expect(fetched.count == 2)
        #expect(Set(fetched.map(\.id)) == [existingID, newID])
        // Original UserDefaults backup is preserved untouched.
        #expect(defaults.string(forKey: ProteinSwiftDataMapper.entriesByDayStorageKey) == originalJSON)

        let mapped = ProteinSwiftDataMapper.entriesByDay(from: fetched, calendar: testCalendar)
        #expect(mapped["2026-12-16"]?.first?.grams == 35)
        #expect(mapped["2026-12-17"]?.first?.grams == 30)
    }

    @Test func swiftDataMapperDeduplicatesAndSortsEntriesByDay() {
        let id1 = UUID()
        let id2 = UUID()
        let morning = makeDate(year: 2026, month: 12, day: 18, hour: 8)
        let afternoon = makeDate(year: 2026, month: 12, day: 18, hour: 14)

        let records = [
            StoredProteinEntry(id: id1, name: "Eggs", grams: 12, timestamp: morning, dayKey: "2026-12-18"),
            StoredProteinEntry(id: id1, name: "Eggs", grams: 12, timestamp: morning, dayKey: "2026-12-18"),
            StoredProteinEntry(id: id2, name: "Shake", grams: 30, timestamp: afternoon, dayKey: "2026-12-18"),
            StoredProteinEntry(id: UUID(), name: "Zero", grams: 0, timestamp: afternoon, dayKey: "2026-12-18")
        ]

        let mapped = ProteinSwiftDataMapper.entriesByDay(from: records, calendar: testCalendar)
        #expect(mapped["2026-12-18"]?.map(\.id) == [id2, id1])
    }

    @Test func cloudGoalStoreMigratesLocalGoalAndSyncsExternalUpdates() async {
        let suiteName = "ProteinTrackerTests.goal.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(185, forKey: CloudGoalStore.goalKey)
        let mockKVS = MockUbiquitousKeyValueStore()
        let center = NotificationCenter()

        let store = CloudGoalStore(
            userDefaults: defaults,
            keyValueStore: mockKVS,
            notificationCenter: center
        )
        #expect(store.dailyGoal == 185)
        #expect(mockKVS.object(forKey: CloudGoalStore.goalKey) as? Int == 185)

        // Updating locally writes to both UserDefaults and iCloud KVS, clamping to valid range.
        store.updateGoal(600)
        #expect(store.dailyGoal == 500)
        #expect(defaults.integer(forKey: CloudGoalStore.goalKey) == 500)
        #expect(mockKVS.object(forKey: CloudGoalStore.goalKey) as? Int == 500)

        // External iCloud KVS change updates both in-memory state and UserDefaults.
        mockKVS.set(165, forKey: CloudGoalStore.goalKey)
        center.post(
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: mockKVS,
            userInfo: [
                NSUbiquitousKeyValueStoreChangeReasonKey: NSUbiquitousKeyValueStoreServerChange,
                NSUbiquitousKeyValueStoreChangedKeysKey: [CloudGoalStore.goalKey]
            ]
        )

        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))

        #expect(store.dailyGoal == 165)
        #expect(defaults.integer(forKey: CloudGoalStore.goalKey) == 165)
    }
}
