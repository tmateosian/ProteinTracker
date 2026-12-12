//
//  ContentView.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/8/26.
//

import SwiftUI

struct ProteinEntry: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let grams: Int
    let timestamp: Date

    init(id: UUID = UUID(), name: String, grams: Int, timestamp: Date = Date()) {
        self.id = id
        self.name = name
        self.grams = grams
        self.timestamp = timestamp
    }
}

private struct QuickProteinPreset: Identifiable {
    let id = UUID()
    let title: String
    let grams: Int
    let symbol: String
}

struct ContentView: View {
    private enum FocusedField: Hashable {
        case food
        case grams
    }

    @AppStorage("dailyProteinGoal") private var dailyGoal: Int = 150
    @AppStorage("todayProteinEntriesJSON") private var entriesJSON: String = "[]"

    @State private var foodInput: String = ""
    @State private var gramsInput: String = ""
    @State private var isEditingGoal: Bool = false
    @State private var showingResetAlert: Bool = false
    @FocusState private var focusedField: FocusedField?

    private let quickPresets: [QuickProteinPreset] = [
        QuickProteinPreset(title: "Shake", grams: 25, symbol: "bolt.fill"),
        QuickProteinPreset(title: "Chicken/Meat", grams: 30, symbol: "fork.knife"),
        QuickProteinPreset(title: "Egg", grams: 6, symbol: "oval.fill")
    ]

    var body: some View {
        let currentEntries = Self.decodeEntries(from: entriesJSON)
        let consumed = currentEntries.reduce(0) { $0 + $1.grams }

        ScrollView {
            VStack(spacing: 20) {
                headerBar
                burnDownHeroCard(consumed: consumed)
                entryControlsCard
                dailyLogCard(entries: currentEntries)
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding()
        }
        .alert("Reset Today's Log?", isPresented: $showingResetAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Day", role: .destructive) {
                resetDay()
            }
        } message: {
            Text("This will clear all \(currentEntries.count) logged \(currentEntries.count == 1 ? "entry" : "entries") (\(consumed)g) and restore your remaining target to \(dailyGoal)g.")
        }
    }

