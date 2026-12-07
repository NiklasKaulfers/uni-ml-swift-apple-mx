import Accessibility
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Step 3: try the trained model on a single image.
///
/// The screen is one of six phases (see `ClassifyPhase`): no model yet, training, importing,
/// an empty drop zone, a result, or an image the model could not analyse. The image picker
/// belongs to the shell (`ShellActions.chooseImage()`); this view keeps the whole-pane image
/// drop and its own toolbar items (share, clear).
///
/// Every subview takes plain values (`[Prediction]`, `CGImage`, `Bool`, closures) and no
/// `AppModel`, so each one previews without MLX.
struct ClassifyView: View {
    let model: AppModel
    @Environment(\.shell) private var shell
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isDropTargeted = false
    /// Width of this pane (not the window), measured with `onGeometryChange`. `nil` until the
    /// first measurement, so the result never flashes in the wrong layout.
    @State private var paneWidth: CGFloat?

    init(model: AppModel) {
        self.model = model
    }

    var body: some View {
        page
            .motion(value: phase)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }, action: { paneWidth = $0 })
            .overlay { dropOverlay }
            .contentShape(.rect)
            .dropDestination(for: URL.self) { urls, _ in
                acceptDrop(urls)
            } isTargeted: {
                isDropTargeted = $0
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if phase == .result, let image = model.testImage {
                        ShareResultLink(
                            predictions: model.predictions, image: image, name: model.testImageName
                        )
                    }
                    if phase == .result || phase == .failed {
                        Button("Clear", systemImage: "xmark.circle", action: clear)
                            .help("Clear the image and its result")
                            #if os(macOS)
                            .keyboardShortcut(.delete, modifiers: .command)
                            #endif
                    }
                }
            }
            .onChange(of: model.classificationCount) {
                AccessibilityNotification.Announcement(
                    ClassificationSummary.announcement(for: model.predictions)
                ).post()
            }
            .appFeedback(trigger: model.classificationCount) { _, _ in
                guard let top = model.predictions.first else { return .warning }
                switch ConfidenceTier(confidence: Double(top.confidence)) {
                case .high: return .success
                case .medium: return nil
                case .low: return .warning
                }
            }
    }

    // MARK: Phase routing

    /// What the screen shows, in priority order: a missing model beats everything except a
    /// running training (which will produce one), busy beats the ready states.
    private var phase: ClassifyPhase {
        if !model.hasModel && !model.isTraining { return .noModel }
        if model.isTraining { return .training }
        if model.isLoadingDataset { return .importing }
        guard model.testImage != nil else { return .empty }
        return model.predictions.isEmpty ? .failed : .result
    }

    /// Whether a dropped image may be classified right now.
    private var canAcceptDrop: Bool {
        switch phase {
        case .empty, .result, .failed: model.canClassify
        case .noModel, .training, .importing: false
        }
    }

    private func isWide(_ width: CGFloat) -> Bool {
        width >= Theme.Size.wideLayoutMinWidth && !dynamicTypeSize.isAccessibilitySize
    }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch phase {
        case .noModel:
            CenteredPage { noModelState }
        case .training:
            CenteredPage { trainingState }
        case .importing:
            CenteredPage { importingState }
        case .empty:
            CenteredPage(maxWidth: Theme.Size.wideContentMaxWidth) {
                ImageDropZone(
                    isTargeted: isDropTargeted && canAcceptDrop,
                    classCount: model.modelClassCount,
                    chooseImage: { shell.chooseImage() }
                )
            }
        case .failed:
            CenteredPage { failedState }
        case .result:
            if let image = model.testImage, let paneWidth {
                ClassificationResultView(
                    image: image,
                    imageName: model.testImageName,
                    predictions: model.predictions,
                    token: model.classificationCount,
                    isWide: isWide(paneWidth),
                    chooseAnother: { shell.chooseImage() },
                    clear: clear
                )
            } else {
                // Waiting for the first width measurement (normally one frame). If it never
                // arrives, fall back to the narrow layout instead of staying blank.
                Theme.Surface.page.ignoresSafeArea()
                    .task {
                        try? await Task.sleep(for: .milliseconds(300))
                        if paneWidth == nil { paneWidth = 0 }
                    }
            }
        }
    }

    private var noModelState: some View {
        EmptyState(
            "No Model Yet",
            systemImage: AppStep.train.symbol,
            message: LocalizedStringKey(noModelMessage)
        ) {
            if model.isDatasetReady {
                Button("Go to Training") { shell.open(.train) }
                    .appPrimaryButton()
                    .controlSize(.large)
            } else {
                Button("Open Dataset") { shell.open(.dataset) }
                    .appPrimaryButton()
                    .controlSize(.large)
                Button("Go to Training") { shell.open(.train) }
                    .appSecondaryButton()
            }
        }
    }

    private var noModelMessage: String {
        if model.isLoadingDataset {
            return "Your images are still loading. Once they’re in, train a model to start "
                + "classifying."
        }
        if model.isDatasetReady {
            return "Your dataset is ready. Train a model to start classifying."
        }
        return "Classifying runs on a model you train in this app, and there isn’t one on this "
            + "device yet. Add labeled sign images in Dataset, then train."
    }

    private var trainingState: some View {
        EmptyState(
            "Training in Progress",
            systemImage: AppStep.train.symbol,
            message: LocalizedStringKey(trainingMessage)
        ) {
            ProgressView(value: model.history.isEmpty ? nil : model.trainingProgress)
                .frame(maxWidth: 280)
                .accessibilityLabel("Training progress")
            Button("Show Training") { shell.open(.train) }
                .appSecondaryButton()
        }
    }

    private var trainingMessage: String {
        var text = "Classifying is paused until training finishes."
        if let last = model.history.last {
            text += " Epoch \(last.epoch) of \(last.epochs)."
        }
        return text
    }

    private var importingState: some View {
        EmptyState(
            "Reading Images",
            systemImage: AppStep.dataset.symbol,
            message: "Classifying is paused while the dataset loads."
        ) {
            ProgressView(value: model.loadingProgress)
                .frame(maxWidth: 280)
                .accessibilityLabel("Reading images")
            Button("Show Dataset") { shell.open(.dataset) }
                .appSecondaryButton()
        }
    }

    private var failedState: some View {
        EmptyState(
            "Couldn’t Analyze This Image",
            systemImage: "exclamationmark.triangle",
            message: LocalizedStringKey(failedMessage)
        ) {
            Button("Choose Another Image…") { shell.chooseImage() }
                .appPrimaryButton()
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            Button("Clear", action: clear)
                .buttonStyle(.borderless)
                .frame(minHeight: Theme.Size.minTarget)
                .contentShape(.rect)
        }
    }

    private var failedMessage: String {
        if let name = model.testImageName {
            return "The model couldn’t produce a result for “\(name)”. Try a different file."
        }
        return "Try a different file."
    }

    // MARK: Drop and actions

    /// With an image already on screen, a drag shows a "Drop to Classify" panel over the whole
    /// pane. The empty phase highlights its own drop zone instead.
    private var dropOverlay: some View {
        let isShowing = isDropTargeted && canAcceptDrop && (phase == .result || phase == .failed)
        return Color.clear
            .padding(Theme.Space.s)
            .dropTarget(
                isTargeted: isShowing,
                title: "Drop to Classify",
                systemImage: "arrow.down.circle.fill",
                radius: Theme.Radius.card
            )
            .allowsHitTesting(false)
    }

    /// Classifies the first dropped image (or, failing that, the first dropped file, so an
    /// unreadable file produces the shell's "couldn't be opened" notice). Folders are ignored:
    /// they belong on the Dataset step. Never fires while the model cannot classify.
    private func acceptDrop(_ urls: [URL]) -> Bool {
        guard canAcceptDrop else { return false }
        let files = urls.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true
        }
        let image = files.first {
            UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
        }
        guard let url = image ?? files.first else { return false }
        model.classify(imageAt: url)
        return true
    }

    private func clear() {
        model.clearClassification()
    }
}

