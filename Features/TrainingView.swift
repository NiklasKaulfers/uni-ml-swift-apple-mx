import Accessibility
import Charts
import Foundation
import SwiftUI

// MARK: - TrainingView

/// Step 2: configure, run and watch training.
///
/// A live dashboard in the spirit of Fitness: a run card that describes what the model is doing
/// (or why it cannot train yet), a settings card, four numbers (loss, validation accuracy,
/// epoch, elapsed time), two charts and the per-epoch history.
///
/// Wide panes (`Theme.Size.wideLayoutMinWidth`, measured on this pane) put the settings beside
/// the run card and the charts side by side; narrower ones stack everything. Navigation goes
/// through the shell (`shell.open(_:)`), messages through the model's notices.
struct TrainingView: View {
    @Bindable var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Width of the settings column in the wide layout.
    @ScaledMetric(relativeTo: .body) private var settingsWidth: CGFloat = 300
    @State private var isPaneWide = false

    init(model: AppModel) {
        self.model = model
    }

    /// Side-by-side layout: a wide pane at a size where columns still have room.
    private var usesWideLayout: Bool { isPaneWide && !dynamicTypeSize.isAccessibilitySize }

    /// Stat tiles and charts show while training and for the finished or stopped run's history.
    private var showsLiveSections: Bool { model.isTraining || !model.history.isEmpty }

    /// A model loaded from disk, before this session trained anything.
    private var showsSavedModel: Bool {
        model.hasModel && model.lastRunOutcome == nil && !model.isTraining
    }

    private var statColumns: Int {
        if dynamicTypeSize.isAccessibilitySize { 1 } else if isPaneWide { 4 } else { 2 }
    }

    var body: some View {
        Screen(
            maxWidth: isPaneWide ? Theme.Size.wideContentMaxWidth : Theme.Size.contentMaxWidth
        ) {
            if showsSavedModel {
                SavedModelCard(model: model)
            }
            runAndSettings
            if showsLiveSections {
                StatTiles(model: model, columns: statColumns)
                ChartsSection(model: model, sideBySide: usesWideLayout)
            } else if model.hasModel || model.isDatasetReady {
                InlineNote(
                    "Learning curves appear here while a model trains.",
                    systemImage: "chart.xyaxis.line")
            }
            if !model.history.isEmpty {
                HistoryCard(model: model, startsExpanded: usesWideLayout)
            }
        }
        .motion(value: showsLiveSections)
        .onGeometryChange(for: Bool.self) {
            $0.size.width >= Theme.Size.wideLayoutMinWidth
        } action: {
            isPaneWide = $0
        }
        .toolbar { trainToolbar }
        .appFeedback(.start, trigger: model.trainingStartedAt)
    }

    @ViewBuilder private var runAndSettings: some View {
        if usesWideLayout && model.hasDataset {
            HStack(alignment: .top, spacing: Theme.Space.l) {
                RunCard(model: model)
                    .frame(maxWidth: .infinity)
                SettingsCard(model: model, isWide: true)
                    .frame(width: settingsWidth)
            }
        } else {
            RunCard(model: model)
            if model.hasDataset {
                SettingsCard(model: model, isWide: usesWideLayout)
            }
        }
    }

    /// Train, or Stop while a run is going. The shell owns the shortcuts (⌘R, ⌘.).
    @ToolbarContentBuilder private var trainToolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if model.isTraining {
                Button {
                    model.cancel()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .help("Stop training")
                .accessibilityHint(
                    model.hasModel ? "Your previous model is kept." : "No model will be saved.")
            } else {
                Button {
                    model.train()
                } label: {
                    Label("Train", systemImage: "play.fill")
                }
                .disabled(!model.canTrain)
                .help(model.trainBlockedReason ?? "Train a new model")
            }
        }
    }
}

// MARK: - Shared formatting

/// Number and duration formatting shared by the cards, the charts and the VoiceOver descriptors.
private nonisolated enum Format {
    /// "0.412".
    static func loss(_ value: Float) -> String {
        value.formatted(.number.precision(.fractionLength(3)))
    }

    static func loss(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(3)))
    }

    /// "91.2%".
    static func percent(_ value: Float) -> String {
        value.formatted(.percent.precision(.fractionLength(1)))
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(1)))
    }

    /// "2:41", or "1:02:41" past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded(.down)), 0)
        let hours = total / 3600
        let minutes = total % 3600 / 60
        let remainder = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%d:%02d", minutes, remainder)
    }

    /// "2 minutes, 41 seconds", for VoiceOver.
    static func spokenDuration(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(Int(seconds.rounded(.down)), 0))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    /// "1 class", "12 classes".
    static func count(_ number: Int, _ singular: String, _ plural: String) -> String {
        "\(number.formatted()) \(number == 1 ? singular : plural)"
    }
}

/// What the screen can say about validation accuracy right now.
///
/// While no epoch has been reported it predicts from the dataset size and the split setting;
/// afterwards it looks at what the run actually produced.
private struct ValidationInfo {
    /// Whether validation accuracy is (or will be) reported.
    let isMeasured: Bool
    /// Why it is not, as a sentence; `nil` when measured or when the reason is unknown.
    let reason: String?

