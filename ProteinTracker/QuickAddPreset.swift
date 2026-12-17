//
//  QuickAddPreset.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/14/26.
//

import Foundation

struct QuickAddPreset: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    var grams: Int
    var symbol: String
    var sortOrder: Int
    var usageCount: Int

    init(
        id: UUID = UUID(),
        title: String,
        grams: Int,
        symbol: String,
        sortOrder: Int = 0,
        usageCount: Int = 0
    ) {
        self.id = id
        self.title = title
        self.grams = grams
        self.symbol = symbol
        self.sortOrder = sortOrder
        self.usageCount = usageCount
    }

    static let defaultPresets: [QuickAddPreset] = [
        QuickAddPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
            title: "Protein bar or Yogurt",
            grams: 20,
            symbol: "bolt.fill",
            sortOrder: 0
        ),
        QuickAddPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            title: "RX Bar",
            grams: 12,
            symbol: "leaf.fill",
            sortOrder: 1
        ),
        QuickAddPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            title: "Protein Shake",
            grams: 30,
            symbol: "waterbottle.fill",
            sortOrder: 2
        ),
        QuickAddPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111104")!,
            title: "1 Egg/Egg White",
            grams: 6,
            symbol: "oval.fill",
            sortOrder: 3
        ),
        QuickAddPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111105")!,
            title: "4oz Chicken/Steak",
            grams: 30,
            symbol: "fork.knife",
            sortOrder: 4
        ),
        QuickAddPreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111106")!,
            title: "1/2 Cup Cottage Cheese",
            grams: 14,
            symbol: "drop.fill",
            sortOrder: 5
        )
    ]
}

enum QuickAddPresetCodec {
    private static let proteinBarPresetID = UUID(uuidString: "11111111-1111-1111-1111-111111111101")!
    private static let proteinShakePresetID = UUID(uuidString: "11111111-1111-1111-1111-111111111103")!

    static func decode(from json: String) -> [QuickAddPreset] {
        guard let data = json.data(using: .utf8),
              !data.isEmpty,
              let decoded = try? JSONDecoder().decode([QuickAddPreset].self, from: data),
              !decoded.isEmpty else {
            return QuickAddPreset.defaultPresets
        }
        return decoded
            .map { preset in
                var migrated = preset
                if migrated.id == proteinBarPresetID && migrated.title == "Protein Bar" {
                    migrated.title = "Protein bar or Yogurt"
                }
                if migrated.id == proteinShakePresetID && migrated.symbol == "cup.and.saucer.fill" {
                    migrated.symbol = "waterbottle.fill"
                }
                return migrated
            }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    static func encode(_ presets: [QuickAddPreset]) -> String {
        guard let data = try? JSONEncoder().encode(presets),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    static func recordingUsage(of presetID: UUID, in presets: [QuickAddPreset]) -> [QuickAddPreset] {
        presets.map { preset in
            guard preset.id == presetID else { return preset }
            var updated = preset
            updated.usageCount += 1
            return updated
        }
    }
}