// MARK: - Phase

/// The six things the Classify screen can show.
private nonisolated enum ClassifyPhase: Equatable, Sendable {
    /// No model on this device and none being trained.
    case noModel
    /// Training is running; classifying is paused.
    case training
    /// A dataset is loading; classifying is paused.
    case importing
    /// A model is ready and no image has been chosen.
    case empty
    /// An image with predictions.
    case result
    /// An image the model returned nothing for.
    case failed
}

// MARK: - Confidence

/// How much weight to put on a top prediction.
///
/// The cut-offs are heuristics: the scores are softmax outputs, which are not calibrated
/// probabilities, so "high" means "the model is decisive", not "90% likely to be right".
private nonisolated enum ConfidenceTier: Equatable, Sendable {
    case high, medium, low

    /// At or above this the model is decisive.
    static let highThreshold = 0.90
    /// At or above this (and below `highThreshold`) it leans one way; below it, it is guessing.
    static let mediumThreshold = 0.60

    init(confidence: Double) {
        if confidence >= Self.highThreshold {
            self = .high
        } else if confidence >= Self.mediumThreshold {
            self = .medium
        } else {
            self = .low
        }
    }

    /// The line shown under the verdict. Always accompanies the colour.
    var message: String {
        switch self {
        case .high: String(localized: "High confidence")
        case .medium: String(localized: "Medium confidence")
        case .low:
            String(localized: "Low confidence. Try a closer, clearer photo of a single sign.")
        }
    }

    /// What VoiceOver says after the percentage.
    var spokenName: String {
        switch self {
        case .high: String(localized: "high confidence")
        case .medium: String(localized: "medium confidence")
        case .low: String(localized: "low confidence")
        }
    }

    var symbol: String {
        switch self {
        case .high: "checkmark.circle.fill"
        case .medium: "circle.lefthalf.filled"
        case .low: "questionmark.circle.fill"
        }
    }

    var tone: Tone {
        switch self {
        case .high, .medium: .accent
        case .low: .warning
        }
    }
}