    init(model: AppModel) {
        let measured: Bool
        if model.history.isEmpty {
            measured = model.willHoldOutValidation && model.config.validationSplit > 0
        } else {
            measured = model.history.contains { $0.validationAccuracy != nil }
        }
        isMeasured = measured
        if measured {
            reason = nil
        } else if !model.willHoldOutValidation {
            reason = "The dataset has fewer than \(AppModel.minimumImagesForValidation) images."
        } else if model.config.validationSplit <= 0 {
            reason = "The validation split is set to Off."
        } else {
            reason = nil
        }
    }

    /// "Accuracy wasn't measured. The dataset has fewer than 50 images."
    var notMeasuredSentence: String {
        reason.map { "Accuracy wasn't measured. \($0)" } ?? "Accuracy wasn't measured."
    }

    /// "Validation accuracy isn't available. The dataset has fewer than 50 images."
    var unavailableSentence: String {
        reason.map { "Validation accuracy isn't available. \($0)" }
            ?? "Validation accuracy isn't available."
    }
}

// MARK: - Run card

/// Where a run stands, derived from the model. The run card draws exactly one of these.
private nonisolated enum RunState: Equatable, Sendable {
    case noDataset
    case tooFewClasses
    case loadingDataset
    case ready
    /// `done` is 0 until the first epoch is reported.
    case running(done: Int, total: Int)
    case finished
    case stopped
    case saveFailed(String)
}

/// The words of a run state: a title, a main sentence and any number of footnotes.
private struct RunTexts {
    var title: LocalizedStringKey
    var message: String?
    var notes: [String] = []
}

/// The card at the top of the screen: what the model is doing, and the one next thing to do.
private struct RunCard: View {
    let model: AppModel
    @Environment(\.shell) private var shell
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Diameter shared by the progress ring and the state symbols.
    @ScaledMetric(relativeTo: .title) private var leadingSize: CGFloat = 72

    private static func state(of model: AppModel) -> RunState {
        if model.isTraining {
            let last = model.history.last
            return .running(done: last?.epoch ?? 0, total: last?.epochs ?? model.config.epochs)
        }
        if model.isLoadingDataset { return .loadingDataset }
        switch model.lastRunOutcome {
        case .finished: return .finished
        case .cancelled: return .stopped
        case .saveFailed(let message): return .saveFailed(message)
        case nil: break
        }
        if !model.hasDataset { return .noDataset }
        if !model.isDatasetReady { return .tooFewClasses }
        return .ready
    }

