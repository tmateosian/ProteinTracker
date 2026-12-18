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

    /// Builds exactly 7 consecutive daily summaries ending on `selectedDate` (`selectedDate - 6` through `selectedDate`).
    static func chartDays(
        endingOn selectedDate: Date,
        in entriesByDay: [String: [ProteinEntry]],
        extraGramsByDay: [String: Int] = [:],
        calendar: Calendar = .current
    ) -> [DailyProteinSummary] {
        let normalizedSelected = ProteinDayKey.normalize(selectedDate, calendar: calendar)
        return (-6...0).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: normalizedSelected) else {
                return nil
            }
            let normalizedDay = ProteinDayKey.normalize(day, calendar: calendar)
            let key = ProteinDayKey.key(for: normalizedDay, calendar: calendar)
            let dayEntries = entriesByDay[key] ?? []
            let localTotal = dayEntries.reduce(0) { $0 + $1.grams }
            let extraTotal = max(0, extraGramsByDay[key] ?? 0)
            return DailyProteinSummary(
                dayKey: key,
                date: normalizedDay,
                totalGrams: localTotal + extraTotal,
                entryCount: dayEntries.count
            )
        }
    }
}