/// Percentages as shown and as spoken. The two must agree: ">99%" is read as "more than 99
/// percent", "<1%" as "less than 1 percent", everything else as the rounded integer.
private nonisolated enum ConfidenceText {
    private static let upperBound = 0.995
    private static let lowerBound = 0.005

    /// "97%", ">99%" or "<1%". The bounds go through the same formatter as the middle case, so
    /// the percent sign follows the user's locale everywhere ("97 %", ">99 %" in German).
    static func percent(_ confidence: Double) -> String {
        // A diverged training run can produce NaN scores; show 0 rather than trap in `Int(_:)`.
        let confidence = confidence.isFinite ? confidence : 0
        if confidence >= upperBound { return ">" + wholePercent(0.99) }
        if confidence < lowerBound { return "<" + wholePercent(0.01) }
        return wholePercent((confidence * 100).rounded() / 100)
    }

    private static func wholePercent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    /// "97 percent", "more than 99 percent" or "less than 1 percent".
    static func spoken(_ confidence: Double) -> String {
        let confidence = confidence.isFinite ? confidence : 0
        if confidence >= upperBound { return String(localized: "more than 99 percent") }
        if confidence < lowerBound { return String(localized: "less than 1 percent") }
        return String(localized: "\(Int((confidence * 100).rounded())) percent")
    }
}