    var body: some View {
        let state = Self.state(of: model)
        Card {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    leading(state)
                    texts(state)
                    buttons(state)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Space.l) {
                        leading(state)
                        texts(state).frame(maxWidth: .infinity, alignment: .leading)
                        buttons(state)
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        HStack(alignment: .top, spacing: Theme.Space.l) {
                            leading(state)
                            texts(state).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        buttons(state)
                    }
                }
            }
        }
        .motion(value: state)
    }

    // MARK: Leading symbol or ring

    @ViewBuilder private func leading(_ state: RunState) -> some View {
        switch state {
        case .running(let done, let total):
            ProgressRing(
                value: done > 0 ? Double(done) / Double(max(total, 1)) : nil,
                lineWidth: 6, size: 72
            ) {
                if done > 0 {
                    Text("\(done)/\(total)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .padding(.horizontal, Theme.Space.s)
                        .contentTransition(.numericText(value: Double(done)))
                        .motion(value: done)
                }
            }
            .accessibilityLabel(
                done > 0
                    ? "Training progress, epoch \(done) of \(total)"
                    : "Preparing to train"
            )
            .accessibilityAddTraits(.updatesFrequently)
        case .loadingDataset:
            ProgressRing(value: model.loadingProgress, lineWidth: 6, size: 72)
                .accessibilityLabel("Loading images")
        case .finished:
            FinishedSeal(endedAt: model.trainingEndedAt, size: leadingSize)
        case .stopped:
            symbol("stop.circle", tone: .neutral)
        case .saveFailed, .tooFewClasses:
            symbol("exclamationmark.triangle.fill", tone: .warning)
        case .noDataset:
            symbol("photo.stack", tone: .neutral)
        case .ready:
            symbol("brain", tone: .accent)
        }
    }

    private func symbol(_ name: String, tone: Tone) -> some View {
        Image(systemName: name)
            .font(.largeTitle)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tone.color)
            .frame(width: leadingSize, height: leadingSize)
            .accessibilityHidden(true)
    }

    // MARK: Words

    private func content(for state: RunState) -> RunTexts {
        switch state {
        case .noDataset:
            return RunTexts(
                title: "No images to train on",
                message: "Add folders of labeled images in Dataset first.")
        case .tooFewClasses:
            return RunTexts(
                title: "Include at least 2 classes",
                message: "Training needs two or more classes.")
        case .loadingDataset:
            return RunTexts(title: "Loading images…", message: model.trainBlockedReason)
        case .ready:
            let summary = [
                Format.count(model.activeClasses.count, "class", "classes"),
                Format.count(model.activeImageCount, "image", "images"),
                Format.count(model.config.epochs, "epoch", "epochs"),
            ].joined(separator: " · ")
            return RunTexts(
                title: "Ready to train", message: summary,
                notes: model.hasModel
                    ? ["Your current model stays in use until the new one finishes."] : [])
        case .running(let done, let total):
            return RunTexts(
                title: "Training…",
                message: done > 0 ? "Epoch \(done) of \(total)" : "Preparing images…",
                notes: model.hasModel
                    ? ["Your current model stays in use until this run finishes."] : [])
        case .finished:
            let validation = ValidationInfo(model: model)
            let message = model.modelSummary?.validationAccuracy
                .map { "\(Format.percent($0)) validation accuracy" }
                ?? validation.notMeasuredSentence
            var parts: [String] = []
            if let epochs = model.history.last?.epochs {
                parts.append(Format.count(epochs, "epoch", "epochs"))
            }
            parts.append(Format.count(model.modelClassCount, "class", "classes"))
            if let duration = runDuration { parts.append(Format.clock(duration)) }
            return RunTexts(
                title: "Model trained", message: message,
                notes: [parts.joined(separator: " · ")] + blockedNote)
        case .stopped:
            var notes: [String] = []
            if let last = model.history.last {
                var line = "Stopped after \(last.epoch) of \(last.epochs) epochs"
                if let duration = runDuration { line += " · " + Format.clock(duration) }
                notes.append(line)
            } else {
                notes.append("Stopped before the first epoch finished.")
            }
            let message: String
            if model.hasModel {
                message = "Your previous model was kept."
                if let accuracy = model.modelSummary?.validationAccuracy {
                    notes.insert("It reached \(Format.percent(accuracy)) validation accuracy.",
                                 at: 0)
                }
            } else {
                message = "No model was saved."
            }
            return RunTexts(title: "Training stopped", message: message, notes: notes + blockedNote)
        case .saveFailed(let reason):
            return RunTexts(
                title: "Trained, but not saved", message: reason,
                notes: ["You can use the model until you quit the app. It was not written to disk."]
                    + blockedNote)
        }
    }

    /// Seconds the latest run took (or has taken so far).
    private var runDuration: TimeInterval? {
        guard let started = model.trainingStartedAt else { return nil }
        return (model.trainingEndedAt ?? .now).timeIntervalSince(started)
    }

    /// Why Train Again is disabled, when it is: so a dimmed button never stands unexplained.
    private var blockedNote: [String] {
        guard !model.canTrain, !model.isBusy, let reason = model.trainBlockedReason else {
            return []
        }
        return [reason]
    }

    private func texts(_ state: RunState) -> some View {
        let content = content(for: state)
        return VStack(alignment: .leading, spacing: Theme.Space.xs) {
            titleRow(content.title, state)
            if let message = content.message {
                Text(verbatim: message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if case .running(let done, let total) = state, done >= 2,
               let started = model.trainingStartedAt {
                estimate(started: started, done: done, total: total)
            }
            ForEach(content.notes, id: \.self) { note in
                Text(verbatim: note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .contentTransition(.opacity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func titleRow(_ title: LocalizedStringKey, _ state: RunState) -> some View {
        if case .running = state {
            HStack(spacing: Theme.Space.s) {
                Text(title)
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(.headline)
        } else {
            Text(title).font(.headline)
        }
    }

    /// "About 3 min left": elapsed time per finished epoch times the epochs still to go. Only
    /// shown from the second epoch on, because the first includes preparing the images.
    private func estimate(started: Date, done: Int, total: Int) -> some View {
        TimelineView(.periodic(from: started, by: 10)) { context in
            Text(verbatim: Self.remainingText(
                now: context.date, started: started, done: done, total: total))
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    private static func remainingText(now: Date, started: Date, done: Int, total: Int) -> String {
        guard done < total else { return "Finishing up…" }
        let perEpoch = now.timeIntervalSince(started) / Double(done)
        let remaining = max(perEpoch * Double(total - done), 0)
        if remaining < 45 { return "Less than a minute left" }
        let minutes = Int((remaining / 60).rounded())
        if minutes < 90 { return "About \(minutes) min left" }
        return "About \(Int((remaining / 3600).rounded())) h left"
    }

    // MARK: Buttons

    @ViewBuilder private func buttons(_ state: RunState) -> some View {
        switch state {
        case .noDataset:
            Button("Open Dataset") { shell.open(.dataset) }
                .appPrimaryButton()
        case .tooFewClasses:
            Button("Review Dataset") { shell.open(.dataset) }
                .appPrimaryButton()
        case .loadingDataset:
            EmptyView()
        case .ready:
            trainButton("Train", prominent: true)
        case .running:
            Button {
                model.cancel()
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .appDestructiveButton()
            .accessibilityHint(
                model.hasModel ? "Your previous model is kept." : "No model will be saved.")
        case .finished, .saveFailed:
            buttonRow {
                tryItButton(prominent: true)
                trainButton("Train Again", prominent: false)
            }
        case .stopped:
            buttonRow {
                trainButton("Train", prominent: true)
                if model.hasModel { tryItButton(prominent: false) }
            }
        }
    }

    private func buttonRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.s))
            : AnyLayout(HStackLayout(spacing: Theme.Space.s))
        return layout { content() }
    }

    @ViewBuilder private func trainButton(
        _ title: LocalizedStringKey, prominent: Bool
    ) -> some View {
        let button = Button {
            model.train()
        } label: {
            Label(title, systemImage: "play.fill")
        }
        .disabled(!model.canTrain)
        if prominent {
            button.appPrimaryButton()
        } else {
            button.appSecondaryButton()
        }
    }

    @ViewBuilder private func tryItButton(prominent: Bool) -> some View {
        let button = Button {
            shell.open(.classify)
        } label: {
            Label("Try It", systemImage: "viewfinder")
        }
        .disabled(!model.hasModel)
        if prominent {
            button.appPrimaryButton()
        } else {
            button.appSecondaryButton()
        }
    }
}

/// The green seal of a finished run. It bounces once when the run has just ended (not when the
/// screen is merely revisited), unless Reduce Motion is on.
private struct FinishedSeal: View {
    let endedAt: Date?
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounce = 0

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .font(.largeTitle)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Tone.success.color)
            .symbolEffect(.bounce, value: bounce)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion, let endedAt, -endedAt.timeIntervalSinceNow < 5 else { return }
                bounce += 1
            }
    }
}

// MARK: - Saved model card

/// A model loaded from disk before anything was trained in this session.
private struct SavedModelCard: View {
    let model: AppModel
    @Environment(\.shell) private var shell
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Card {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.m))
                : AnyLayout(HStackLayout(spacing: Theme.Space.m))
            layout {
                Image(systemName: "checkmark.seal")
                    .font(.title)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Tone.success.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text("Saved model").font(.headline)
                    Text(verbatim: "\(Format.count(model.modelClassCount, "class", "classes")), "
                         + "ready to use.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                Button {
                    shell.open(.classify)
                } label: {
                    Label("Try It", systemImage: "viewfinder")
                }
                .appSecondaryButton()
                .disabled(!model.canClassify)
            }
        }
    }
}

// MARK: - Settings card

/// Epochs, plus batch size, learning rate and validation split under "Advanced". Everything is
/// locked while the model is busy; on a narrow pane a running run swaps the controls for a
/// one-line summary so the progress stays near the top.
private struct SettingsCard: View {
    @Bindable var model: AppModel
    let isWide: Bool
    @State private var showsAdvanced = false

    private static let batchSizes = [16, 32, 64, 128, 256]
    private static let learningRates: [Float] = [0.0001, 0.0003, 0.001, 0.003, 0.01]

    var body: some View {
        if model.isTraining && !isWide {
            summaryCard
        } else {
            controlsCard
        }
    }

    // MARK: Running summary

    private var summaryCard: some View {
        Card {
            Text("Settings").font(.headline).accessibilityAddTraits(.isHeader)
            Text(verbatim: summaryLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Label("Locked while training", systemImage: "lock.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var summaryLine: String {
        let config = model.config
        var parts = [
            Format.count(config.epochs, "epoch", "epochs"),
            "batch size \(config.batchSize)",
            "learning rate \(config.learningRate.formatted(Self.rateFormat))",
        ]
        if !model.willHoldOutValidation {
            parts.append("no validation")
        } else if config.validationSplit <= 0 {
            parts.append("validation off")
        } else {
            parts.append(
                "\(config.validationSplit.formatted(.percent.precision(.fractionLength(0)))) "
                    + "validation")
        }
        return parts.joined(separator: " · ")
    }

    private static var rateFormat: FloatingPointFormatStyle<Float> {
        .number.precision(.significantDigits(1 ... 3))
    }

    // MARK: Controls

    private var controlsCard: some View {
        Card {
            Text("Settings").font(.headline).accessibilityAddTraits(.isHeader)
            epochsRow
            DisclosureGroup("Advanced", isExpanded: $showsAdvanced) {
                advanced
            }
            if model.isBusy {
                Label("Locked until the current run finishes", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var epochsRow: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Stepper(value: $model.config.epochs, in: 1 ... 100) {
                HStack {
                    Text("Epochs")
                    Spacer(minLength: Theme.Space.s)
                    Text(model.config.epochs, format: .number)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText(value: Double(model.config.epochs)))
                }
            }
            .motion(value: model.config.epochs)
            .disabled(model.isBusy)
            caption("One epoch is one full pass over your training images.")
        }
    }

    private var advanced: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            batchSizeRow
            learningRateRow
            validationRow
            Button("Reset to Defaults") {
                model.config = TrainingConfig()
            }
            .buttonStyle(.borderless)
            .frame(minHeight: Theme.Size.minTarget)
            .disabled(isDefault)
        }
        .disabled(model.isBusy)
        .padding(.top, Theme.Space.m)
    }

    private var isDefault: Bool {
        let defaults = TrainingConfig()
        let config = model.config
        return config.epochs == defaults.epochs && config.batchSize == defaults.batchSize
            && config.learningRate == defaults.learningRate
            && config.validationSplit == defaults.validationSplit
    }

    private var batchSizeRow: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Picker("Batch Size", selection: $model.config.batchSize) {
                ForEach(Self.batchSizes, id: \.self) { size in
                    Text(size, format: .number).tag(size)
                }
            }
            .pickerStyle(.menu)
            caption(
                "Images processed together. Larger is faster per epoch but uses more memory.")
        }
    }

    private var learningRateRow: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Picker("Learning Rate", selection: $model.config.learningRate) {
                ForEach(Self.learningRates, id: \.self) { rate in
                    Text(rate, format: Self.rateFormat).tag(rate)
                }
            }
            .pickerStyle(.menu)
            caption("How big each adjustment is. Lower is slower but steadier.")
        }
    }

    private var validationRow: some View {
        let isAvailable = model.willHoldOutValidation
        let percent = Int((model.config.validationSplit * 100).rounded())
        return VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Stepper(value: splitPercent, in: 0 ... 30, step: 5) {
                HStack {
                    Text("Validation Split")
                    Spacer(minLength: Theme.Space.s)
                    Group {
                        if !isAvailable {
                            Text("Not available")
                        } else if percent == 0 {
                            Text("Off")
                        } else {
                            Text(Double(percent) / 100, format: .percent.precision(.fractionLength(0)))
                        }
                    }
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
            }
            .disabled(!isAvailable)
            caption(
                "Share of images held out to measure accuracy. Needs "
                    + "\(AppModel.minimumImagesForValidation) or more images; "
                    + "you have \(model.activeImageCount.formatted()).")
        }
    }

    /// `config.validationSplit` (a fraction) as whole percent, so steps of 5 stay exact.
    private var splitPercent: Binding<Int> {
        Binding(
            get: { Int((model.config.validationSplit * 100).rounded()) },
            set: { model.config.validationSplit = Double($0) / 100 }
        )
    }

    private func caption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Stat tiles

