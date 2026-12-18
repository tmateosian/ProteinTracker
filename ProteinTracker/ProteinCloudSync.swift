//
//  ProteinCloudSync.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/18/26.
//

import Foundation
import Observation
import SwiftData

@Model
final class StoredProteinEntry {
    // Default values on all properties and no unique constraints are required for CloudKit syncing.
    var id: UUID = UUID()
    var name: String = ""
    var grams: Int = 0
    var timestamp: Date = Date()
    var dayKey: String = ""

    init(
        id: UUID = UUID(),
        name: String,
        grams: Int,
        timestamp: Date,
        dayKey: String
    ) {
        self.id = id
        self.name = name
        self.grams = grams
        self.timestamp = timestamp
        self.dayKey = dayKey
    }
}

enum ProteinModelContainerFactory {
    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        let schema = Schema([StoredProteinEntry.self])
        if inMemory {
            let memoryConfig = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
            return try! ModelContainer(for: schema, configurations: [memoryConfig])
        }

        let cloudConfig = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .automatic
        )
        do {
            return try ModelContainer(for: schema, configurations: [cloudConfig])
        } catch {
            let localConfig = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
            return try! ModelContainer(for: schema, configurations: [localConfig])
        }
    }
}

enum ProteinSwiftDataMapper {
    static let entriesByDayStorageKey = "proteinEntriesByDayJSON"
    static let legacyEntriesStorageKey = "todayProteinEntriesJSON"
    static let migrationCompleteKey = "didMigrateEntriesToSwiftDataV1"

    /// Converts synced SwiftData entries into normalized per-day `ProteinEntry` buckets, deduplicating by entry ID.
    static func entriesByDay(
        from storedEntries: [StoredProteinEntry],
        calendar: Calendar = .current
    ) -> [String: [ProteinEntry]] {
        var grouped: [String: [ProteinEntry]] = [:]
        var seenIDs: Set<UUID> = []

        for item in storedEntries {
            guard item.grams > 0, seenIDs.insert(item.id).inserted else { continue }
            let key = ProteinDayKey.key(for: item.timestamp, calendar: calendar)
            let entry = ProteinEntry(
                id: item.id,
                name: item.name,
                grams: item.grams,
                timestamp: item.timestamp
            )
            grouped[key, default: []].append(entry)
        }

        for key in grouped.keys {
            grouped[key]?.sort { $0.timestamp > $1.timestamp }
        }
        return grouped
    }

    /// Migrates existing local UserDefaults protein logs into SwiftData without deleting the local backup.
    @MainActor
    static func migrateLocalDefaultsIfNeeded(
        in context: ModelContext,
        userDefaults: UserDefaults = .standard,
        calendar: Calendar = .current
    ) {
        guard !userDefaults.bool(forKey: migrationCompleteKey) else { return }

        let byDayJSON = userDefaults.string(forKey: entriesByDayStorageKey) ?? ""
        let legacyJSON = userDefaults.string(forKey: legacyEntriesStorageKey) ?? "[]"

        let entriesToMigrate: [String: [ProteinEntry]]
        if !byDayJSON.isEmpty {
            entriesToMigrate = ProteinLogCodec.decodeByDay(from: byDayJSON)
        } else {
            entriesToMigrate = ProteinLogCodec.migrateLegacyEntries(from: legacyJSON, calendar: calendar)
        }

        let existingRecords = (try? context.fetch(FetchDescriptor<StoredProteinEntry>())) ?? []
        var existingIDs = Set(existingRecords.map(\.id))

        var insertedAny = false
        for (_, dayEntries) in entriesToMigrate {
            for entry in dayEntries where entry.grams > 0 && !existingIDs.contains(entry.id) {
                let normalizedKey = ProteinDayKey.key(for: entry.timestamp, calendar: calendar)
                let record = StoredProteinEntry(
                    id: entry.id,
                    name: entry.name,
                    grams: entry.grams,
                    timestamp: entry.timestamp,
                    dayKey: normalizedKey
                )
                context.insert(record)
                existingIDs.insert(entry.id)
                insertedAny = true
            }
        }

        if insertedAny {
            do {
                try context.save()
            } catch {
                // Keep migration flag unset so it can retry safely on next launch.
                return
            }
        }

        userDefaults.set(true, forKey: migrationCompleteKey)
    }
}