/// Text about a whole result (for sharing and for VoiceOver announcements).
private nonisolated enum ClassificationSummary {
    /// "Stop Sign (97% confidence)", or "Not sure. Best guess: Stop Sign (48%)". `nil` without
    /// a prediction.
    static func shareText(for predictions: [Prediction]) -> String? {
        guard let top = predictions.first else { return nil }
        let name = ClassNameFormatter.display(top.label)
        let confidence = Double(top.confidence)
        let percent = ConfidenceText.percent(confidence)
        switch ConfidenceTier(confidence: confidence) {
        case .low:
            return String(localized: "Not sure. Best guess: \(name) (\(percent))")
        case .high, .medium:
            return String(localized: "\(name) (\(percent) confidence)")
        }
    }

    /// "Stop Sign, 97 percent confidence", or a note that nothing could be read.
    static func announcement(for predictions: [Prediction]) -> String {
        guard let top = predictions.first else {
            return String(localized: "Couldn’t analyze this image.")
        }
        let name = ClassNameFormatter.display(top.label)
        let confidence = Double(top.confidence)
        let spoken = ConfidenceText.spoken(confidence)
        switch ConfidenceTier(confidence: confidence) {
        case .low:
            return String(localized: "Not sure. Best guess: \(name), \(spoken)")
        case .high, .medium:
            return String(localized: "\(name), \(spoken) confidence")
        }
    }
}

// MARK: - Page scaffolding

/// A page whose content is centred when it fits and scrolls when it does not (large text
/// sizes, short windows). The content may ask to fill the page (`maxHeight: .infinity`).
private struct CenteredPage<Content: View>: View {
    private let maxWidth: CGFloat
    private let content: Content

    init(maxWidth: CGFloat = Theme.Size.contentMaxWidth, @ViewBuilder content: () -> Content) {
        self.maxWidth = maxWidth
        self.content = content()
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            padded
            ScrollView { padded }
                .scrollBounceBehavior(.basedOnSize)
        }
        .background { Theme.Surface.page.ignoresSafeArea() }
    }

    private var padded: some View {
        content
            .padding(Theme.Size.pagePadding)
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Empty state

/// The empty phase: one big rounded drop zone with a default "Choose Image…" button. While an
/// image is dragged over it the symbol swaps to a down arrow, bounces, and the outline and tint
/// switch to the accent colour (the shared `dropTarget` highlight).
private struct ImageDropZone: View {
    let isTargeted: Bool
    /// Classes the model recognises, for the footer.
    let classCount: Int
    let chooseImage: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 56

    private static let radius: CGFloat = 28

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        VStack(spacing: Theme.Space.m) {
            symbol
            Text("Drop an Image to Classify")
                .font(.title2.weight(.semibold))
            Text(caption)
                .foregroundStyle(.secondary)
            Button("Choose Image…", action: chooseImage)
                .appPrimaryButton()
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .help("Choose an image to classify")
                .padding(.vertical, Theme.Space.s)
            Text(footer)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(Theme.Space.xxl)
        .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)
        .background(Theme.Surface.card, in: shape)
        .overlay {
            shape.strokeBorder(
                .secondary, style: StrokeStyle(lineWidth: 1.5, dash: [8, 6])
            )
        }
        .dropTarget(isTargeted: isTargeted, radius: Self.radius)
        .accessibilityElement(children: .contain)
    }

    private var symbol: some View {
        Image(systemName: isTargeted ? "arrow.down.circle.fill" : "photo.on.rectangle.angled")
            .font(.system(size: symbolSize, weight: .light))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: reduceMotion ? false : isTargeted)
            .motion(Theme.Motion.quick, value: isTargeted)
            .accessibilityHidden(true)
    }

    private var caption: LocalizedStringKey {
        #if os(iOS)
        "or choose an image from Files."
        #else
        "or choose a photo of a traffic sign."
        #endif
    }

    private var footer: String {
        let signs = classCount == 1 ? "1 sign" : "\(classCount.formatted()) signs"
        return "Your model recognizes \(signs). Close-up, well-lit photos of a single sign "
            + "work best."
    }
}

// MARK: - Result

