//
//  ContentView.swift
//  ProteinTracker
//
//  Created by Tim Mateosian on 12/8/26.
//

import Charts
import SwiftUI

struct ContentView: View {
    private enum FocusedField: Hashable {
        case food
        case grams
    }

    private let calendar = Calendar.current
    private let estimatorService = ProteinEstimatorService()
    private let quickPresetColumns = [
        GridItem(.adaptive(minimum: 145), spacing: 10)
    ]

    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("dailyProteinGoal") private var dailyGoal: Int = 150
    @AppStorage("proteinEntriesByDayJSON") private var entriesByDayJSON: String = ""
    @AppStorage("todayProteinEntriesJSON") private var legacyEntriesJSON: String = "[]"
    @AppStorage("appleHealthSyncEnabled") private var appleHealthSyncEnabled: Bool = false
    @AppStorage("quickAddPresetsJSON") private var quickPresetsJSON: String = ""

    @StateObject private var healthManager = HealthKitProteinManager()
    @State private var lastSyncedStartDate: Date?

    @State private var todayStart: Date
    @State private var selectedDate: Date
    @State private var chartScrollPositionKey: String

    @State private var foodInput: String = ""
    @State private var gramsInput: String = ""
    @State private var isEstimatingProtein: Bool = false
    @State private var isAIEstimatedValue: Bool = false
    @State private var estimationErrorMessage: String?
    @State private var suppressNextGramsEditReset: Bool = false
    @State private var estimationTask: Task<Void, Never>?
    @State private var editingEntry: ProteinEntry?
    @State private var isEditingGoal: Bool = false
    @State private var showingResetAlert: Bool = false
    @FocusState private var focusedField: FocusedField?

    private var quickPresets: [QuickAddPreset] {
        QuickAddPresetCodec.decode(from: quickPresetsJSON)
    }

    init() {
        let initialToday = ProteinDayKey.normalize(Date(), calendar: Calendar.current)
        let initialLeadingDay = Calendar.current.date(byAdding: .day, value: -6, to: initialToday) ?? initialToday
        _todayStart = State(initialValue: initialToday)
        _selectedDate = State(initialValue: initialToday)
        _chartScrollPositionKey = State(initialValue: ProteinDayKey.key(for: initialLeadingDay, calendar: Calendar.current))
    }

    private var entriesByDay: [String: [ProteinEntry]] {
        if entriesByDayJSON.isEmpty {
            return ProteinLogCodec.migrateLegacyEntries(from: legacyEntriesJSON, calendar: calendar)
        }
        return ProteinLogCodec.decodeByDay(from: entriesByDayJSON)
    }

    private var isSelectedDateToday: Bool {
        calendar.isDate(selectedDate, inSameDayAs: todayStart)
    }

    private var parsedGrams: Int? {
        ProteinInputParser.parseGrams(from: gramsInput)
    }

    var body: some View {
        let currentByDay = entriesByDay
        let currentEntries = ProteinLogCodec.entries(for: selectedDate, in: currentByDay, calendar: calendar)
        let localConsumed = currentEntries.reduce(0) { $0 + $1.grams }
        let externalEntries = appleHealthSyncEnabled
            ? healthManager.externalEntries(for: selectedDate, calendar: calendar)
            : []
        let externalConsumed = externalEntries.reduce(0) { $0 + $1.grams }
        let consumed = localConsumed + externalConsumed
        let externalGramsByDay = appleHealthSyncEnabled
            ? healthManager.externalGramsByDay
            : [:]
        let chartDays = ProteinLogCodec.chartDays(
            endingOn: todayStart,
            selectedDate: selectedDate,
            in: currentByDay,
            extraGramsByDay: externalGramsByDay,
            calendar: calendar
        )
        let selectedDayKey = ProteinDayKey.key(for: selectedDate, calendar: calendar)

        ScrollView {
            VStack(spacing: 20) {
                headerBar
                dateSwitcherBar(chartDays: chartDays)
                burnDownHeroCard(consumed: consumed)
                entryControlsCard
                if HealthKitProteinManager.isHealthDataAvailable {
                    appleHealthSyncCard
                }
                dailyLogCard(entries: currentEntries, externalEntries: externalEntries)
                weeklyChartCard(
                    chartDays: chartDays,
                    selectedDayKey: selectedDayKey,
                    selectedConsumed: consumed
                )
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding()
        }
        .onAppear {
            migrateLegacyStorageIfNeeded()
            refreshCurrentDayIfNeeded()
            refreshHealthSyncOnLifecycle()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                refreshCurrentDayIfNeeded()
                refreshHealthSyncOnLifecycle()
            }
        }
        .onChange(of: selectedDate) { _, _ in
            if appleHealthSyncEnabled,
               let startDate = visibleSyncStartDate(),
               lastSyncedStartDate.map({ startDate < $0 }) ?? true {
                refreshHealthSyncOnLifecycle()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            refreshCurrentDayIfNeeded()
            refreshHealthSyncOnLifecycle()
        }
        .sheet(item: $editingEntry) { entry in
            EditProteinEntrySheet(entry: entry) { updatedEntry in
                updateEntry(updatedEntry)
            }
        }
        .alert(resetAlertTitle, isPresented: $showingResetAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Day", role: .destructive) {
                resetSelectedDay()
            }
        } message: {
            if externalConsumed > 0 {
                Text("This will clear your \(currentEntries.count) logged \(currentEntries.count == 1 ? "entry" : "entries") (\(localConsumed)g) for \(shortDateLabel(for: selectedDate)). External Apple Health entries (\(externalConsumed)g) are unaffected.")
            } else {
                Text("This will clear all \(currentEntries.count) logged \(currentEntries.count == 1 ? "entry" : "entries") (\(localConsumed)g) for \(shortDateLabel(for: selectedDate)) and restore the remaining target to \(dailyGoal)g.")
            }
        }
    }