protocol UbiquitousKeyValueStoring: AnyObject {
    func object(forKey aKey: String) -> Any?
    func set(_ anObject: Any?, forKey aKey: String)
    @discardableResult
    func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: UbiquitousKeyValueStoring {}

@Observable
@MainActor
final class CloudGoalStore {
    static let goalKey = "dailyProteinGoal"
    static let defaultGoal = 150
    static let validRange = 20...500

    private(set) var dailyGoal: Int

    private let userDefaults: UserDefaults
    private let keyValueStore: any UbiquitousKeyValueStoring
    private let notificationCenter: NotificationCenter
    @ObservationIgnored nonisolated(unsafe) private var observerToken: NSObjectProtocol?

    init(
        userDefaults: UserDefaults = .standard,
        keyValueStore: any UbiquitousKeyValueStoring = NSUbiquitousKeyValueStore.default,
        notificationCenter: NotificationCenter = .default
    ) {
        self.userDefaults = userDefaults
        self.keyValueStore = keyValueStore
        self.notificationCenter = notificationCenter

        keyValueStore.synchronize()

        let cloudGoal = Self.clampedGoal(from: keyValueStore.object(forKey: Self.goalKey))
        let localGoal = Self.clampedGoal(from: userDefaults.object(forKey: Self.goalKey))

        if let cloudGoal {
            self.dailyGoal = cloudGoal
            userDefaults.set(cloudGoal, forKey: Self.goalKey)
        } else if let localGoal {
            // Preserve the user's pre-iCloud local goal and publish it to iCloud KVS.
            self.dailyGoal = localGoal
            keyValueStore.set(localGoal, forKey: Self.goalKey)
            keyValueStore.synchronize()
        } else {
            self.dailyGoal = Self.defaultGoal
        }

        observerToken = notificationCenter.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: keyValueStore,
            queue: .main
        ) { [weak self] notification in
            let changedKeys = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            Task { @MainActor [weak self] in
                self?.handleExternalChange(changedKeys: changedKeys)
            }
        }
    }

    deinit {
        if let observerToken {
            notificationCenter.removeObserver(observerToken)
        }
    }

    func updateGoal(_ newGoal: Int) {
        let clamped = Self.clamp(newGoal)
        guard clamped != dailyGoal else { return }
        dailyGoal = clamped
        userDefaults.set(clamped, forKey: Self.goalKey)
        keyValueStore.set(clamped, forKey: Self.goalKey)
        keyValueStore.synchronize()
    }

    func refreshFromCloud() {
        keyValueStore.synchronize()
        if let cloudGoal = Self.clampedGoal(from: keyValueStore.object(forKey: Self.goalKey)),
           cloudGoal != dailyGoal {
            dailyGoal = cloudGoal
            userDefaults.set(cloudGoal, forKey: Self.goalKey)
        }
    }

    private func handleExternalChange(changedKeys: [String]?) {
        if let changedKeys, !changedKeys.contains(Self.goalKey) {
            return
        }
        if let cloudGoal = Self.clampedGoal(from: keyValueStore.object(forKey: Self.goalKey)) {
            dailyGoal = cloudGoal
            userDefaults.set(cloudGoal, forKey: Self.goalKey)
        }
    }

    private static func clampedGoal(from raw: Any?) -> Int? {
        if let intVal = raw as? Int {
            return clamp(intVal)
        }
        if let number = raw as? NSNumber {
            return clamp(number.intValue)
        }
        return nil
    }

    private static func clamp(_ value: Int) -> Int {
        min(validRange.upperBound, max(validRange.lowerBound, value))
    }
}