/// The result phase: image on one side, verdict and alternatives on the other (stacked when the
/// pane is narrow or text is large).
///
/// `token` is the model's classification counter. It identifies the result, so a new image
/// replaces the old one (and the bars grow again) even when the predictions repeat.
private struct ClassificationResultView: View {
    let image: CGImage
    let imageName: String?
    let predictions: [Prediction]
    let token: Int
    let isWide: Bool
    let chooseAnother: () -> Void
    let clear: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = isWide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xl))
            : AnyLayout(VStackLayout(alignment: .center, spacing: Theme.Space.xl))
        Screen(maxWidth: isWide ? Theme.Size.wideContentMaxWidth : Theme.Size.contentMaxWidth) {
            layout {
                imageColumn
                resultColumn
            }
            // One container, so the sort priorities below order image, verdict and matches.
            .accessibilityElement(children: .contain)
            .motion(value: isWide)
            .motion(value: token)
        }
    }

    private var imageColumn: some View {
        // A ZStack so the outgoing and incoming image overlap during the cross-fade instead of
        // briefly stacking.
        ZStack {
            ImagePreview(image: image, name: imageName, maxHeight: isWide ? 460 : 360)
                .accessibilitySortPriority(2)
                .contextMenu {
                    Button("Choose Another Image…", systemImage: "photo", action: chooseAnother)
                    Button("Clear", systemImage: "xmark.circle", action: clear)
                    ShareResultLink(predictions: predictions, image: image, name: imageName)
                }
                .id(token)
                .transition(Theme.Motion.appear(reduceMotion: reduceMotion))
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var resultColumn: some View {
        if let top = predictions.first {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                HeroCard(label: top.label, confidence: Double(top.confidence))
                    .accessibilitySortPriority(3)
                let matches = Array(predictions.dropFirst())
                if !matches.isEmpty {
                    MatchList(matches: matches, token: token)
                        .accessibilitySortPriority(1)
                }
                Text("Scores come from the model and aren’t guarantees. Images unlike its "
                     + "training data can still score high.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.m) {
                chooseButton
                clearButton
            }
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                chooseButton
                clearButton
            }
        }
    }

    private var chooseButton: some View {
        Button("Choose Another Image…", action: chooseAnother)
            .appSecondaryButton()
    }

    private var clearButton: some View {
        Button("Clear", action: clear)
            .buttonStyle(.borderless)
            .frame(minHeight: Theme.Size.minTarget)
            .contentShape(.rect)
    }
}

/// The chosen image, aspect-fit with rounded corners and a soft shadow, and its file name.
/// Reads to VoiceOver as one image.
private struct ImagePreview: View {
    let image: CGImage
    let name: String?
    let maxHeight: CGFloat

    private static let radius: CGFloat = 24

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        VStack(spacing: Theme.Space.s) {
            Image(decorative: image, scale: 1)
                .resizable()
                // Sign photos can be ~30 px wide; smooth interpolation keeps the upscale soft
                // rather than blocky.
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(maxHeight: maxHeight)
                .clipShape(shape)
                .overlay { shape.strokeBorder(.separator, lineWidth: Theme.Size.hairline) }
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            if let name {
                Text(name)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name.map { "Selected image, \($0)" } ?? "Selected image")
        .accessibilityAddTraits(.isImage)
    }
}

/// A confidence ring: the arc fills to `confidence` when it appears (and re-fills when the
/// value changes), with the percentage in the middle. Hidden from VoiceOver; the hero card
/// speaks the value.
private struct ConfidenceRing: View {
    let confidence: Double
    let tone: Tone

    @State private var progress = 0.0