/// Loss, validation accuracy, epoch and elapsed time.
private struct StatTiles: View {
    let model: AppModel
    let columns: Int

    var body: some View {
        let history = model.history
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: Theme.Space.m, alignment: .top),
                count: columns),
            spacing: Theme.Space.m
        ) {
            lossTile(history)
            validationTile(history)
            epochTile(history)
            ElapsedTile(startedAt: model.trainingStartedAt, endedAt: model.trainingEndedAt)
        }
    }

    /// Latest training loss, with an arrow against the epoch before.
    @ViewBuilder private func lossTile(_ history: [EpochReport]) -> some View {
        if let last = history.last {
            let value = Format.loss(last.trainLoss)
            if history.count >= 2 {
                let previous = history[history.count - 2].trainLoss
                let previousText = Format.loss(previous)
                if value == previousText {
                    StatTile("Loss", value: value, numeric: Double(last.trainLoss),
                             caption: "Same as before")
                } else if last.trainLoss < previous {
                    StatTile("Loss", value: value, numeric: Double(last.trainLoss),
                             caption: "Down from \(previousText)",
                             systemImage: "arrow.down.right", tone: .success)
                } else {
                    StatTile("Loss", value: value, numeric: Double(last.trainLoss),
                             caption: "Up from \(previousText)",
                             systemImage: "arrow.up.right", tone: .warning)
                }
            } else {
                StatTile("Loss", value: value, numeric: Double(last.trainLoss),
                         caption: "First epoch")
            }
        } else {
            StatTile("Loss", value: "—", caption: "Lower is better")
        }
    }

    /// Latest validation accuracy and the best so far.
    @ViewBuilder private func validationTile(_ history: [EpochReport]) -> some View {
        if let accuracy = history.last?.validationAccuracy {
            let best = history.compactMap(\.validationAccuracy).max() ?? accuracy
            StatTile("Validation", value: Format.percent(accuracy),
                     numeric: Double(accuracy * 100), caption: "Best \(Format.percent(best))")
        } else if !ValidationInfo(model: model).isMeasured {
            StatTile("Validation", value: "—", caption: "Not measured")
        } else {
            StatTile("Validation", value: "—", caption: "Higher is better")
        }
    }

    private func epochTile(_ history: [EpochReport]) -> some View {
        let done = history.last?.epoch ?? 0
        let total = history.last?.epochs ?? model.config.epochs
        let fraction = total > 0 ? Double(done) / Double(total) : 0
        return StatTile(
            "Epoch", value: "\(done) / \(total)", numeric: Double(done),
            caption: model.isTraining && done == 0
                ? "Preparing"
                : "\(fraction.formatted(.percent.precision(.fractionLength(0)))) complete")
    }
}