    // MARK: - Header & Goal Adjustment

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Protein Tracker")
                    .font(.title2.bold())
                Text(Date.now.formatted(date: .abbreviated, time: .omitted))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                isEditingGoal = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "target")
                    Text("Goal: \(dailyGoal)g")
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
                .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isEditingGoal, arrowEdge: .top) {
                goalEditorPopover
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private var goalEditorPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Daily Protein Goal")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    isEditingGoal = false
                }
                .font(.subheadline.weight(.semibold))
            }

            HStack {
                Text("\(dailyGoal) g")
                    .font(.title2.bold().monospacedDigit())
                    .contentTransition(.numericText())
                Spacer()
                Stepper("", value: $dailyGoal, in: 20...500, step: 5)
                    .labelsHidden()
            }

            HStack(spacing: 8) {
                ForEach([120, 150, 180, 200], id: \.self) { presetGoal in
                    Button("\(presetGoal)g") {
                        withAnimation(.snappy) {
                            dailyGoal = presetGoal
                        }
                    }
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        dailyGoal == presetGoal
                            ? Color.accentColor.opacity(0.18)
                            : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .foregroundStyle(dailyGoal == presetGoal ? Color.accentColor : .primary)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(width: 260)
    }

    private var parsedGrams: Int? {
        let cleaned = gramsInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "g", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawValue = Double(cleaned), rawValue > 0, rawValue <= 5000 else {
            return nil
        }
        let rounded = Int(rawValue.rounded())
        return rounded > 0 ? rounded : nil
    }

    // MARK: - Burn-Down Hero Display

    private func burnDownHeroCard(consumed: Int) -> some View {
        let remaining = max(0, dailyGoal - consumed)
        let surplus = max(0, consumed - dailyGoal)
        let isGoalReached = consumed >= dailyGoal
        let progress = dailyGoal > 0 ? min(1.0, Double(consumed) / Double(dailyGoal)) : 1.0
        let statusColor: Color = isGoalReached ? .green : .accentColor

        return VStack(spacing: 18) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 16)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        statusColor.gradient,
                        style: StrokeStyle(lineWidth: 16, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.45, dampingFraction: 0.82), value: progress)

                VStack(spacing: 4) {
                    if isGoalReached {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.green)

                        Text("Goal Reached")
                            .font(.headline.bold())

                        Text(surplus > 0 ? "+\(surplus)g surplus" : "Target hit")
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(.green)
                            .contentTransition(.numericText())
                    } else {
                        Text("REMAINING")
                            .font(.caption2.weight(.semibold))
                            .tracking(1.0)
                            .foregroundStyle(.secondary)

                        Text("\(remaining)g")
                            .font(.system(size: 42, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())

                        Text("of \(dailyGoal)g goal")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(width: 176, height: 176)

            VStack(spacing: 10) {
                ProgressView(value: progress)
                    .tint(statusColor)
                    .animation(.spring(response: 0.45, dampingFraction: 0.82), value: progress)

                HStack {
                    statColumn(
                        label: "Consumed",
                        value: "\(consumed)g",
                        highlight: .primary
                    )

                    Divider()
                        .frame(height: 28)

                    statColumn(
                        label: surplus > 0 ? "Surplus" : "Remaining",
                        value: surplus > 0 ? "+\(surplus)g" : "\(remaining)g",
                        highlight: isGoalReached ? .green : .accentColor
                    )

                    Divider()
                        .frame(height: 28)

                    statColumn(
                        label: "Progress",
                        value: "\(Int((progress * 100).rounded()))%",
                        highlight: .secondary
                    )
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(cardBackground)
    }

    private func statColumn(label: String, value: String, highlight: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.bold().monospacedDigit())
                .foregroundStyle(highlight)
                .contentTransition(.numericText())
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Hybrid Entry Controls

    private var entryControlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quick Add")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                ForEach(quickPresets) { preset in
                    Button {
                        logFood(name: preset.title, grams: preset.grams)
                    } label: {
                        VStack(spacing: 4) {
                            HStack(spacing: 4) {
                                Image(systemName: preset.symbol)
                                    .font(.caption)
                                Text("+\(preset.grams)g")
                                    .font(.subheadline.bold().monospacedDigit())
                            }
                            .foregroundStyle(Color.accentColor)

                            Text(preset.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 6)
                        .background(
                            Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            // Structured cleanly so a Gemini API auto-estimate call can populate `gramsInput` from `foodInput`.
            VStack(alignment: .leading, spacing: 10) {
                Text("Log Food")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("What did you eat?", text: $foodInput)
                        .textFieldStyle(.plain)
                        .focused($focusedField, equals: .food)
                        .submitLabel(.next)
                        .onSubmit {
                            if parsedGrams != nil {
                                addCustomEntry()
                            } else {
                                focusedField = .grams
                            }
                        }

                    if !foodInput.isEmpty {
                        Button {
                            foodInput = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear food description")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(fieldBackground)

                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        TextField("Grams", text: $gramsInput)
                            .textFieldStyle(.plain)
                            .monospacedDigit()
                            .focused($focusedField, equals: .grams)
                            .submitLabel(.done)
                            .onSubmit {
                                addCustomEntry()
                            }
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif

                        Text("g")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(fieldBackground)

                    Button {
                        addCustomEntry()
                    } label: {
                        Text("Add")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(parsedGrams == nil)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    // MARK: - Daily Log

    private func dailyLogCard(entries: [ProteinEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Text("Today's Log")
                        .font(.headline)

                    if !entries.isEmpty {
                        Text("\(entries.count)")
                            .font(.caption.bold().monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                Button("Reset Day", role: .destructive) {
                    showingResetAlert = true
                }
                .font(.subheadline.weight(.medium))
                .buttonStyle(.borderless)
                .disabled(entries.isEmpty)
            }

            if entries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("No entries logged today")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Tap a quick button or enter a food above to start burning down your goal.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        entryRow(entry)

                        if index < entries.count - 1 {
                            Divider()
                                .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func entryRow(_ entry: ProteinEntry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)

                Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("+\(entry.grams)g")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(.primary)

            Button(role: .destructive) {
                deleteEntry(entry)
            } label: {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .padding(6)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete \(entry.name)")
        }
        .padding(.vertical, 6)
    }

    // MARK: - Styling Helpers

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color.secondary.opacity(0.09))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.05))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
    }

    // MARK: - Actions & Persistence

    private func addCustomEntry() {
        guard let grams = parsedGrams else { return }
        let trimmedName = foodInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let entryName = trimmedName.isEmpty ? "Protein Entry" : trimmedName

        logFood(name: entryName, grams: grams)
        foodInput = ""
        gramsInput = ""
        focusedField = nil
    }

    private func logFood(name: String, grams: Int) {
        guard grams > 0 else { return }
        var updated = Self.decodeEntries(from: entriesJSON)
        updated.insert(ProteinEntry(name: name, grams: grams), at: 0)
        saveEntries(updated)
    }

    private func deleteEntry(_ entry: ProteinEntry) {
        let updated = Self.decodeEntries(from: entriesJSON).filter { $0.id != entry.id }
        saveEntries(updated)
    }

    private func resetDay() {
        saveEntries([])
    }

    private func saveEntries(_ updated: [ProteinEntry]) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            entriesJSON = Self.encodeEntries(updated)
        }
    }

    private static func decodeEntries(from json: String) -> [ProteinEntry] {
        guard let data = json.data(using: .utf8), !data.isEmpty else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ProteinEntry].self, from: data)) ?? []
    }

    private static func encodeEntries(_ entries: [ProteinEntry]) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entries),
              let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }
}

#Preview {
    ContentView()
}
