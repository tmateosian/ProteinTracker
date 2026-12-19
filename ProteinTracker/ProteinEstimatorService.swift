//
//  ProteinEstimatorService.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/14/26.
//

import Foundation
import os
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
        case .requestFailed(let summary):
            return summary.isEmpty
                ? "Couldn't reach Gemini — enter grams manually."
                : summary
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

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.mateosian.ProteinTracker",
        category: "ProteinEstimator"
    )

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
        await MainActor.run {
            FirebaseBootstrap.configureIfNeeded()
        }
        guard await MainActor.run(body: { FirebaseBootstrap.isConfigured }) else {
            Self.logger.error("Gemini estimation aborted: GoogleService-Info.plist missing or FirebaseApp not configured.")
            throw ProteinEstimatorError.firebaseNotConfigured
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
                let rawText = response.text ?? "<nil>"
                Self.logger.error("Gemini returned unparseable response for model \(Self.modelName, privacy: .public): \(rawText, privacy: .public)")
                #if DEBUG
                print("[ProteinEstimator] Unparseable response for \(Self.modelName): \(rawText)")
                #endif
                throw ProteinEstimatorError.invalidResponse
            }
            return grams
        } catch let error as ProteinEstimatorError {
            throw error
        } catch {
            let diagnostic = Self.describeError(error)
            Self.logger.error("Gemini request failed (\(Self.modelName, privacy: .public)): \(diagnostic.consoleDetail, privacy: .public)")
            #if DEBUG
            print("[ProteinEstimator] Gemini request failed (\(Self.modelName)): \(diagnostic.consoleDetail)")
            #endif
            throw ProteinEstimatorError.requestFailed(diagnostic.userSummary)
        }
        #else
        throw ProteinEstimatorError.sdkUnavailable
        #endif
    }

    #if canImport(FirebaseAILogic)
    private static func describeError(_ error: Error) -> (consoleDetail: String, userSummary: String) {
        if let genError = error as? GenerateContentError {
            switch genError {
            case .internalError(let underlying):
                let nsError = underlying as NSError
                let nested = (nsError.userInfo[NSUnderlyingErrorKey] as? NSError)
                let nestedInfo = nested.map { " | underlying=\($0.domain) (\($0.code)): \($0.localizedDescription)" } ?? ""
                let detail = "GenerateContentError.internalError domain=\(nsError.domain) code=\(nsError.code) description=\(nsError.localizedDescription)\(nestedInfo) | raw=\(String(reflecting: underlying))"

                let summary: String
                if nsError.domain == NSURLErrorDomain {
                    summary = "Network error (\(nsError.code)) — enter grams manually."
                } else if (400...599).contains(nsError.code) {
                    summary = "Gemini error (HTTP \(nsError.code)) — enter grams manually."
                } else {
                    summary = "Gemini error (\(nsError.domain) \(nsError.code)) — enter grams manually."
                }
                return (detail, summary)

            case .promptBlocked(let response):
                let reason = String(describing: response.promptFeedback?.blockReason)
                return ("Prompt blocked: \(reason)", "Prompt blocked — enter grams manually.")

            case .responseStoppedEarly(let reason, _):
                return ("Response stopped early: \(reason)", "Incomplete Gemini response — enter grams manually.")

            case .promptImageContentError(let underlying):
                let nsError = underlying as NSError
                return ("Prompt content error \(nsError.domain) (\(nsError.code)): \(nsError.localizedDescription)", "Couldn't process prompt — enter grams manually.")
            }
        }

        let nsError = error as NSError
        let detail = "\(nsError.domain) (\(nsError.code)): \(nsError.localizedDescription) | raw=\(String(reflecting: error))"
        let summary = nsError.domain == NSURLErrorDomain
            ? "Network error (\(nsError.code)) — enter grams manually."
            : "Gemini error (\(nsError.code)) — enter grams manually."
        return (detail, summary)
    }
    #endif
}