/// Time since the run started, ticking every second; frozen at `endedAt` once the run is over.
private struct ElapsedTile: View {
    let startedAt: Date?
    let endedAt: Date?

    var body: some View {
        if let startedAt, let endedAt {
            tile(seconds: endedAt.timeIntervalSince(startedAt), isRunning: false)
        } else if let startedAt {
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                tile(seconds: context.date.timeIntervalSince(startedAt), isRunning: true)
            }
        } else {
            tile(seconds: nil, isRunning: false)
        }
    }

    @ViewBuilder private func tile(seconds: TimeInterval?, isRunning: Bool) -> some View {
        if let seconds {
            StatTile(
                "Elapsed", value: Format.clock(seconds), numeric: seconds.rounded(.down),
                caption: isRunning ? "Running" : "Total time")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Elapsed time")
            .accessibilityValue(Format.spokenDuration(seconds))
            .accessibilityAddTraits(isRunning ? .updatesFrequently : [])
        } else {
            StatTile("Elapsed", value: "—", caption: "Not started")
        }
    }
}

// MARK: - Charts

/// One epoch's value in a chart.
private nonisolated struct EpochPoint: Identifiable, Sendable {
    let epoch: Int
    let value: Double
    var id: Int { epoch }
}

private nonisolated enum EpochChartKind: Sendable {
    case loss, accuracy
}

/// Training loss and validation accuracy, one card each: side by side on a wide pane.
private struct ChartsSection: View {
    let model: AppModel
    let sideBySide: Bool

