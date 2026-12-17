//
//  ProteinEstimatorService.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/14/26.
//

import Foundation
#if canImport(FirebaseCore)
import FirebaseCore
#endif
#if canImport(FirebaseAILogic)
import FirebaseAILogic
#endif

enum ProteinEstimatorError: LocalizedError, Equatable, Sendable {
    case emptyFoodDescription
    case firebaseNotConfigured
    case sdkUnavailable
    case invalidResponse
    case requestFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyFoodDescription:
            return "Enter a food description first."
        case .firebaseNotConfigured:
            return "Gemini isn't configured yet — enter grams manually."
        case .sdkUnavailable:
            return "Gemini estimation is unavailable — enter grams manually."
        case .invalidResponse:
            return "Couldn't estimate protein — enter grams manually."
        case .requestFailed:
            return "Couldn't reach Gemini — enter grams manually."
        }
    }
}

enum ProteinEstimationParser {
    /// Extracts a valid integer protein gram estimate (1...5000) from a model text response.
    static func parseEstimatedGrams(from responseText: String) -> Int? {
        let trimmed = responseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let direct = ProteinInputParser.parseGrams(from: trimmed) {
            return direct
        }

        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let regex = try? NSRegularExpression(pattern: #"\d+(?:\.\d+)?"#),
              let match = regex.firstMatch(in: trimmed, range: range),
              let swiftRange = Range(match.range, in: trimmed),
              let value = Double(trimmed[swiftRange]),
              value > 0,
              value <= 5000 else {
            return nil
        }

        let rounded = Int(value.rounded())
        return (1...5000).contains(rounded) ? rounded : nil
    }
}

struct ProteinEstimatorService: Sendable {
    static let modelName = "gemini-3.5-flash-lite"

    private static let systemPrompt = """
    You estimate dietary protein in grams from a single food description. \
    Reply with ONLY a single positive whole integer representing grams of protein (for example: 28). \
    Do not include units, words, punctuation, or explanation.
    """

    func estimateProteinGrams(for foodDescription: String) async throws -> Int {
        let trimmedFood = foodDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedFood.isEmpty else {
            throw ProteinEstimatorError.emptyFoodDescription
        }

        #if canImport(FirebaseAILogic) && canImport(FirebaseCore)
        if FirebaseApp.app() == nil {
            guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else {
                throw ProteinEstimatorError.firebaseNotConfigured
            }
            FirebaseApp.configure()
        }

        let generationConfig = GenerationConfig(
            temperature: 0.1,
            maxOutputTokens: 32
        )
        let model = FirebaseAI.firebaseAI().generativeModel(
            modelName: Self.modelName,
            generationConfig: generationConfig,
            systemInstruction: ModelContent(role: "system", parts: Self.systemPrompt)
        )

        do {
            let response = try await model.generateContent(trimmedFood)
            guard let text = response.text,
                  let grams = ProteinEstimationParser.parseEstimatedGrams(from: text) else {
                throw ProteinEstimatorError.invalidResponse
            }
            return grams
        } catch let error as ProteinEstimatorError {
            throw error
        } catch {
            throw ProteinEstimatorError.requestFailed(error.localizedDescription)
        }
        #else
        throw ProteinEstimatorError.sdkUnavailable
        #endif
    }
}
