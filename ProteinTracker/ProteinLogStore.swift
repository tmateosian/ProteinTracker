//
//  ProteinLogStore.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/13/26.
//

import Foundation

struct ProteinEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var grams: Int
    let timestamp: Date

    init(id: UUID = UUID(), name: String, grams: Int, timestamp: Date = Date()) {
        self.id = id
        self.name = name
        self.grams = grams
        self.timestamp = timestamp
    }
}

struct DailyProteinSummary: Identifiable, Equatable, Sendable {
    var id: String { dayKey }
    let dayKey: String
    let date: Date
    let totalGrams: Int
    let entryCount: Int
}

enum ProteinInputParser {
    /// Parses a positive integer gram value (1...5000) from user text, ignoring optional trailing "g".
    static func parseGrams(from input: String) -> Int? {
        let cleaned = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "g", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawValue = Double(cleaned), rawValue > 0, rawValue <= 5000 else {
            return nil
        }
        let rounded = Int(rawValue.rounded())
        return rounded > 0 ? rounded : nil
    }
}

enum ProteinDayKey {
    /// Normalizes any date to the start of its calendar day.
    static func normalize(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    /// Clamps a candidate date so it cannot exceed today's normalized start of day.
    static func clampToToday(_ date: Date, today: Date = Date(), calendar: Calendar = .current) -> Date {
        let normalizedCandidate = normalize(date, calendar: calendar)
        let normalizedToday = normalize(today, calendar: calendar)
        return min(normalizedCandidate, normalizedToday)
    }

    /// Produces a stable local calendar key ("yyyy-MM-dd") from `startOfDay(for:)`.
    static func key(for date: Date, calendar: Calendar = .current) -> String {
        let start = normalize(date, calendar: calendar)
        let components = calendar.dateComponents([.year, .month, .day], from: start)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Parses a "yyyy-MM-dd" key back into the start of that calendar day.
    static func date(from key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else {
            return nil
        }
        return normalize(date, calendar: calendar)
    }

    /// Builds a timestamp on `targetDay` using the current time-of-day when `targetDay` is in the past.
    static func entryTimestamp(for targetDay: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let normalizedTarget = normalize(targetDay, calendar: calendar)
        let normalizedToday = normalize(now, calendar: calendar)
        if calendar.isDate(normalizedTarget, inSameDayAs: normalizedToday) {
            return now
        }
        let timeComponents = calendar.dateComponents([.hour, .minute, .second], from: now)
        if let combined = calendar.date(
            bySettingHour: timeComponents.hour ?? 12,
            minute: timeComponents.minute ?? 0,
            second: timeComponents.second ?? 0,
            of: normalizedTarget
        ), calendar.isDate(combined, inSameDayAs: normalizedTarget) {
            return combined
        }
        return calendar.date(byAdding: .hour, value: 12, to: normalizedTarget) ?? normalizedTarget
    }
}

enum ProteinLogCodec {
    static func decodeByDay(from json: String) -> [String: [ProteinEntry]] {
        guard let data = json.data(using: .utf8), !data.isEmpty else {
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([String: [ProteinEntry]].self, from: data)) ?? [:]
    }

    static func encodeByDay(_ entriesByDay: [String: [ProteinEntry]]) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(entriesByDay),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }

    /// Migrates legacy single-array storage into per-day buckets grouped by each entry's timestamp day.
    static func migrateLegacyEntries(from legacyJSON: String, calendar: Calendar = .current) -> [String: [ProteinEntry]] {
        guard let data = legacyJSON.data(using: .utf8), !data.isEmpty else {
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let legacyEntries = try? decoder.decode([ProteinEntry].self, from: data),
              !legacyEntries.isEmpty else {
            return [:]
        }

        var grouped: [String: [ProteinEntry]] = [:]
        for entry in legacyEntries {
            let key = ProteinDayKey.key(for: entry.timestamp, calendar: calendar)
            grouped[key, default: []].append(entry)
        }
        return grouped
    }

    static func entries(
        for day: Date,
        in entriesByDay: [String: [ProteinEntry]],
        calendar: Calendar = .current
    ) -> [ProteinEntry] {
        let key = ProteinDayKey.key(for: day, calendar: calendar)
        return entriesByDay[key] ?? []
    }

    static func totalGrams(
        for day: Date,
        in entriesByDay: [String: [ProteinEntry]],
        calendar: Calendar = .current
    ) -> Int {
        entries(for: day, in: entriesByDay, calendar: calendar)
            .reduce(0) { $0 + $1.grams }
    }

    static func adding(
        _ entry: ProteinEntry,
        on day: Date,
        to entriesByDay: [String: [ProteinEntry]],
        calendar: Calendar = .current
    ) -> [String: [ProteinEntry]] {
        let key = ProteinDayKey.key(for: day, calendar: calendar)
        var updated = entriesByDay
        var dayEntries = updated[key] ?? []
        dayEntries.insert(entry, at: 0)
        updated[key] = dayEntries
        return updated
    }

    static func updating(
        _ entry: ProteinEntry,
        on day: Date,
        in entriesByDay: [String: [ProteinEntry]],
        calendar: Calendar = .current
    ) -> [String: [ProteinEntry]] {
        let key = ProteinDayKey.key(for: day, calendar: calendar)
        guard var dayEntries = entriesByDay[key],
              let index = dayEntries.firstIndex(where: { $0.id == entry.id }) else {
            return entriesByDay
        }
        dayEntries[index] = entry
        var updated = entriesByDay
        updated[key] = dayEntries
        return updated
    }

    static func deleting(
        entryID: UUID,
        on day: Date,
        from entriesByDay: [String: [ProteinEntry]],
        calendar: Calendar = .current
    ) -> [String: [ProteinEntry]] {
        let key = ProteinDayKey.key(for: day, calendar: calendar)
        guard var dayEntries = entriesByDay[key] else {
            return entriesByDay
        }
        dayEntries.removeAll { $0.id == entryID }
        var updated = entriesByDay
        if dayEntries.isEmpty {
            updated.removeValue(forKey: key)
        } else {
            updated[key] = dayEntries
        }
        return updated
    }

    static func clearingDay(
        _ day: Date,
        in entriesByDay: [String: [ProteinEntry]],
        calendar: Calendar = .current
    ) -> [String: [ProteinEntry]] {
        let key = ProteinDayKey.key(for: day, calendar: calendar)
        var updated = entriesByDay
        updated.removeValue(forKey: key)
        return updated
    }

    /// Builds a contiguous series of daily summaries ending on `today`. Days without entries evaluate to 0.
    static func chartDays(
        endingOn today: Date,
        selectedDate: Date,
        minimumDaySpan: Int = 90,
        in entriesByDay: [String: [ProteinEntry]],
        extraGramsByDay: [String: Int] = [:],
        calendar: Calendar = .current
    ) -> [DailyProteinSummary] {
        let normalizedToday = ProteinDayKey.normalize(today, calendar: calendar)
        let normalizedSelected = ProteinDayKey.clampToToday(selectedDate, today: normalizedToday, calendar: calendar)

        let span = max(7, minimumDaySpan)
        let defaultStart = calendar.date(byAdding: .day, value: -(span - 1), to: normalizedToday) ?? normalizedToday
        let earliestLocal = entriesByDay.compactMap { key, entries -> Date? in
            guard !entries.isEmpty else { return nil }
            return ProteinDayKey.date(from: key, calendar: calendar)
        }.min()
        let earliestExtra = extraGramsByDay.compactMap { key, grams -> Date? in
            guard grams > 0 else { return nil }
            return ProteinDayKey.date(from: key, calendar: calendar)
        }.min()
        let earliestStored = [earliestLocal, earliestExtra].compactMap { $0 }.min()

        var startDate = min(defaultStart, normalizedSelected)
        if let earliestStored {
            let paddedEarliest = calendar.date(byAdding: .day, value: -6, to: earliestStored) ?? earliestStored
            startDate = min(startDate, paddedEarliest)
        }
        let paddedSelected = calendar.date(byAdding: .day, value: -6, to: normalizedSelected) ?? normalizedSelected
        startDate = min(startDate, paddedSelected)

        var summaries: [DailyProteinSummary] = []
        var cursor = startDate
        while cursor <= normalizedToday {
            let key = ProteinDayKey.key(for: cursor, calendar: calendar)
            let dayEntries = entriesByDay[key] ?? []
            let localTotal = dayEntries.reduce(0) { $0 + $1.grams }
            let extraTotal = max(0, extraGramsByDay[key] ?? 0)
            summaries.append(
                DailyProteinSummary(
                    dayKey: key,
                    date: cursor,
                    totalGrams: localTotal + extraTotal,
                    entryCount: dayEntries.count
                )
            )
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: cursor), nextDay > cursor else {
                break
            }
            cursor = ProteinDayKey.normalize(nextDay, calendar: calendar)
        }
        return summaries
    }

    /// Returns the leading day key for the 7-day window ending on `today`.
    static func defaultScrollPositionKey(
        endingOn today: Date,
        in chartDays: [DailyProteinSummary],
        visibleCount: Int = 7,
        calendar: Calendar = .current
    ) -> String {
        let normalizedToday = ProteinDayKey.normalize(today, calendar: calendar)
        if let todayIndex = chartDays.firstIndex(where: { calendar.isDate($0.date, inSameDayAs: normalizedToday) }) {
            let leadingIndex = max(0, todayIndex - (visibleCount - 1))
            return chartDays[leadingIndex].dayKey
        }
        let fallbackStart = calendar.date(byAdding: .day, value: -(visibleCount - 1), to: normalizedToday) ?? normalizedToday
        return ProteinDayKey.key(for: fallbackStart, calendar: calendar)
    }

    /// Adjusts the leading visible chart day key only when `targetDate` falls outside the current visible window.
    static func adjustedScrollPositionKey(
        currentLeadingKey: String,
        toReveal targetDate: Date,
        in chartDays: [DailyProteinSummary],
        visibleCount: Int = 7,
        calendar: Calendar = .current
    ) -> String {
        guard !chartDays.isEmpty else { return currentLeadingKey }
        let normalizedTarget = ProteinDayKey.normalize(targetDate, calendar: calendar)
        guard let targetIndex = chartDays.firstIndex(where: { calendar.isDate($0.date, inSameDayAs: normalizedTarget) }) else {
            return currentLeadingKey
        }
        guard let leadingIndex = chartDays.firstIndex(where: { $0.dayKey == currentLeadingKey }) else {
            let newLeading = max(0, targetIndex - (visibleCount - 1))
            return chartDays[newLeading].dayKey
        }
        let trailingIndex = min(chartDays.count - 1, leadingIndex + (visibleCount - 1))
        if targetIndex < leadingIndex {
            return chartDays[targetIndex].dayKey
        }
        if targetIndex > trailingIndex {
            let newLeading = max(0, targetIndex - (visibleCount - 1))
            return chartDays[newLeading].dayKey
        }
        return currentLeadingKey
    }
}