    var body: some View {
        let history = model.history
        let total = history.last?.epochs ?? model.config.epochs
        let loss = history.map { EpochPoint(epoch: $0.epoch, value: Double($0.trainLoss)) }
            .filter { $0.value.isFinite }
        let accuracy = history.compactMap { report in
            report.validationAccuracy.map { EpochPoint(epoch: report.epoch, value: Double($0)) }
        }
        let validation = ValidationInfo(model: model)
        let layout = sideBySide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.m))
            : AnyLayout(VStackLayout(spacing: Theme.Space.m))
        layout {
            ChartCard("Loss", subtitle: "Lower is better", height: 160) {
                EpochChart(
                    kind: .loss, points: loss, totalEpochs: total,
                    isWaiting: model.isTraining && loss.isEmpty)
            }
            ChartCard("Validation Accuracy", subtitle: "Higher is better", height: 160) {
                if validation.isMeasured {
                    EpochChart(
                        kind: .accuracy, points: accuracy, totalEpochs: total,
                        isWaiting: model.isTraining && accuracy.isEmpty)
                } else {
                    VStack(spacing: Theme.Space.s) {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                        Text(verbatim: validation.unavailableSentence)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// A line-and-area chart over epochs with fixed axes, so appending an epoch never rescales or
/// re-ticks what is already there. Hover or drag across it to read one epoch's value.
private struct EpochChart: View {
    let kind: EpochChartKind
    let points: [EpochPoint]
    let totalEpochs: Int
    /// A run is going but this series has no value yet.
    let isWaiting: Bool
    /// The epoch under the pointer or finger; continuous, so the nearest reported epoch wins.
    @State private var selectedEpoch: Double?

    private var color: Color { kind == .loss ? .accentColor : .green }

    private var yLabel: LocalizedStringKey { kind == .loss ? "Loss" : "Validation accuracy" }

    /// Loss runs from 0 to 10% above its highest value (it falls, so this holds still);
    /// accuracy is always 0 to 100%.
    private var yDomain: ClosedRange<Double> {
        switch kind {
        case .accuracy: 0 ... 1
        case .loss: 0 ... max((points.map(\.value).max() ?? 1) * 1.1, 0.1)
        }
    }

    private var xDomain: ClosedRange<Double> { 1 ... Double(max(totalEpochs, 2)) }

    /// Whole-epoch tick marks, at most 7: every epoch up to 7, otherwise every 2nd, 5th, ….
    private var ticks: [Double] {
        let count = max(totalEpochs, 2)
        let step = [1, 2, 5, 10, 20, 25, 50, 100].first { (count + $0 - 1) / $0 <= 7 } ?? 100
        return stride(from: step, through: count, by: step).map(Double.init)
    }

    /// Room after the last tick. macOS draws an x label to the right of its tick instead of
    /// centred under it, and drops it when it does not fit, so the last label needs space.
    private static let endPadding: CGFloat = {
        #if os(macOS)
        return 32
        #else
        return 8
        #endif
    }()

    private var selectedPoint: EpochPoint? {
        guard let selectedEpoch else { return nil }
        return points.min { abs(Double($0.epoch) - selectedEpoch) < abs(Double($1.epoch) - selectedEpoch) }
    }

    var body: some View {
        Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Epoch", Double(point.epoch)),
                    yStart: .value(yLabel, yDomain.lowerBound),
                    yEnd: .value(yLabel, point.value)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [color.opacity(0.28), color.opacity(0.02)],
                        startPoint: .top, endPoint: .bottom)
                )
                .interpolationMethod(.monotone)
                LineMark(x: .value("Epoch", Double(point.epoch)), y: .value(yLabel, point.value))
                    .foregroundStyle(color)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            if let last = points.last {
                PointMark(x: .value("Epoch", Double(last.epoch)), y: .value(yLabel, last.value))
                    .foregroundStyle(color)
                    .symbolSize(60)
            }
            if let selected = selectedPoint {
                RuleMark(x: .value("Epoch", Double(selected.epoch)))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(
                        position: .top, spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                    ) {
                        readout(for: selected)
                    }
            }
        }
        .chartXScale(domain: xDomain, range: .plotDimension(startPadding: 8, endPadding: Self.endPadding))
        .chartYScale(domain: yDomain)
        .chartXSelection(value: $selectedEpoch)
        .chartXAxis {
            AxisMarks(values: ticks) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel()
            }
        }
        .chartYAxis {
            switch kind {
            case .loss:
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel()
                }
            case .accuracy:
                AxisMarks(position: .leading, values: [0.0, 0.5, 1.0]) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let fraction = value.as(Double.self) {
                            Text(fraction, format: .percent.precision(.fractionLength(0)))
                        }
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .motion(.smooth(duration: 0.5), value: points.count)
        .overlay {
            if isWaiting {
                Text("Waiting for the first epoch…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Space.m)
                    .padding(.vertical, Theme.Space.s)
                    .background(
                        Theme.Surface.card,
                        in: RoundedRectangle(
                            cornerRadius: Theme.Radius.control, style: .continuous))
            }
        }
        .accessibilityChartDescriptor(
            EpochChartDescriptor(
                kind: kind, points: points, totalEpochs: totalEpochs, valueRange: yDomain)
        )
    }

    private func readout(for point: EpochPoint) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Epoch \(point.epoch)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(verbatim: kind == .loss ? Format.loss(point.value) : Format.percent(point.value))
                .font(.caption.weight(.semibold).monospacedDigit())
        }
        .padding(.horizontal, Theme.Space.s)
        .padding(.vertical, Theme.Space.xs)
        .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
    }
}