    var body: some View {
        ProgressRing(value: progress, lineWidth: 8, size: 104, tone: tone) {
            Text(ConfidenceText.percent(confidence))
                .font(.system(.title2, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(.numericText(value: confidence * 100))
                .motion(value: confidence)
                .padding(Theme.Space.s)
        }
        .accessibilityHidden(true)
        .task(id: confidence) { progress = confidence }
    }
}

/// The verdict: ring, name and what to make of it. Below the "medium" cut-off the title becomes
/// "Not Sure" and the best guess moves to a subtitle. One VoiceOver element.
private struct HeroCard: View {
    let label: String
    let confidence: Double

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var tier: ConfidenceTier { ConfidenceTier(confidence: confidence) }
    private var name: String { ClassNameFormatter.display(label) }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.l))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.Space.l))
        Card(padding: Theme.Space.xl) {
            layout {
                ConfidenceRing(confidence: confidence, tone: tier.tone)
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(tier == .low ? "Not Sure" : name)
                        .font(Theme.Typography.heroValue)
                        .fixedSize(horizontal: false, vertical: true)
                    if tier == .low {
                        Text("Best guess: \(name)")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                        Image(systemName: tier.symbol)
                            .foregroundStyle(tier.tone.color)
                        Text(tier.message)
                    }
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tier == .low ? "Not sure. Best guess: \(name)" : name)
        .accessibilityValue("\(ConfidenceText.spoken(confidence)), \(tier.spokenName)")
    }
}

/// The runners-up (ranks 2 and below): name, percentage and a bar whose fill is the confidence
/// itself (a share of the full width, not relative to the winner).
private struct MatchList: View {
    let matches: [Prediction]
    let token: Int

    var body: some View {
        Card {
            SectionHeader("Other Matches")
            ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                MatchRow(
                    label: match.label, confidence: Double(match.confidence),
                    index: index, token: token
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Other matches")
    }
}

/// One runner-up. Its bar grows with a spring, each row 40 ms after the one above, whenever a
/// new result arrives (`token`). Reduce Motion drops the stagger and uses a short ease.
private struct MatchRow: View {
    let label: String
    let confidence: Double
    /// Position among the runners-up, for the stagger.
    let index: Int
    let token: Int

    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fraction: Double { min(max(confidence, 0), 1) }
    private var name: String { ClassNameFormatter.display(label) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text(name)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(ConfidenceText.percent(confidence))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            bar
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(ConfidenceText.spoken(confidence))
        .task(id: token) { await reveal() }
    }

    private var bar: some View {
        Capsule()
            .fill(.quaternary)
            .frame(height: 8)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: proxy.size.width * (isShown ? fraction : 0))
                        .motion(value: fraction)
                }
            }
            .accessibilityHidden(true)
    }

    private func reveal() async {
        isShown = false
        let delay: Duration = reduceMotion ? .milliseconds(20) : .milliseconds(60 + 40 * index)
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Theme.Motion.reveal) {
            isShown = true
        }
    }
}

/// A share button for the result text, with the image as preview. Shows nothing without a
/// prediction.
private struct ShareResultLink: View {
    let predictions: [Prediction]
    let image: CGImage
    let name: String?

    var body: some View {
        if let text = ClassificationSummary.shareText(for: predictions) {
            ShareLink(
                item: text,
                preview: SharePreview(
                    name ?? "Classified Image", image: Image(decorative: image, scale: 1)
                )
            ) {
                Label("Share Result", systemImage: "square.and.arrow.up")
            }
            .help("Share this result")
        }
    }
}

// MARK: - Previews

#if DEBUG
private enum ClassifySamples {
    static let high = [
        Prediction(label: "stop", confidence: 0.973),
        Prediction(label: "yield", confidence: 0.016),
        Prediction(label: "speed_limit_50", confidence: 0.007),
        Prediction(label: "no_entry", confidence: 0.003),
        Prediction(label: "roundabout", confidence: 0.001),
    ]
    static let medium = [
        Prediction(label: "stop", confidence: 0.72),
        Prediction(label: "yield", confidence: 0.19),
        Prediction(label: "speed_limit_50", confidence: 0.05),
        Prediction(label: "no_entry", confidence: 0.03),
        Prediction(label: "roundabout", confidence: 0.01),
    ]
    static let low = [
        Prediction(label: "stop", confidence: 0.38),
        Prediction(label: "yield", confidence: 0.31),
        Prediction(label: "speed_limit_50", confidence: 0.2),
        Prediction(label: "no_entry", confidence: 0.09),
        Prediction(label: "roundabout", confidence: 0.02),
    ]
    /// A model with fewer than five classes returns fewer than five predictions.
    static let twoClasses = [
        Prediction(label: "stop", confidence: 0.996),
        Prediction(label: "yield", confidence: 0.004),
    ]

