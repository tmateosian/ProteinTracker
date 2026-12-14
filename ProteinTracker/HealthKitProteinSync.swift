//
//  HealthKitProteinSync.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/14/26.
//

import Combine
import Foundation
#if canImport(HealthKit)
import HealthKit
#endif

struct ExternalProteinEntry: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let sourceName: String
    let grams: Int
    let timestamp: Date
}

struct OwnHealthSampleRecord: Equatable, Sendable {
    let sampleIndex: Int
    let externalUUID: String?
    let grams: Int
    let foodName: String?
    let timestamp: Date
}

struct HealthKitReconciliationPlan: Equatable, Sendable {
    let deleteIndices: [Int]
    let entriesToSave: [ProteinEntry]
}

enum HealthKitProteinMerge {
    static func roundedGrams(from doubleGrams: Double) -> Int? {
        guard doubleGrams.isFinite, doubleGrams > 0 else { return nil }
        let rounded = Int(doubleGrams.rounded())
        return rounded > 0 ? rounded : nil
    }

    static func externalTitle(foodTypeMetadata: String?, sourceName: String) -> String {
        let trimmedFood = foodTypeMetadata?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedFood.isEmpty {
            return trimmedFood
        }
        let trimmedSource = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedSource.isEmpty ? "Apple Health" : trimmedSource
    }

    static func groupExternalEntries(
        _ entries: [ExternalProteinEntry],
        calendar: Calendar = .current
    ) -> [String: [ExternalProteinEntry]] {
        var grouped: [String: [ExternalProteinEntry]] = [:]
        for entry in entries {
            let key = ProteinDayKey.key(for: entry.timestamp, calendar: calendar)
            grouped[key, default: []].append(entry)
        }
        for key in grouped.keys {
            grouped[key]?.sort { $0.timestamp > $1.timestamp }
        }
        return grouped
    }

    static func externalGramsByDay(
        from entriesByDay: [String: [ExternalProteinEntry]]
    ) -> [String: Int] {
        var totals: [String: Int] = [:]
        for (key, entries) in entriesByDay {
            let sum = entries.reduce(0) { $0 + $1.grams }
            if sum > 0 {
                totals[key] = sum
            }
        }
        return totals
    }