/// The chart as data for VoiceOver's audio graph and chart navigation.
private nonisolated struct EpochChartDescriptor: AXChartDescriptorRepresentable {
    let kind: EpochChartKind
    let points: [EpochPoint]
    let totalEpochs: Int
    let valueRange: ClosedRange<Double>

    func makeChartDescriptor() -> AXChartDescriptor {
        let name = kind == .loss
            ? String(localized: "Training loss")
            : String(localized: "Validation accuracy")
        let kind = kind
        let xAxis = AXNumericDataAxisDescriptor(
            title: String(localized: "Epoch"),
            range: 1 ... Double(max(totalEpochs, 2)),
            gridlinePositions: []
        ) { value in
            String(localized: "Epoch \(Int(value.rounded()))")
        }
        let yAxis = AXNumericDataAxisDescriptor(
            title: name, range: valueRange, gridlinePositions: []
        ) { value in
            kind == .loss ? Format.loss(value) : Format.percent(value)
        }
        let series = AXDataSeriesDescriptor(
            name: name, isContinuous: true,
            dataPoints: points.map { AXDataPoint(x: Double($0.epoch), y: $0.value) })
        return AXChartDescriptor(
            title: name, summary: summary, xAxis: xAxis, yAxis: yAxis, series: [series])
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let fresh = makeChartDescriptor()
        descriptor.title = fresh.title
        descriptor.summary = fresh.summary
        descriptor.xAxis = fresh.xAxis
        descriptor.yAxis = fresh.yAxis
        descriptor.series = fresh.series
    }

    /// "Training loss fell from 1.204 to 0.131 over 15 epochs."
    private var summary: String {
        guard let first = points.first, let last = points.last else {
            return String(localized: "No epochs completed yet.")
        }
        let isLoss = kind == .loss
        let start = isLoss ? Format.loss(first.value) : Format.percent(first.value)
        let end = isLoss ? Format.loss(last.value) : Format.percent(last.value)
        let name = isLoss ? String(localized: "Training loss") : String(localized: "Validation accuracy")
        if points.count == 1 {
            return String(localized: "\(name) after epoch \(first.epoch) is \(end).")
        }
        let direction: String
        if end == start {
            direction = String(localized: "stayed at")
        } else if last.value < first.value {
            direction = String(localized: "fell from")
        } else {
            direction = String(localized: "rose from")
        }
        if end == start {
            return String(localized: "\(name) \(direction) \(end) over \(points.count) epochs.")
        }
        return String(
            localized: "\(name) \(direction) \(start) to \(end) over \(points.count) epochs.")
    }
}

// MARK: - Epoch history

/// Every reported epoch, newest first. The epoch with the best validation accuracy is starred.
private struct HistoryCard: View {
    let model: AppModel
    /// Whether the list is open until the user chooses otherwise (true on a wide pane).
    let startsExpanded: Bool
    @State private var userChoice: Bool?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let history = model.history
        let best = Self.bestEpoch(in: history)
        Card {
            DisclosureGroup(
                isExpanded: Binding(
                    get: { userChoice ?? startsExpanded },
                    set: { userChoice = $0 })
            ) {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        stackedRows(history, best: best)
                    } else {
                        grid(history, best: best)
                    }
                }
                .padding(.top, Theme.Space.m)
            } label: {
                Text("Epoch History (\(history.count))").font(.headline)
            }
        }
    }

    /// The first epoch that reached the highest validation accuracy.
    private static func bestEpoch(in history: [EpochReport]) -> Int? {
        history
            .compactMap { report in report.validationAccuracy.map { (report.epoch, $0) } }
            .max { $0.1 < $1.1 }?.0
    }

    private func grid(_ history: [EpochReport], best: Int?) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: Theme.Space.xl, verticalSpacing: Theme.Space.s) {
            GridRow {
                header("Epoch").gridColumnAlignment(.leading)
                header("Loss")
                header("Validation")
            }
            Divider()
            ForEach(history.reversed()) { report in
                GridRow {
                    HStack(spacing: Theme.Space.xs) {
                        Text(report.epoch, format: .number)
                        if report.epoch == best {
                            Image(systemName: "star.fill")
                                .foregroundStyle(Color.accentColor)
                                .imageScale(.small)
                                .help("Best validation accuracy")
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Self.spokenRow(report, isBest: report.epoch == best))
                    Text(verbatim: Format.loss(report.trainLoss))
                        .accessibilityHidden(true)
                    Text(verbatim: report.validationAccuracy.map { Format.percent($0) } ?? "—")
                        .accessibilityHidden(true)
                }
                .font(Theme.Typography.log)
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    /// One row per epoch as a short stack, for accessibility text sizes.
    private func stackedRows(_ history: [EpochReport], best: Int?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ForEach(history.reversed()) { report in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Theme.Space.xs) {
                        Text("Epoch \(report.epoch)").font(.headline)
                        if report.epoch == best {
                            Image(systemName: "star.fill").foregroundStyle(Color.accentColor)
                        }
                    }
                    Text(verbatim: "Loss " + Format.loss(report.trainLoss))
                    if let accuracy = report.validationAccuracy {
                        Text(verbatim: "Validation " + Format.percent(accuracy))
                    }
                }
                .font(Theme.Typography.log)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.spokenRow(report, isBest: report.epoch == best))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Epoch 3, loss 0.412, validation accuracy 91.2 percent, best so far".
    private static func spokenRow(_ report: EpochReport, isBest: Bool) -> String {
        var text = "Epoch \(report.epoch), loss \(Format.loss(report.trainLoss))"
        if let accuracy = report.validationAccuracy {
            let percent = Double(accuracy * 100).formatted(.number.precision(.fractionLength(1)))
            text += ", validation accuracy \(percent) percent"
            if isBest { text += ", best" }
        }
        return text
    }
}

// MARK: - Previews

#if DEBUG
/// The Training screen inside a navigation stack, as the shell shows it.
private struct TrainingPreview: View {
    let model: AppModel

    var body: some View {
        NavigationStack {
            TrainingView(model: model)
                .navigationTitle("Training")
        }
    }
}

private let previewSavedModel = ModelSummary(classCount: 6)

#Preview("No dataset – wide") {
    TrainingPreview(model: .preview(classNames: []))
        .frame(width: 1000, height: 560)
}