    static let summary = ModelSummary(classCount: 6, validationAccuracy: 0.912, epochs: 15)

    static func model(
        predictions: [Prediction], image: Bool = true, activity: Activity = .idle
    ) -> AppModel {
        AppModel.preview(
            history: activity == .training ? AppModel.previewHistory(completed: 3) : [],
            activity: activity,
            modelSummary: summary,
            testImageName: image ? "stop_sign_0042.png" : nil,
            predictions: predictions
        )
    }
}

private struct ClassifyPreview: View {
    let model: AppModel
    var width: CGFloat = 920
    var height: CGFloat = 640

    var body: some View {
        NavigationStack {
            ClassifyView(model: model)
                .navigationTitle("Classify")
        }
        .frame(width: width, height: height)
    }
}

#Preview("No model, no dataset") {
    ClassifyPreview(model: AppModel.preview(classNames: []))
}

#Preview("No model, dataset ready") {
    ClassifyPreview(model: AppModel.preview())
}

#Preview("Training") {
    ClassifyPreview(
        model: ClassifySamples.model(predictions: [], image: false, activity: .training)
    )
}

#Preview("Importing") {
    ClassifyPreview(model: AppModel.preview(
        activity: .loadingDataset, loadingProgress: 0.4, modelSummary: ClassifySamples.summary
    ))
}

#Preview("Empty") {
    ClassifyPreview(model: ClassifySamples.model(predictions: [], image: false))
}

#Preview("Empty, AX5") {
    ClassifyPreview(
        model: ClassifySamples.model(predictions: [], image: false), width: 420, height: 760
    )
    .dynamicTypeSize(.accessibility5)
}

#Preview("Drop zone, targeted") {
    HStack(spacing: Theme.Space.l) {
        ImageDropZone(isTargeted: false, classCount: 43, chooseImage: {})
        ImageDropZone(isTargeted: true, classCount: 1, chooseImage: {})
    }
    .padding()
    .frame(width: 900, height: 420)
    .background(Theme.Surface.page)
}

#Preview("Result, high") {
    ClassifyPreview(model: ClassifySamples.model(predictions: ClassifySamples.high))
}

#Preview("Result, medium") {
    ClassifyPreview(model: ClassifySamples.model(predictions: ClassifySamples.medium))
}

#Preview("Result, low (Not Sure)") {
    ClassifyPreview(model: ClassifySamples.model(predictions: ClassifySamples.low))
}

#Preview("Result, two classes, dark") {
    ClassifyPreview(model: ClassifySamples.model(predictions: ClassifySamples.twoClasses))
        .environment(\.colorScheme, .dark)
}

#Preview("Result, narrow") {
    ClassifyPreview(
        model: ClassifySamples.model(predictions: ClassifySamples.low), width: 420, height: 900
    )
}

#Preview("Result, AX5") {
    ClassifyPreview(
        model: ClassifySamples.model(predictions: ClassifySamples.medium),
        width: 480, height: 900
    )
    .dynamicTypeSize(.accessibility5)
}

#Preview("Analysis failed") {
    ClassifyPreview(model: ClassifySamples.model(predictions: []))
}

#Preview("Hero card, all tiers") {
    VStack(spacing: Theme.Space.l) {
        HeroCard(label: "speed_limit_50", confidence: 0.973)
        HeroCard(label: "speed_limit_50", confidence: 0.72)
        HeroCard(label: "speed_limit_50", confidence: 0.38)
    }
    .padding()
    .frame(width: 560)
    .background(Theme.Surface.page)
}
#endif