    // MARK: - Header & Goal Adjustment

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Protein Tracker")
                    .font(.title2.bold())
                Text(todayStart.formatted(date: .abbreviated, time: .omitted))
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

    // MARK: - Date Switcher

    private func dateSwitcherBar(chartDays: [DailyProteinSummary]) -> some View {
        HStack(spacing: 10) {
            Button {
                stepSelectedDate(by: -1, chartDays: chartDays)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Previous day")

            VStack(spacing: 1) {
                Text(dateSwitcherTitle(for: selectedDate))
                    .font(.headline)
                    .contentTransition(.interpolate)
                if let subtitle = dateSwitcherSubtitle(for: selectedDate) {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)

            if !isSelectedDateToday {
                Button {
                    jumpToToday(chartDays: chartDays)
                } label: {
                    Text("Today")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Jump to today")
            }

            Button {
                stepSelectedDate(by: 1, chartDays: chartDays)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .foregroundStyle(isSelectedDateToday ? .tertiary : .primary)
            }
            .buttonStyle(.plain)
            .disabled(isSelectedDateToday)
            .accessibilityLabel("Next day")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardBackground)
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
            HStack {
                Text("Quick Add")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if !isSelectedDateToday {
                    Text("Logging to \(shortDateLabel(for: selectedDate))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
            }

            LazyVGrid(columns: quickPresetColumns, spacing: 10) {
                ForEach(quickPresets) { preset in
                    Button {
                        logQuickPreset(preset)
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
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 8)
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

            VStack(alignment: .leading, spacing: 10) {
                Text("Log Food")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("What did you eat?", text: $foodInput)
                        .textFieldStyle(.plain)
                        .focused($focusedField, equals: .food)
                        .submitLabel(.next)
                        .onChange(of: foodInput) { _, _ in
                            estimationTask?.cancel()
                            estimationTask = nil
                            isEstimatingProtein = false
                            estimationErrorMessage = nil
                        }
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
                            .onChange(of: gramsInput) { _, _ in
                                if suppressNextGramsEditReset {
                                    suppressNextGramsEditReset = false
                                } else {
                                    isAIEstimatedValue = false
                                    estimationErrorMessage = nil
                                }
                            }
                            .onSubmit {
                                if parsedGrams != nil {
                                    addCustomEntry()
                                }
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
                        if parsedGrams != nil {
                            addCustomEntry()
                        } else if canEstimateProtein {
                            estimateProtein()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if isEstimatingProtein {
                                ProgressView()
                                    .controlSize(.small)
                            } else if canEstimateProtein && parsedGrams == nil {
                                Image(systemName: "sparkles")
                                    .font(.subheadline.weight(.semibold))
                                Text("Est.")
                            } else {
                                Text("Add")
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 52, minHeight: 22)
                        .padding(.horizontal, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(!isPrimaryActionEnabled)
                }

                if isAIEstimatedValue {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                        Text("Estimated by Gemini — review or tap Add")
                            .font(.caption)
                    }
                    .foregroundStyle(.secondary)
                } else if let estimationErrorMessage {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                        Text(estimationErrorMessage)
                            .font(.caption)
                    }
                    .foregroundStyle(.orange)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    // MARK: - Apple Health Sync

    private var healthSyncToggleBinding: Binding<Bool> {
        Binding(
            get: { appleHealthSyncEnabled },
            set: { newValue in
                handleHealthSyncToggleChange(newValue)
            }
        )
    }

    private var appleHealthSyncCard: some View {
        Toggle(isOn: healthSyncToggleBinding) {
            HStack(spacing: 10) {
                Image(systemName: "heart.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.pink)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync with Apple Health")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    if appleHealthSyncEnabled {
                        Text("Reads external sources & saves logged protein")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .tint(.pink)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    // MARK: - Daily Log

    private func dailyLogCard(
        entries: [ProteinEntry],
        externalEntries: [ExternalProteinEntry]
    ) -> some View {
        let totalCount = entries.count + externalEntries.count

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Text(dailyLogTitle)
                        .font(.headline)

                    if totalCount > 0 {
                        Text("\(totalCount)")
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

            if entries.isEmpty && externalEntries.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text(isSelectedDateToday ? "No entries logged today" : "No entries logged for \(shortDateLabel(for: selectedDate))")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Tap a quick button or enter a food above to log protein for this day.")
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

                    if !externalEntries.isEmpty {
                        if !entries.isEmpty {
                            Divider()
                                .padding(.vertical, 8)
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(.pink)
                            Text("Apple Health")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.bottom, 4)

                        ForEach(Array(externalEntries.enumerated()), id: \.element.id) { index, externalEntry in
                            externalEntryRow(externalEntry)

                            if index < externalEntries.count - 1 {
                                Divider()
                                    .padding(.vertical, 4)
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func externalEntryRow(_ entry: ExternalProteinEntry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Text("\(entry.sourceName) · \(entry.timestamp.formatted(date: .omitted, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("+\(entry.grams)g")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    private func entryRow(_ entry: ProteinEntry) -> some View {
        HStack(spacing: 10) {
            Button {
                editingEntry = entry
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)

                        Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text("+\(entry.grams)g")
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                editingEntry = entry
            } label: {
                Image(systemName: "pencil")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Edit \(entry.name)")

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

    // MARK: - 7-Day Scrollable Bar Chart

    private func weeklyChartCard(
        chartDays: [DailyProteinSummary],
        selectedDayKey: String,
        selectedConsumed: Int
    ) -> some View {
        let maxGrams = chartDays.map(\.totalGrams).max() ?? 0
        let yUpperBound = max(60, Int((Double(max(dailyGoal, maxGrams)) * 1.18).rounded(.up)))

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily History")
                        .font(.headline)
                    Text("Swipe horizontally for earlier days · Tap a bar to select")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text("\(shortDateLabel(for: selectedDate)): \(selectedConsumed)g")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)
            }

            Chart {
                RuleMark(x: .value("Selected", selectedDayKey))
                    .foregroundStyle(Color.accentColor.opacity(0.12))
                    .lineStyle(StrokeStyle(lineWidth: 32))

                RuleMark(y: .value("Daily Goal", dailyGoal))
                    .foregroundStyle(Color.secondary.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("Goal \(dailyGoal)g")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                ForEach(chartDays) { day in
                    let isSelected = day.dayKey == selectedDayKey
                    let reachedGoal = day.totalGrams >= dailyGoal && day.totalGrams > 0

                    BarMark(
                        x: .value("Day", day.dayKey),
                        y: .value("Protein", day.totalGrams)
                    )
                    .foregroundStyle(barColor(isSelected: isSelected, reachedGoal: reachedGoal))
                    .cornerRadius(6)
                    .annotation(position: .top, spacing: 4) {
                        Text("\(day.totalGrams)")
                            .font(.caption2.monospacedDigit().weight(isSelected ? .bold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                    }
                }
            }
            .chartScrollableAxes(.horizontal)
            .chartXVisibleDomain(length: 7)
            .chartScrollPosition(x: $chartScrollPositionKey)
            .chartYScale(domain: 0...yUpperBound)
            .chartXAxis {
                AxisMarks(values: chartDays.map(\.dayKey)) { value in
                    if let key = value.as(String.self),
                       let date = ProteinDayKey.date(from: key, calendar: calendar) {
                        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
                        let isToday = calendar.isDate(date, inSameDayAs: todayStart)
                        AxisValueLabel(centered: true, collisionResolution: .disabled) {
                            VStack(spacing: 1) {
                                Text(weekdayAbbreviation(for: date))
                                    .font(.caption2.weight(isSelected ? .bold : .medium))
                                Text(dayNumberLabel(for: date))
                                    .font(.caption2.monospacedDigit().weight(isSelected ? .bold : .regular))
                            }
                            .foregroundStyle(
                                isSelected
                                    ? Color.accentColor
                                    : (isToday ? Color.primary : Color.secondary)
                            )
                            .padding(.top, 2)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel {
                        if let grams = value.as(Int.self) {
                            Text("\(grams)g")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            guard let plotFrame = proxy.plotFrame else { return }
                            let plotOriginX = geometry[plotFrame].origin.x
                            let relativeX = location.x - plotOriginX
                            if let tappedKey = proxy.value(atX: relativeX, as: String.self),
                               let tappedDate = ProteinDayKey.date(from: tappedKey, calendar: calendar) {
                                selectDate(tappedDate, chartDays: chartDays, adjustScrollWindow: false)
                            }
                        }
                }
            }
            .frame(height: 220)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func barColor(isSelected: Bool, reachedGoal: Bool) -> Color {
        if isSelected {
            return reachedGoal ? .green : .accentColor
        }
        return reachedGoal ? .green.opacity(0.55) : .accentColor.opacity(0.45)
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

    // MARK: - Formatting Helpers

    private var dailyLogTitle: String {
        if isSelectedDateToday {
            return "Today's Log"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
           calendar.isDate(selectedDate, inSameDayAs: yesterday) {
            return "Yesterday's Log"
        }
        return "\(shortDateLabel(for: selectedDate)) Log"
    }

    private var resetAlertTitle: String {
        isSelectedDateToday ? "Reset Today's Log?" : "Reset \(shortDateLabel(for: selectedDate))'s Log?"
    }

    private func dateSwitcherTitle(for date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: todayStart) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func dateSwitcherSubtitle(for date: Date) -> String? {
        if calendar.isDate(date, inSameDayAs: todayStart) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        let selectedYear = calendar.component(.year, from: date)
        let currentYear = calendar.component(.year, from: todayStart)
        return selectedYear == currentYear ? nil : String(selectedYear)
    }

    private func shortDateLabel(for date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func weekdayAbbreviation(for date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated))
    }

    private func dayNumberLabel(for date: Date) -> String {
        let day = calendar.component(.day, from: date)
        return "\(day)"
    }

    // MARK: - Date Navigation & Day Rollover

    private func stepSelectedDate(by dayDelta: Int, chartDays: [DailyProteinSummary]) {
        guard let candidate = calendar.date(byAdding: .day, value: dayDelta, to: selectedDate) else {
            return
        }
        selectDate(candidate, chartDays: chartDays, adjustScrollWindow: true)
    }

    private func jumpToToday(chartDays: [DailyProteinSummary]) {
        selectDate(todayStart, chartDays: chartDays, adjustScrollWindow: true)
    }

    private func selectDate(_ date: Date, chartDays: [DailyProteinSummary], adjustScrollWindow: Bool) {
        let clamped = ProteinDayKey.clampToToday(date, today: todayStart, calendar: calendar)
        withAnimation(.snappy(duration: 0.25)) {
            selectedDate = clamped
            if adjustScrollWindow {
                let updatedChartDays = ProteinLogCodec.chartDays(
                    endingOn: todayStart,
                    selectedDate: clamped,
                    in: entriesByDay,
                    calendar: calendar
                )
                chartScrollPositionKey = ProteinLogCodec.adjustedScrollPositionKey(
                    currentLeadingKey: chartScrollPositionKey,
                    toReveal: clamped,
                    in: updatedChartDays,
                    calendar: calendar
                )
            }
        }
    }

    private func refreshCurrentDayIfNeeded() {
        let newToday = ProteinDayKey.normalize(Date(), calendar: calendar)
        guard newToday != todayStart else { return }

        let wasViewingPreviousToday = calendar.isDate(selectedDate, inSameDayAs: todayStart)
        todayStart = newToday
        if wasViewingPreviousToday || selectedDate > newToday {
            selectedDate = newToday
            let updatedChartDays = ProteinLogCodec.chartDays(
                endingOn: newToday,
                selectedDate: newToday,
                in: entriesByDay,
                calendar: calendar
            )
            chartScrollPositionKey = ProteinLogCodec.defaultScrollPositionKey(
                endingOn: newToday,
                in: updatedChartDays,
                calendar: calendar
            )
        }
    }

    // MARK: - Actions & Persistence

    private func migrateLegacyStorageIfNeeded() {
        guard entriesByDayJSON.isEmpty else { return }
        let migrated = ProteinLogCodec.migrateLegacyEntries(from: legacyEntriesJSON, calendar: calendar)
        entriesByDayJSON = ProteinLogCodec.encodeByDay(migrated)
        if !migrated.isEmpty {
            legacyEntriesJSON = "[]"
        }
    }

    private var trimmedFoodInput: String {
        foodInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedGramsInput: String {
        gramsInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canEstimateProtein: Bool {
        !trimmedFoodInput.isEmpty && trimmedGramsInput.isEmpty
    }

    private var isPrimaryActionEnabled: Bool {
        !isEstimatingProtein && (parsedGrams != nil || canEstimateProtein)
    }

    private func estimateProtein() {
        let query = trimmedFoodInput
        guard !query.isEmpty, trimmedGramsInput.isEmpty else { return }

        estimationTask?.cancel()
        isEstimatingProtein = true
        estimationErrorMessage = nil

        estimationTask = Task {
            do {
                let estimatedGrams = try await estimatorService.estimateProteinGrams(for: query)
                guard !Task.isCancelled else { return }
                suppressNextGramsEditReset = true
                gramsInput = "\(estimatedGrams)"
                isAIEstimatedValue = true
                isEstimatingProtein = false
                estimationTask = nil
            } catch is CancellationError {
                isEstimatingProtein = false
                estimationTask = nil
            } catch {
                guard !Task.isCancelled else { return }
                isEstimatingProtein = false
                isAIEstimatedValue = false
                estimationErrorMessage = error.localizedDescription
                estimationTask = nil
            }
        }
    }

    private func logQuickPreset(_ preset: QuickAddPreset) {
        logFood(name: preset.title, grams: preset.grams)
        let updated = QuickAddPresetCodec.recordingUsage(of: preset.id, in: quickPresets)
        quickPresetsJSON = QuickAddPresetCodec.encode(updated)
    }

    private func addCustomEntry() {
        guard let grams = parsedGrams else { return }
        let entryName = trimmedFoodInput.isEmpty ? "Protein Entry" : trimmedFoodInput

        logFood(name: entryName, grams: grams)
        foodInput = ""
        gramsInput = ""
        isAIEstimatedValue = false
        estimationErrorMessage = nil
        focusedField = nil
    }

    private func logFood(name: String, grams: Int) {
        guard grams > 0 else { return }
        let timestamp = ProteinDayKey.entryTimestamp(for: selectedDate, calendar: calendar)
        let newEntry = ProteinEntry(name: name, grams: grams, timestamp: timestamp)
        let updated = ProteinLogCodec.adding(newEntry, on: selectedDate, to: entriesByDay, calendar: calendar)
        saveEntriesByDay(updated)

        if appleHealthSyncEnabled {
            Task {
                await healthManager.saveEntry(newEntry)
            }
        }
    }

    private func updateEntry(_ entry: ProteinEntry) {
        let updated = ProteinLogCodec.updating(entry, on: selectedDate, in: entriesByDay, calendar: calendar)
        saveEntriesByDay(updated)

        if appleHealthSyncEnabled {
            Task {
                await healthManager.updateEntry(entry)
            }
        }
    }

    private func deleteEntry(_ entry: ProteinEntry) {
        let updated = ProteinLogCodec.deleting(entryID: entry.id, on: selectedDate, from: entriesByDay, calendar: calendar)
        saveEntriesByDay(updated)

        if appleHealthSyncEnabled {
            let entryID = entry.id
            Task {
                await healthManager.deleteEntry(id: entryID)
            }
        }
    }

    private func resetSelectedDay() {
        let updated = ProteinLogCodec.clearingDay(selectedDate, in: entriesByDay, calendar: calendar)
        saveEntriesByDay(updated)

        if appleHealthSyncEnabled {
            let targetDate = selectedDate
            Task {
                await healthManager.deleteEntries(on: targetDate, calendar: calendar)
            }
        }
    }

    private func visibleSyncStartDate() -> Date? {
        let currentByDay = entriesByDay
        let chartDays = ProteinLogCodec.chartDays(
            endingOn: todayStart,
            selectedDate: selectedDate,
            in: currentByDay,
            extraGramsByDay: appleHealthSyncEnabled ? healthManager.externalGramsByDay : [:],
            calendar: calendar
        )
        return chartDays.first?.date ?? ProteinDayKey.normalize(selectedDate, calendar: calendar)
    }

    private func handleHealthSyncToggleChange(_ newValue: Bool) {
        guard newValue else {
            appleHealthSyncEnabled = false
            lastSyncedStartDate = nil
            healthManager.clearExternalCache()
            return
        }

        guard HealthKitProteinManager.isHealthDataAvailable else {
            appleHealthSyncEnabled = false
            lastSyncedStartDate = nil
            healthManager.clearExternalCache()
            return
        }

        appleHealthSyncEnabled = true
        Task {
            let authorized = await healthManager.requestAuthorization()
            guard appleHealthSyncEnabled else { return }

            guard authorized else {
                withAnimation(.snappy(duration: 0.2)) {
                    appleHealthSyncEnabled = false
                }
                lastSyncedStartDate = nil
                healthManager.clearExternalCache()
                return
            }

            let snapshot = entriesByDay
            let startDate = visibleSyncStartDate() ?? ProteinDayKey.normalize(selectedDate, calendar: calendar)
            let endDate = todayStart
            await healthManager.syncVisibleDates(
                from: startDate,
                through: endDate,
                localEntriesByDay: snapshot,
                reconcileLocalEntries: true,
                calendar: calendar
            )
            if appleHealthSyncEnabled {
                lastSyncedStartDate = startDate
            }
        }
    }

    private func refreshHealthSyncOnLifecycle() {
        guard appleHealthSyncEnabled else {
            healthManager.clearExternalCache()
            return
        }

        guard HealthKitProteinManager.isHealthDataAvailable,
              healthManager.isWriteAuthorizedWithoutPrompting else {
            appleHealthSyncEnabled = false
            lastSyncedStartDate = nil
            healthManager.clearExternalCache()
            return
        }

        let snapshot = entriesByDay
        let startDate = visibleSyncStartDate() ?? ProteinDayKey.normalize(selectedDate, calendar: calendar)
        let endDate = todayStart
        Task {
            await healthManager.syncVisibleDates(
                from: startDate,
                through: endDate,
                localEntriesByDay: snapshot,
                reconcileLocalEntries: true,
                calendar: calendar
            )
            if appleHealthSyncEnabled {
                lastSyncedStartDate = startDate
            }
        }
    }

    private func saveEntriesByDay(_ updated: [String: [ProteinEntry]]) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            entriesByDayJSON = ProteinLogCodec.encodeByDay(updated)
            if !legacyEntriesJSON.isEmpty && legacyEntriesJSON != "[]" {
                legacyEntriesJSON = "[]"
            }
        }
    }
}

private struct EditProteinEntrySheet: View {
    @Environment(\.dismiss) private var dismiss

    let entry: ProteinEntry
    let onSave: (ProteinEntry) -> Void

    @State private var nameInput: String
    @State private var gramsInput: String

    init(entry: ProteinEntry, onSave: @escaping (ProteinEntry) -> Void) {
        self.entry = entry
        self.onSave = onSave
        _nameInput = State(initialValue: entry.name)
        _gramsInput = State(initialValue: "\(entry.grams)")
    }

    private var parsedGrams: Int? {
        ProteinInputParser.parseGrams(from: gramsInput)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Entry Details") {
                    TextField("Food description", text: $nameInput)
                    HStack {
                        TextField("Grams", text: $gramsInput)
                            .monospacedDigit()
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                        Text("g")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Edit Entry")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let grams = parsedGrams else { return }
                        let trimmed = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        var updated = entry
                        updated.name = trimmed.isEmpty ? "Protein Entry" : trimmed
                        updated.grams = grams
                        onSave(updated)
                        dismiss()
                    }
                    .disabled(parsedGrams == nil)
                }
            }
        }
        .presentationDetents([.medium])
        #if os(macOS)
        .frame(minWidth: 340, minHeight: 210)
        #endif
    }
}

#Preview {
    ContentView()
}
