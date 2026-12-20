import Foundation
import GlowPondCore

public enum SanctuaryAppMetadata {
    public static let appName = "GlowPond"
    public static let defaultGreeting = "A quiet lotus pond to rest and breathe."
}

#if canImport(SwiftUI)
import SwiftUI

/// Calm SwiftUI companion view for GlowPond on iOS and macOS.
@available(iOS 16.0, macOS 13.0, *)
public struct SanctuaryView: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    @State private var lotus: LotusGoal
    @State private var comfort: ComfortSettings
    @State private var soundsEnabled: Bool = false
    @State private var showGoalSheet: Bool = false
    @State private var showComfortSheet: Bool = false
    @State private var breathingActive: Bool = false
    @State private var breathingCycle: BreathingCycle = BreathingCycle()
    @State private var breathElapsedSeconds: Double = 0

    private let store: SanctuaryStore
    private let currentDayProvider: () -> String

    public init(
        store: SanctuaryStore = SanctuaryStore(),
        currentDayProvider: @escaping () -> String = { SanctuaryStore.formatDay(Date()) }
    ) {
        self.store = store
        self.currentDayProvider = currentDayProvider
        _lotus = State(initialValue: store.lotus)
        _comfort = State(initialValue: store.comfort)
    }

    private var effectiveMotion: MotionLevel {
        systemReduceMotion ? .still : comfort.motion
    }

    private var backgroundColor: Color {
        switch comfort.theme {
        case .mist: return Color(red: 0.11, green: 0.17, blue: 0.16)
        case .paper: return Color(red: 0.95, green: 0.94, blue: 0.90)
        case .contrast: return Color(red: 0.06, green: 0.09, blue: 0.09)
        }
    }

    private var primaryTextColor: Color {
        switch comfort.theme {
        case .mist: return Color(red: 0.91, green: 0.94, blue: 0.92)
        case .paper: return Color(red: 0.15, green: 0.21, blue: 0.19)
        case .contrast: return .white
        }
    }

    private var accentColor: Color {
        switch comfort.theme {
        case .mist: return Color(red: 0.65, green: 0.80, blue: 0.74)
        case .paper: return Color(red: 0.25, green: 0.44, blue: 0.38)
        case .contrast: return Color(red: 0.72, green: 0.92, blue: 0.84)
        }
    }

    public var body: some View {
        ZStack {
            backgroundColor.ignoresSafeArea()

            VStack(spacing: comfort.text == .spacious ? 28 : 20) {
                headerBar

                lotusCanvas

                if breathingActive {
                    breathingPacerCard
                }

                controlBar
            }
            .padding(24)
            .foregroundColor(primaryTextColor)
        }
        .onAppear {
            if systemReduceMotion && comfort.motion != .still {
                store.updateComfort(motion: .still)
                syncFromStore()
            }
            store.recordVisit(on: currentDayProvider())
            syncFromStore()
        }
        .sheet(isPresented: $showGoalSheet) {
            goalSheet
        }
        .sheet(isPresented: $showComfortSheet) {
            comfortSheet
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("GlowPond")
                    .font(comfort.text == .spacious ? .title2.weight(.semibold) : .headline)
                Text(lotus.scene.label)
                    .font(.subheadline)
                    .opacity(0.8)
            }
            Spacer()
            Button("Quiet All") {
                store.quietAll()
                syncFromStore()
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Quiet all sounds")
            .accessibilityHint("Immediately silences pad, rain, and wind chimes")
        }
    }

    private var lotusCanvas: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(primaryTextColor.opacity(0.18), lineWidth: 10)
                    .frame(width: 180, height: 180)

                Circle()
                    .trim(from: 0, to: lotus.progress)
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 180, height: 180)
                    .animation(effectiveMotion == .still ? nil : .easeInOut(duration: 0.6), value: lotus.progress)

                VStack(spacing: 6) {
                    Text(lotus.stage.title)
                        .font(.title3.weight(.medium))
                    Text("\(lotus.wholeMinutesToday) / \(lotus.target) min")
                        .font(.callout)
                        .opacity(0.85)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Lotus stage \(lotus.stage.title), \(lotus.wholeMinutesToday) of \(lotus.target) minutes today")

            if !lotus.intention.isEmpty {
                Text(lotus.intention)
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .opacity(0.9)
            }

            Text("Days visited: \(lotus.daysVisited)")
                .font(.footnote)
                .opacity(0.75)
        }
    }

    private var breathingPacerCard: some View {
        let sample = breathingCycle.sample(atElapsedSeconds: breathElapsedSeconds)
        return VStack(spacing: 10) {
            Text(sample.label)
                .font(.headline)
            Text("\(sample.remainingSeconds)s")
                .font(.title3.monospacedDigit())
            ProgressView(value: sample.phaseProgress)
                .tint(accentColor)
            HStack(spacing: 12) {
                Button(breathingCycle.pace == .standard ? "Slower pace" : "Standard pace") {
                    breathingCycle.pace = breathingCycle.pace == .standard ? .slower : .standard
                }
                Button(breathingCycle.isPaused ? "Resume" : "Pause") {
                    breathingCycle.isPaused.toggle()
                }
                Button("Stop") {
                    breathingActive = false
                    breathElapsedSeconds = 0
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .background(primaryTextColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }

    private var controlBar: some View {
        HStack(spacing: 12) {
            Button("My Lotus") { showGoalSheet = true }
                .frame(minHeight: 48)
            Button(breathingActive ? "Breathe (On)" : "Breathe") {
                breathingActive.toggle()
            }
            .frame(minHeight: 48)
            Button("Comfort") { showComfortSheet = true }
                .frame(minHeight: 48)
            Button("Scene") {
                store.cycleScene()
                syncFromStore()
            }
            .frame(minHeight: 48)
        }
        .buttonStyle(.bordered)
    }

    private var goalSheet: some View {
        NavigationStack {
            Form {
                Section("Gentle Intention") {
                    TextField(
                        "e.g. Unwind after work",
                        text: Binding(
                            get: { lotus.intention },
                            set: {
                                store.setIntention($0)
                                syncFromStore()
                            }
                        )
                    )
                }
                Section("Daily Pace") {
                    Picker("Minutes", selection: Binding(
                        get: { lotus.target },
                        set: {
                            store.setTargetMinutes($0)
                            syncFromStore()
                        }
                    )) {
                        ForEach(LotusGoal.validTargets, id: \.self) { minutes in
                            Text("\(minutes) min").tag(minutes)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Tend Your Lotus") {
                    Button("Tend Lotus (+1 min)") {
                        store.tendMinute(on: currentDayProvider())
                        syncFromStore()
                    }
                    Button("Mark today complete") {
                        store.markTodayComplete(on: currentDayProvider())
                        syncFromStore()
                    }
                }
            }
            .navigationTitle("My Lotus")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showGoalSheet = false }
                }
            }
        }
    }

    private var comfortSheet: some View {
        NavigationStack {
            Form {
                Section("Motion") {
                    Picker("Motion", selection: Binding(
                        get: { comfort.motion },
                        set: {
                            store.updateComfort(motion: $0)
                            syncFromStore()
                        }
                    )) {
                        ForEach(MotionLevel.allCases, id: \.self) { level in
                            Text(level.label).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Colours") {
                    Picker("Colours", selection: Binding(
                        get: { comfort.theme },
                        set: {
                            store.updateComfort(theme: $0)
                            syncFromStore()
                        }
                    )) {
                        ForEach(ColorPalette.allCases, id: \.self) { palette in
                            Text(palette.label).tag(palette)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Text") {
                    Picker("Text", selection: Binding(
                        get: { comfort.text },
                        set: {
                            store.updateComfort(text: $0)
                            syncFromStore()
                        }
                    )) {
                        ForEach(TextDensity.allCases, id: \.self) { density in
                            Text(density.label).tag(density)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("Comfort")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showComfortSheet = false }
                }
            }
        }
    }

    private func syncFromStore() {
        lotus = store.lotus
        comfort = store.comfort
        soundsEnabled = store.soundsEnabled
    }
}
#endif