    /// Reconciles our app's existing HealthKit samples against local entries without creating duplicates.
    static func makeReconciliationPlan(
        localEntries: [ProteinEntry],
        existingOwnSamples: [OwnHealthSampleRecord],
        calendar: Calendar = .current
    ) -> HealthKitReconciliationPlan {
        let localByID = Dictionary(
            localEntries.map { ($0.id.uuidString, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var matchedEntryIDs: Set<String> = []
        var deleteIndices: [Int] = []

        for sample in existingOwnSamples {
            guard let externalUUID = sample.externalUUID,
                  let localEntry = localByID[externalUUID] else {
                deleteIndices.append(sample.sampleIndex)
                continue
            }

            let matchesValues =
                sample.grams == localEntry.grams &&
                sample.foodName == localEntry.name &&
                calendar.isDate(sample.timestamp, inSameDayAs: localEntry.timestamp)

            if matchesValues && !matchedEntryIDs.contains(externalUUID) {
                matchedEntryIDs.insert(externalUUID)
            } else {
                deleteIndices.append(sample.sampleIndex)
            }
        }

        let entriesToSave = localEntries.filter { !matchedEntryIDs.contains($0.id.uuidString) }
        return HealthKitReconciliationPlan(
            deleteIndices: deleteIndices,
            entriesToSave: entriesToSave
        )
    }
}

@MainActor
final class HealthKitProteinManager: ObservableObject {
    @Published private(set) var externalEntriesByDay: [String: [ExternalProteinEntry]] = [:]
    @Published private(set) var externalGramsByDay: [String: Int] = [:]
    @Published private(set) var isSyncing: Bool = false

    #if canImport(HealthKit)
    private var healthStore: HKHealthStore?
    #endif

    private var pendingOperation: Task<Void, Never>?

    static var isHealthDataAvailable: Bool {
        #if canImport(HealthKit)
        HKHealthStore.isHealthDataAvailable()
        #else
        false
        #endif
    }

    var isWriteAuthorizedWithoutPrompting: Bool {
        #if canImport(HealthKit)
        guard Self.isHealthDataAvailable else { return false }
        let proteinType = HKQuantityType(.dietaryProtein)
        return store().authorizationStatus(for: proteinType) == .sharingAuthorized
        #else
        return false
        #endif
    }

    func externalEntries(for day: Date, calendar: Calendar = .current) -> [ExternalProteinEntry] {
        let key = ProteinDayKey.key(for: day, calendar: calendar)
        return externalEntriesByDay[key] ?? []
    }

    func clearExternalCache() {
        externalEntriesByDay = [:]
        externalGramsByDay = [:]
    }

    func requestAuthorization() async -> Bool {
        #if canImport(HealthKit)
        guard Self.isHealthDataAvailable else { return false }
        let proteinType = HKQuantityType(.dietaryProtein)
        let healthStore = store()
        do {
            try await healthStore.requestAuthorization(toShare: [proteinType], read: [proteinType])
            return healthStore.authorizationStatus(for: proteinType) == .sharingAuthorized
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    /// Reads external dietary protein samples for the visible date range and optionally reconciles local entries.
    func syncVisibleDates(
        from startDate: Date,
        through endDate: Date,
        localEntriesByDay: [String: [ProteinEntry]],
        reconcileLocalEntries: Bool,
        calendar: Calendar = .current
    ) async {
        await enqueueOperation {
            await self.performSyncVisibleDates(
                from: startDate,
                through: endDate,
                localEntriesByDay: localEntriesByDay,
                reconcileLocalEntries: reconcileLocalEntries,
                calendar: calendar
            )
        }
    }

    func saveEntry(_ entry: ProteinEntry) async {
        await enqueueOperation {
            await self.performSaveEntry(entry)
        }
    }

    func updateEntry(_ entry: ProteinEntry) async {
        await enqueueOperation {
            await self.performUpdateEntry(entry)
        }
    }

    func deleteEntry(id: UUID) async {
        await enqueueOperation {
            await self.performDeleteEntry(id: id)
        }
    }

    func deleteEntries(on day: Date, calendar: Calendar = .current) async {
        await enqueueOperation {
            await self.performDeleteEntries(on: day, calendar: calendar)
        }
    }

    // MARK: - Operation Queue

    private func enqueueOperation(_ work: @escaping @MainActor () async -> Void) async {
        let previous = pendingOperation
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        pendingOperation = task
        await task.value
    }

    // MARK: - HealthKit Implementation

    #if canImport(HealthKit)
    private func store() -> HKHealthStore {
        if let healthStore {
            return healthStore
        }
        let created = HKHealthStore()
        healthStore = created
        return created
    }

    private func makeQuantitySample(for entry: ProteinEntry) -> HKQuantitySample {
        let proteinType = HKQuantityType(.dietaryProtein)
        let quantity = HKQuantity(unit: .gram(), doubleValue: Double(entry.grams))
        let metadata: [String: Any] = [
            HKMetadataKeyExternalUUID: entry.id.uuidString,
            HKMetadataKeyFoodType: entry.name
        ]
        return HKQuantitySample(
            type: proteinType,
            quantity: quantity,
            start: entry.timestamp,
            end: entry.timestamp,
            metadata: metadata
        )
    }

    private func performSyncVisibleDates(
        from startDate: Date,
        through endDate: Date,
        localEntriesByDay: [String: [ProteinEntry]],
        reconcileLocalEntries: Bool,
        calendar: Calendar
    ) async {
        guard Self.isHealthDataAvailable else { return }

        isSyncing = true
        defer { isSyncing = false }

        let healthStore = store()
        let proteinType = HKQuantityType(.dietaryProtein)
        let normalizedStart = ProteinDayKey.normalize(startDate, calendar: calendar)
        let normalizedEnd = ProteinDayKey.normalize(endDate, calendar: calendar)
        let exclusiveEnd = calendar.date(byAdding: .day, value: 1, to: normalizedEnd) ?? endDate

        let datePredicate = HKQuery.predicateForSamples(
            withStart: normalizedStart,
            end: exclusiveEnd,
            options: .strictStartDate
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: proteinType, predicate: datePredicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
        )

        do {
            let samples = try await descriptor.result(for: healthStore)
            let ownSource = HKSource.default()

            var externalEntries: [ExternalProteinEntry] = []
            var ownSamples: [HKQuantitySample] = []

            for sample in samples {
                if sample.sourceRevision.source == ownSource {
                    ownSamples.append(sample)
                } else {
                    let doubleGrams = sample.quantity.doubleValue(for: .gram())
                    guard let roundedGrams = HealthKitProteinMerge.roundedGrams(from: doubleGrams) else {
                        continue
                    }
                    let sourceName = sample.sourceRevision.source.name
                    let foodMeta = sample.metadata?[HKMetadataKeyFoodType] as? String
                    let title = HealthKitProteinMerge.externalTitle(
                        foodTypeMetadata: foodMeta,
                        sourceName: sourceName
                    )
                    externalEntries.append(
                        ExternalProteinEntry(
                            id: sample.uuid.uuidString,
                            title: title,
                            sourceName: sourceName.isEmpty ? "Apple Health" : sourceName,
                            grams: roundedGrams,
                            timestamp: sample.startDate
                        )
                    )
                }
            }

            let grouped = HealthKitProteinMerge.groupExternalEntries(externalEntries, calendar: calendar)
            externalEntriesByDay = grouped
            externalGramsByDay = HealthKitProteinMerge.externalGramsByDay(from: grouped)

            if reconcileLocalEntries,
               healthStore.authorizationStatus(for: proteinType) == .sharingAuthorized {
                let localEntriesInRange = localEntriesByDay.values
                    .flatMap { $0 }
                    .filter { $0.timestamp >= normalizedStart && $0.timestamp < exclusiveEnd }

                let ownRecords = ownSamples.enumerated().map { index, sample in
                    OwnHealthSampleRecord(
                        sampleIndex: index,
                        externalUUID: sample.metadata?[HKMetadataKeyExternalUUID] as? String,
                        grams: Int(sample.quantity.doubleValue(for: .gram()).rounded()),
                        foodName: sample.metadata?[HKMetadataKeyFoodType] as? String,
                        timestamp: sample.startDate
                    )
                }

                let plan = HealthKitProteinMerge.makeReconciliationPlan(
                    localEntries: localEntriesInRange,
                    existingOwnSamples: ownRecords,
                    calendar: calendar
                )

                let samplesToDelete = plan.deleteIndices.map { ownSamples[$0] }
                if !samplesToDelete.isEmpty {
                    try await healthStore.delete(samplesToDelete)
                }

                let samplesToSave = plan.entriesToSave.map { makeQuantitySample(for: $0) }
                if !samplesToSave.isEmpty {
                    try await healthStore.save(samplesToSave)
                }
            }
        } catch {
            // Keep local entries intact if HealthKit is unavailable or protected while locked.
        }
    }

    private func performSaveEntry(_ entry: ProteinEntry) async {
        guard Self.isHealthDataAvailable else { return }
        let healthStore = store()
        let proteinType = HKQuantityType(.dietaryProtein)
        guard healthStore.authorizationStatus(for: proteinType) == .sharingAuthorized else { return }

        do {
            try await healthStore.save(makeQuantitySample(for: entry))
        } catch {
            // Ignore write errors silently so local persistence remains authoritative.
        }
    }

    private func performUpdateEntry(_ entry: ProteinEntry) async {
        guard Self.isHealthDataAvailable else { return }
        let healthStore = store()
        let proteinType = HKQuantityType(.dietaryProtein)
        guard healthStore.authorizationStatus(for: proteinType) == .sharingAuthorized else { return }

        do {
            let matchingOwnSamples = try await queryOwnSamples(matchingExternalUUID: entry.id)
            if !matchingOwnSamples.isEmpty {
                try await healthStore.delete(matchingOwnSamples)
            }
            try await healthStore.save(makeQuantitySample(for: entry))
        } catch {
            // Ignore write errors silently so local persistence remains authoritative.
        }
    }

    private func performDeleteEntry(id: UUID) async {
        guard Self.isHealthDataAvailable else { return }
        let healthStore = store()
        let proteinType = HKQuantityType(.dietaryProtein)
        guard healthStore.authorizationStatus(for: proteinType) == .sharingAuthorized else { return }

        do {
            let matchingOwnSamples = try await queryOwnSamples(matchingExternalUUID: id)
            if !matchingOwnSamples.isEmpty {
                try await healthStore.delete(matchingOwnSamples)
            }
        } catch {
            // Ignore delete errors silently so local persistence remains authoritative.
        }
    }

    private func performDeleteEntries(on day: Date, calendar: Calendar) async {
        guard Self.isHealthDataAvailable else { return }
        let healthStore = store()
        let proteinType = HKQuantityType(.dietaryProtein)
        guard healthStore.authorizationStatus(for: proteinType) == .sharingAuthorized else { return }

        let dayStart = ProteinDayKey.normalize(day, calendar: calendar)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return }

        let datePredicate = HKQuery.predicateForSamples(
            withStart: dayStart,
            end: dayEnd,
            options: .strictStartDate
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: proteinType, predicate: datePredicate)],
            sortDescriptors: []
        )

        do {
            let samples = try await descriptor.result(for: healthStore)
            let ownSource = HKSource.default()
            let ownSamples = samples.filter { $0.sourceRevision.source == ownSource }
            if !ownSamples.isEmpty {
                try await healthStore.delete(ownSamples)
            }
        } catch {
            // Ignore delete errors silently so local persistence remains authoritative.
        }
    }

    private func queryOwnSamples(matchingExternalUUID id: UUID) async throws -> [HKQuantitySample] {
        let healthStore = store()
        let proteinType = HKQuantityType(.dietaryProtein)
        let metadataPredicate = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeyExternalUUID,
            allowedValues: [id.uuidString]
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: proteinType, predicate: metadataPredicate)],
            sortDescriptors: []
        )
        let samples = try await descriptor.result(for: healthStore)
        let ownSource = HKSource.default()
        return samples.filter { $0.sourceRevision.source == ownSource }
    }
    #else
    private func performSyncVisibleDates(
        from startDate: Date,
        through endDate: Date,
        localEntriesByDay: [String: [ProteinEntry]],
        reconcileLocalEntries: Bool,
        calendar: Calendar
    ) async {}

    private func performSaveEntry(_ entry: ProteinEntry) async {}
    private func performUpdateEntry(_ entry: ProteinEntry) async {}
    private func performDeleteEntry(id: UUID) async {}
    private func performDeleteEntries(on day: Date, calendar: Calendar) async {}
    #endif
}