#Preview("No dataset, saved model – compact") {
    TrainingPreview(model: .preview(classNames: [], modelSummary: previewSavedModel))
        .frame(width: 400, height: 700)
}

#Preview("One class – compact") {
    TrainingPreview(model: .preview(classNames: ["stop"]))
        .frame(width: 400, height: 560)
}

#Preview("Loading images – compact") {
    TrainingPreview(model: .preview(activity: .loadingDataset))
        .frame(width: 400, height: 560)
}

#Preview("Ready – compact") {
    TrainingPreview(model: .preview())
        .frame(width: 400, height: 760)
}

#Preview("Ready, saved model – wide") {
    TrainingPreview(model: .preview(modelSummary: previewSavedModel))
        .frame(width: 1000, height: 640)
}

#Preview("Ready, small dataset – wide") {
    TrainingPreview(model: .preview(imagesPerClass: 5))
        .frame(width: 1000, height: 640)
}

#Preview("Saved model, no history – wide") {
    TrainingPreview(model: .preview(modelSummary: previewSavedModel))
        .frame(width: 1000, height: 640)
}

#Preview("Preparing – compact") {
    TrainingPreview(model: .preview(activity: .training, elapsed: 4))
        .frame(width: 400, height: 760)
}

#Preview("Training, 3 of 15 – compact") {
    TrainingPreview(model: .preview(
        history: AppModel.previewHistory(completed: 3), activity: .training, elapsed: 70,
        modelSummary: previewSavedModel))
        .frame(width: 400, height: 1100)
}

#Preview("Training, 6 of 15 – wide") {
    TrainingPreview(model: .preview(
        history: AppModel.previewHistory(completed: 6), activity: .training, elapsed: 130))
        .frame(width: 1100, height: 900)
}

#Preview("Training, no validation – wide") {
    TrainingPreview(model: .preview(
        imagesPerClass: 5,
        history: AppModel.previewHistory(completed: 4, withValidation: false),
        activity: .training, elapsed: 50))
        .frame(width: 1100, height: 900)
}

#Preview("Finished – wide") {
    TrainingPreview(model: .preview(
        history: AppModel.previewHistory(), outcome: .finished, elapsed: 161))
        .frame(width: 1100, height: 1000)
}

#Preview("Finished – dark, compact") {
    TrainingPreview(model: .preview(
        history: AppModel.previewHistory(), outcome: .finished, elapsed: 161))
        .frame(width: 400, height: 1400)
        .environment(\.colorScheme, .dark)
}

#Preview("Finished, no validation – compact") {
    TrainingPreview(model: .preview(
        imagesPerClass: 5,
        history: AppModel.previewHistory(withValidation: false), outcome: .finished,
        elapsed: 161))
        .frame(width: 400, height: 1400)
}

#Preview("Stopped, previous model kept – wide") {
    TrainingPreview(model: .preview(
        history: AppModel.previewHistory(completed: 4), outcome: .cancelled, elapsed: 80,
        modelSummary: ModelSummary(classCount: 6, validationAccuracy: 0.91)))
        .frame(width: 1100, height: 900)
}

#Preview("Stopped, no model – compact") {
    TrainingPreview(model: .preview(outcome: .cancelled, elapsed: 5))
        .frame(width: 400, height: 760)
}

#Preview("Save failed – wide") {
    TrainingPreview(model: .preview(
        history: AppModel.previewHistory(), outcome: .saveFailed("The disk is full."),
        elapsed: 161))
        .frame(width: 1100, height: 1000)
}

#Preview("100 epochs – wide") {
    TrainingPreview(model: .preview(
        config: TrainingConfig(epochs: 100),
        history: AppModel.previewHistory(completed: 100, of: 100), outcome: .finished,
        elapsed: 1500))
        .frame(width: 1100, height: 1000)
}

#Preview("Training – AX3") {
    TrainingPreview(model: .preview(
        history: AppModel.previewHistory(completed: 4), activity: .training, elapsed: 90))
        .frame(width: 440, height: 1600)
        .dynamicTypeSize(.accessibility3)
}

#Preview("Finished – AX3") {
    TrainingPreview(model: .preview(
        history: AppModel.previewHistory(completed: 15), outcome: .finished, elapsed: 161))
        .frame(width: 440, height: 1800)
        .dynamicTypeSize(.accessibility3)
}
#endif
