import CoreGraphics
import Foundation
import Observation

// MARK: - Value types

/// One of the three steps of the app, in the order a user normally walks through them.
nonisolated enum AppStep: String, CaseIterable, Identifiable, Sendable {
    case dataset, train, classify

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dataset: "Dataset"
        case .train: "Training"
        case .classify: "Classify"
        }
    }

    /// SF Symbol name.
    var symbol: String {
        switch self {
        case .dataset: "photo.stack"
        case .train: "brain"
        case .classify: "viewfinder"
        }
    }

    /// Key used with ⌘ to jump to the step (⌘1, ⌘2, ⌘3).
    var shortcutKey: Character {
        switch self {
        case .dataset: "1"
        case .train: "2"
        case .classify: "3"
        }
    }
}

/// What a step is up to, for the sidebar / tab bar: one line of text plus a state to draw.
nonisolated struct StepSummary: Equatable, Sendable {
    nonisolated enum State: Equatable, Sendable {
        /// Nothing to report yet, or ready to go.
        case idle
        /// The step cannot be used right now (see the subtitle for why).
        case blocked
        /// Work is in progress. The associated fraction is `nil` when it cannot be measured.
        case running(Double?)
        /// The step's result exists.
        case done
    }

    var subtitle: String
    var state: State
}

/// A message for the user, shown by the shell in its status bar.
///
/// `error` and `warning` notices stay until dismissed or replaced; `info` and `success`
/// notices are short-lived. Each posted notice gets a new `id`, so the shell can restart
/// its auto-dismiss timer and re-announce a repeated message.
nonisolated struct Notice: Equatable, Identifiable, Sendable {
    nonisolated enum Kind: Equatable, Sendable { case progress, info, success, warning, error }

    let id: Int
    let kind: Kind
    let message: String
    /// The step that is the natural continuation, offered as a "Next" button.
    let next: AppStep?

    init(id: Int, kind: Kind, message: String, next: AppStep? = nil) {
        self.id = id
        self.kind = kind
        self.message = message
        self.next = next
    }
}

/// The single long-running job the model can be busy with. Only one runs at a time.
nonisolated enum Activity: Equatable, Sendable {
    case idle, loadingDataset, training
}

/// How the most recent training run ended.
nonisolated enum RunOutcome: Equatable, Sendable {
    /// All epochs ran and the model was saved.
    case finished
    /// The user stopped the run; the previous model (if any) was kept.
    case cancelled
    /// All epochs ran and the model is usable in this session, but writing it to disk failed.
    /// The associated value is the readable error.
    case saveFailed(String)
}

/// Facts about the model currently held in `AppModel.classifier`.
///
/// `AppModel.classifier` itself wraps MLX state that cannot exist in SwiftUI previews and
/// says nothing about where the model came from. This plain value fills that gap: the
/// Training screen needs it to describe "the current model" (also when the last run was
/// stopped and an older model was kept), and the previews need it to show a model at all.
nonisolated struct ModelSummary: Equatable, Sendable {
    var classCount: Int
    /// `nil` for a model loaded from disk (the file does not store it), or when the run held
    /// out no validation images.
    var validationAccuracy: Float?
    /// Epochs the model was trained for; `nil` for a model loaded from disk.
    var epochs: Int?
    /// `nil` for a model loaded from disk.
    var trainedAt: Date?
}

// MARK: - AppModel

@Observable
final class AppModel {
    /// Side length images are resized to. Must be divisible by 8.
    nonisolated static let imageSize = 48

    /// Smallest number of images that makes training hold out a validation set.
    ///
    /// Mirrors `n >= 50` in `TrafficSignClassifier.train(on:config:progress:)`. Keep the two in
    /// step: when that threshold changes, change this too.
    nonisolated static let minimumImagesForValidation = 50

    var config = TrainingConfig()

    private(set) var dataset: LabeledImages?
    private(set) var datasetName: String?
    private(set) var classifier: TrafficSignClassifier?
    private(set) var history: [EpochReport] = []

    /// The latest message of any kind, including the per-epoch `progress` lines that never
    /// reach the status bar. Written through `post(_:_:next:)`.
    private(set) var status = "Choose a folder with one subfolder per traffic sign."

    /// The notice the shell shows, or `nil`. Progress messages never appear here.
    private(set) var notice: Notice?

    /// What the model is busy with right now.
    private(set) var activity: Activity = .idle

    /// Whether any long-running job (importing or training) is in progress.
    var isBusy: Bool { activity != .idle }
    var isLoadingDataset: Bool { activity == .loadingDataset }
    var isTraining: Bool { activity == .training }

    /// Fraction of dataset images decoded so far, 0…1; `nil` unless importing.
    private(set) var loadingProgress: Double?

    /// Images decoded so far and the total, once known; `nil` unless importing. Updated
    /// together with `loadingProgress` (every 250 images).
    private(set) var loadingCounts: (done: Int, total: Int)?

    /// One 48×48 picture per class, keyed by class name: the first image of that class.
    /// Includes ignored classes. Rebuilt whenever the dataset is replaced or cleared.
    private(set) var classThumbnails: [String: CGImage] = [:]

    private(set) var testImage: CGImage?
    private(set) var predictions: [Prediction] = []

    /// File name of `testImage`, for display. Set together with it by `classify(imageAt:)`.
    private(set) var testImageName: String?

    /// Number of images classified successfully so far in this session. Views key
    /// per-result feedback (haptics) on it, because `predictions` can repeat itself.
    private(set) var classificationCount = 0

    /// How the last training run ended. `nil` while a run is in progress and before the first
    /// run of the session. Kept after the run so screens can describe it.
    private(set) var lastRunOutcome: RunOutcome?

    /// When the latest (or current) run started. Kept after the run ends.
    private(set) var trainingStartedAt: Date?

    /// When the latest run ended; `nil` while it is running.
    private(set) var trainingEndedAt: Date?

    /// Describes `classifier`: set when a saved model is loaded (class count only) and when a
    /// run finishes (from the last epoch report). A cancelled run leaves it untouched,
    /// because that run's model is thrown away and `classifier` stays the previous one.
    private(set) var modelSummary: ModelSummary?

    @ObservationIgnored private var noticeCounter = 0
    private var work: Task<Void, Never>?

    private static var modelURL: URL {
        URL.applicationSupportDirectory.appending(path: "TrafficSignModel.safetensors")
    }

    /// - Parameter loadSavedModel: Pass `false` to skip reading the saved model from disk
    ///   (previews and tests).
    init(loadSavedModel: Bool = true) {
        guard loadSavedModel else { return }
        if FileManager.default.fileExists(atPath: Self.modelURL.path(percentEncoded: false)),
           let saved = try? TrafficSignClassifier.load(from: Self.modelURL) {
            classifier = saved
            modelSummary = ModelSummary(classCount: saved.classNames.count)
            // Not a `post`: loading a saved model is not news.
            status = "Loaded saved model with \(saved.classNames.count) classes."
        }
    }

    // MARK: Messages

    /// Records `message` as the latest `status`. Every kind except `.progress` is also shown
    /// to the user as a new `notice`.
    private func post(_ kind: Notice.Kind, _ message: String, next: AppStep? = nil) {
        status = message
        guard kind != .progress else { return }
        noticeCounter += 1
        notice = Notice(id: noticeCounter, kind: kind, message: message, next: next)
    }

    /// Hides the current notice. `status` keeps its text.
    func dismissNotice() {
        notice = nil
    }

    /// "1 image", "2,130 images".
    private static func count(_ number: Int, _ noun: String) -> String {
        "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")"
    }

    // MARK: Dataset

    /// Imports folders. With `adding` (used for drops), each folder is one class named after
    /// it, whatever its internal structure, and the classes join the current dataset (a class
    /// with the same name is replaced). Otherwise a folder holding images is one class and a
    /// folder holding class folders contributes each of them, replacing the dataset.
    func importDataset(from folders: [URL], adding: Bool = false) {
        // Refuse while a job runs: a cancelled job's task finishes later and would otherwise
        // overwrite the new job's state. Every UI entry point already checks `isBusy` too.
        guard !folders.isEmpty, !isBusy else { return }
        cancel()
        let existing = adding ? dataset : nil
        activity = .loadingDataset
        loadingProgress = 0
        loadingCounts = nil
        if existing == nil {
            let isRoot = !adding && folders.count == 1
                && !TrafficSignDataset.isClassFolder(folders[0])
            datasetName = isRoot ? folders[0].lastPathComponent : "Custom dataset"
        }
        post(.progress, "Reading images…")

        work = Task {
            let result = await Self.loadDataset(
                from: folders, eachIsClass: adding, merging: existing
            ) { done, total in
                Task { @MainActor in self.updateLoading(done: done, total: total) }
            }

            loadingProgress = nil
            loadingCounts = nil
            activity = .idle
            switch result {
            case .success(let data):
                replaceDataset(with: data)
                postLoaded(data)
            case .failure(is CancellationError):
                post(.info, "Import cancelled.")
            case .failure(let error):
                if !adding { replaceDataset(with: nil) }
                post(.error, error.localizedDescription)
            }
        }
    }

    /// Ignores progress that arrives after the import ended (callbacks hop to the main actor
    /// asynchronously, so a late one would otherwise leave a stale progress bar behind).
    private func updateLoading(done: Int, total: Int) {
        guard isLoadingDataset, total > 0 else { return }
        loadingProgress = Double(done) / Double(total)
        loadingCounts = (done, total)
    }

    private func postLoaded(_ data: LabeledImages) {
        var message = "Loaded \(Self.count(data.count, "image")) "
            + "in \(Self.count(data.classNames.count, "class"))."
        let trainable = activeClasses.count >= 2
        if data.skippedFiles > 0 {
            message += " \(Self.count(data.skippedFiles, "unreadable file")) skipped."
        }
        if !trainable {
            message += " Training needs at least two classes that are not ignored."
        }
        let kind: Notice.Kind = data.skippedFiles > 0 || !trainable ? .warning : .success
        post(kind, message, next: trainable ? .train : nil)
    }

    /// Removes the loaded dataset and the ignored-class choices. The trained model is kept.
    func clearDataset() {
        guard !isBusy else { return }
        replaceDataset(with: nil)
        datasetName = nil
        ignoredClasses = []
        post(.info, "Dataset cleared. Choose or drop folders to start again.")
    }

    private func replaceDataset(with newDataset: LabeledImages?) {
        dataset = newDataset
        rebuildThumbnails()
    }

    // MARK: Class thumbnails

    /// Rebuilds `classThumbnails` from the first image of each class: O(classes), never
    /// O(images).
    ///
    /// `LabeledImages.pixels` holds `imageSize × imageSize × 3` RGB bytes (row-major, 8 bits
    /// per channel, no alpha) per image, and images are stored contiguously per class in
    /// `classNames` order (the loader appends class by class; `keeping` and `merged` preserve
    /// that). A class's first image therefore sits at the sum of the preceding `classCounts`.
    private func rebuildThumbnails() {
        guard let dataset else {
            classThumbnails = [:]
            return
        }
        let side = dataset.imageSize
        let bytesPerImage = side * side * 3
        var thumbnails: [String: CGImage] = [:]
        var first = 0
        for (index, (name, count)) in zip(dataset.classNames, dataset.classCounts).enumerated() {
            defer { first += count }
            guard count > 0 else { continue }
            #if DEBUG
            assert(
                dataset.labels[first] == Int32(index)
                    && dataset.labels[first + count - 1] == Int32(index),
                "LabeledImages must store each class's images contiguously, in class order")
            #endif
            let start = first * bytesPerImage
            if let image = Self.thumbnail(
                rgb: dataset.pixels[start ..< start + bytesPerImage], side: side) {
                thumbnails[name] = image
            }
        }
        classThumbnails = thumbnails
    }

    /// Wraps `side × side × 3` packed RGB bytes in a `CGImage`.
    private static func thumbnail(rgb: ArraySlice<UInt8>, side: Int) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        if let provider = CGDataProvider(data: Data(rgb) as CFData),
           let image = CGImage(
                width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 24,
                bytesPerRow: side * 3, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent) {
            return image
        }
        // 24-bit pixels are not accepted everywhere; repack as RGBX (skipped last byte).
        var padded = [UInt8]()
        padded.reserveCapacity(side * side * 4)
        var index = rgb.startIndex
        while index < rgb.endIndex {
            padded.append(contentsOf: rgb[index ..< index + 3])
            padded.append(255)
            index += 3
        }
        guard let provider = CGDataProvider(data: Data(padded) as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: side * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Class selection

    /// One class folder of the loaded dataset.
    struct ClassInfo: Identifiable {
        let name: String
        let imageCount: Int
        var id: String { name }
    }

    /// Class folders left out of training. Kept by name, so the choice survives re-importing
    /// the same folder.
    private(set) var ignoredClasses: Set<String> = []

    private var allClasses: [ClassInfo] {
        guard let dataset else { return [] }
        return zip(dataset.classNames, dataset.classCounts).map(ClassInfo.init)
    }

    /// Classes that will be trained on, in dataset order.
    var activeClasses: [ClassInfo] { allClasses.filter { !ignoredClasses.contains($0.name) } }

    /// Classes of the current dataset that the user ignored, in dataset order.
    var inactiveClasses: [ClassInfo] { allClasses.filter { ignoredClasses.contains($0.name) } }

    var activeImageCount: Int { activeClasses.reduce(0) { $0 + $1.imageCount } }

    func ignoreClass(_ name: String) {
        ignoredClasses.insert(name)
    }

    func includeClass(_ name: String) {
        ignoredClasses.remove(name)
    }

    // MARK: Derived state

    var hasDataset: Bool { dataset != nil }

    /// Whether a trained model is available. True exactly when `classifier` is set;
    /// `modelSummary` is set and cleared together with it, which is what lets previews, which
    /// cannot build a classifier, show a model.
    var hasModel: Bool { classifier != nil || modelSummary != nil }

    /// Classes the current model can tell apart; 0 without a model.
    var modelClassCount: Int { classifier?.classNames.count ?? modelSummary?.classCount ?? 0 }

    /// Images in the loaded dataset, including those of ignored classes.
    var totalImageCount: Int { dataset?.count ?? 0 }

    /// Whether the dataset has enough classes to train on (at least 2 that are not ignored).
    var isDatasetReady: Bool { activeClasses.count >= 2 && !isLoadingDataset }

    /// Same conditions `train()` checks, plus "nothing else is running".
    var canTrain: Bool { isDatasetReady && !isBusy }

    /// Why `canTrain` is false, as a short sentence; `nil` when training can start.
    var trainBlockedReason: String? {
        guard !canTrain else { return nil }
        if isLoadingDataset { return "Images are still loading." }
        if isTraining { return "Training is already running." }
        if !hasDataset { return "Add a dataset first." }
        return "Keep at least two classes that are not ignored."
    }

    var canClassify: Bool { hasModel && !isBusy }

    /// Fraction of epochs reported so far, 0…1. 0 before the first report.
    var trainingProgress: Double {
        guard let last = history.last, last.epochs > 0 else { return 0 }
        return Double(last.epoch) / Double(last.epochs)
    }

    /// Highest validation accuracy of the current run's epochs; `nil` when none was measured.
    var bestValidationAccuracy: Float? { history.compactMap(\.validationAccuracy).max() }

    /// Whether training will hold out a validation set, judged by dataset size alone (see
    /// `minimumImagesForValidation`). A `config.validationSplit` of 0 also disables it.
    var willHoldOutValidation: Bool { activeImageCount >= Self.minimumImagesForValidation }

    /// One line and a state for each step, for the sidebar and tab bar.
    func summary(for step: AppStep) -> StepSummary {
        switch step {
        case .dataset:
            if isLoadingDataset {
                var text = "Reading images…"
                if let loadingProgress {
                    text += " " + loadingProgress.formatted(.percent.precision(.fractionLength(0)))
                }
                return StepSummary(subtitle: text, state: .running(loadingProgress))
            }
            guard hasDataset else { return StepSummary(subtitle: "No images yet", state: .idle) }
            return StepSummary(
                subtitle: "\(Self.count(activeClasses.count, "class")) · "
                    + Self.count(activeImageCount, "image"),
                state: .done)

        case .train:
            if isLoadingDataset {
                return StepSummary(subtitle: "Loading images…", state: .blocked)
            }
            if isTraining {
                guard let last = history.last else {
                    return StepSummary(subtitle: "Preparing…", state: .running(nil))
                }
                return StepSummary(
                    subtitle: "Epoch \(last.epoch) of \(last.epochs)",
                    state: .running(trainingProgress))
            }
            switch lastRunOutcome {
            case .finished, .saveFailed:
                var text = "Trained"
                if let accuracy = modelSummary?.validationAccuracy {
                    text += " · " + accuracy.formatted(.percent.precision(.fractionLength(1)))
                        + " val"
                }
                return StepSummary(subtitle: text, state: .done)
            case .cancelled, nil:
                break
            }
            guard hasDataset else {
                return StepSummary(subtitle: "Add a dataset first", state: .blocked)
            }
            guard activeClasses.count >= 2 else {
                return StepSummary(subtitle: "Keep at least 2 classes", state: .blocked)
            }
            return StepSummary(
                subtitle: "Ready · \(Self.count(config.epochs, "epoch"))", state: .idle)

        case .classify:
            if isTraining {
                return StepSummary(subtitle: "Available after training", state: .blocked)
            }
            if isLoadingDataset {
                return StepSummary(subtitle: "Available after loading", state: .blocked)
            }
            guard hasModel else {
                return StepSummary(subtitle: "Train a model first", state: .blocked)
            }
            return StepSummary(
                subtitle: "Model ready · \(Self.count(modelClassCount, "class"))", state: .done)
        }
    }

    // MARK: Training

    func train() {
        guard let dataset, !isBusy else { return }
        let kept = Set(activeClasses.map(\.name))
        guard kept.count >= 2 else {
            post(.warning, "Training needs at least two classes that are not ignored.")
            return
        }
        cancel()
        activity = .training
        history = []
        predictions = []
        lastRunOutcome = nil
        trainingStartedAt = Date()
        trainingEndedAt = nil
        post(.progress, "Training on \(kept.count) of \(dataset.classNames.count) classes…")
        let config = self.config

        work = Task {
            let trained = await Self.runTraining(on: dataset, keeping: kept, config: config) { report in
                Task { @MainActor in self.record(report) }
            }

            activity = .idle
            trainingEndedAt = Date()
            if Task.isCancelled {
                lastRunOutcome = .cancelled
                refreshPredictions()
                post(.info, hasModel
                     ? "Training stopped. Kept the previous model."
                     : "Training stopped. No model was saved.")
                return
            }
            classifier = trained
            modelSummary = ModelSummary(
                classCount: trained.classNames.count,
                validationAccuracy: history.last?.validationAccuracy,
                epochs: history.last?.epoch,
                trainedAt: trainingEndedAt)
            refreshPredictions()
            do {
                try FileManager.default.createDirectory(
                    at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
                try trained.save(to: Self.modelURL)
                lastRunOutcome = .finished
                post(.success, "Training finished. Model saved.", next: .classify)
            } catch {
                lastRunOutcome = .saveFailed(error.localizedDescription)
                post(.warning,
                     "Training finished, but saving failed: \(error.localizedDescription)")
            }
        }
    }

    // Heavy work runs off the main actor. `@concurrent` (instead of Task.detached) keeps it
    // inside the calling task, so `cancel()` reaches the loops via Task.isCancelled.

    @concurrent
    private nonisolated static func loadDataset(
        from folders: [URL], eachIsClass: Bool, merging existing: LabeledImages?,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> Result<LabeledImages, Error> {
        let scoped = folders.map { $0.startAccessingSecurityScopedResource() }
        defer {
            for (folder, started) in zip(folders, scoped) where started {
                folder.stopAccessingSecurityScopedResource()
            }
        }
        return Result {
            let loaded = try TrafficSignDataset.load(
                classFolders: TrafficSignDataset.resolveClassFolders(folders, eachIsClass: eachIsClass),
                source: folders[0], imageSize: imageSize, progress: progress)
            return existing?.merged(with: loaded) ?? loaded
        }
    }

    @concurrent
    private nonisolated static func runTraining(
        on fullDataset: LabeledImages, keeping kept: Set<String>, config: TrainingConfig,
        onEpoch: @escaping @Sendable (EpochReport) -> Void
    ) async -> TrafficSignClassifier {
        let dataset = fullDataset.keeping(classes: kept)
        let classifier = TrafficSignClassifier(classNames: dataset.classNames, imageSize: dataset.imageSize)
        classifier.train(on: dataset, config: config, progress: onEpoch)
        return classifier
    }

    private func record(_ report: EpochReport) {
        history.append(report)
        let accuracy = report.validationAccuracy.map { String(format: ", val acc %.1f%%", $0 * 100) } ?? ""
        let loss = String(format: "%.3f", report.trainLoss)
        post(.progress, "Epoch \(report.epoch)/\(report.epochs): loss \(loss)\(accuracy)")
    }

    func cancel() {
        work?.cancel()
        work = nil
    }

    // MARK: Inference

    func classify(imageAt url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let image = ImageLoader.cgImage(at: url) else {
            // The previous image and result stay on screen.
            post(.error, "“\(url.lastPathComponent)” couldn’t be opened as an image.")
            return
        }
        testImage = image
        testImageName = url.lastPathComponent
        predictions = classifier?.predict(image) ?? []
        classificationCount += 1
        // A "couldn't be opened" error from an earlier file no longer applies.
        if notice?.kind == .error { notice = nil }
    }

    /// Forgets the image being classified and its result.
    func clearClassification() {
        testImage = nil
        predictions = []
        testImageName = nil
    }

    /// Re-runs the current model on the kept image. `train()` clears `predictions` but keeps
    /// `testImage`, so without this a kept image would show with no result after the run
    /// ends, with the new model or, if the run was stopped, with the previous one.
    private func refreshPredictions() {
        predictions = testImage.flatMap { classifier?.predict($0) } ?? []
    }
}

// MARK: - Previews

#if DEBUG
extension AppModel {
    /// A model in a chosen state for SwiftUI previews. Reads nothing from disk and builds no
    /// classifier (MLX needs a real GPU), so `classifier` stays `nil`; pass `modelSummary`
    /// to have a model that `hasModel` reports. Calling `classify(imageAt:)` on it yields
    /// no predictions; pass `predictions` instead.
    ///
    /// The dataset is synthetic: every class is a flat colour with a lighter diagonal band
    /// (hue by class index), `imagesPerClass` times.
    ///
    /// - Parameters:
    ///   - classNames: Class names; empty gives a model with no dataset.
    ///   - ignoring: Names of classes to ignore.
    ///   - history: Epoch reports so far. Use `previewHistory(...)` for plausible ones.
    ///   - outcome: `lastRunOutcome`. Non-`nil` also sets both training dates.
    ///   - activity: `.training` also sets `trainingStartedAt`; `.loadingDataset` shows
    ///     `loadingProgress`.
    ///   - elapsed: Seconds the run has taken (or took), for the training dates.
    ///   - modelSummary: The model `hasModel` reports. `nil` means no model; a finished
    ///     `outcome` with a `history` derives one when omitted.
    ///   - testImageName: Shows the first class's picture as the test image, with `predictions`.
    static func preview(
        classNames: [String] = [
            "stop", "yield", "speed_limit_50", "no_entry", "school_crossing", "roundabout",
        ],
        imagesPerClass: Int = 40,
        ignoring ignored: Set<String> = [],
        datasetName: String? = "Sample Signs",
        config: TrainingConfig = TrainingConfig(),
        history: [EpochReport] = [],
        outcome: RunOutcome? = nil,
        activity: Activity = .idle,
        loadingProgress: Double? = nil,
        elapsed: TimeInterval = 95,
        modelSummary: ModelSummary? = nil,
        testImageName: String? = nil,
        predictions: [Prediction] = [],
        notice: Notice? = nil
    ) -> AppModel {
        let model = AppModel(loadSavedModel: false)
        model.config = config
        model.history = history
        model.activity = activity
        model.lastRunOutcome = outcome
        model.ignoredClasses = ignored
        model.notice = notice
        model.noticeCounter = notice?.id ?? 0
        if let notice { model.status = notice.message }

        if !classNames.isEmpty {
            model.datasetName = datasetName
            model.replaceDataset(with: syntheticDataset(classNames, imagesPerClass))
        }
        if activity == .loadingDataset {
            model.loadingProgress = loadingProgress ?? 0.4
        }

        if outcome != nil || activity == .training || !history.isEmpty {
            let now = Date.now
            model.trainingStartedAt = now.addingTimeInterval(-elapsed)
            model.trainingEndedAt = activity == .training ? nil : now
        }
        switch outcome {
        case .finished, .saveFailed:
            model.modelSummary = modelSummary ?? ModelSummary(
                classCount: max(classNames.count - ignored.count, 0),
                validationAccuracy: history.last?.validationAccuracy,
                epochs: history.last?.epoch,
                trainedAt: model.trainingEndedAt)
        case .cancelled, nil:
            model.modelSummary = modelSummary
        }

        if let testImageName {
            model.testImageName = testImageName
            model.testImage = classNames.first.flatMap { model.classThumbnails[$0] }
            model.predictions = predictions
            model.classificationCount = 1
        }
        return model
    }

    /// Plausible epoch reports for previews: loss decays, accuracy climbs.
    ///
    /// - Parameters:
    ///   - completed: Reports to produce (at most `epochs`).
    ///   - withValidation: `false` mimics a dataset too small for a validation set.
    static func previewHistory(
        completed: Int = 15, of epochs: Int = 15, withValidation: Bool = true
    ) -> [EpochReport] {
        (0 ..< max(min(completed, epochs), 0)).map { index in
            let epoch = index + 1
            let progress = Double(epoch) / Double(max(epochs, 1))
            return EpochReport(
                epoch: epoch, epochs: epochs,
                trainLoss: Float(2.4 * exp(-3.2 * progress) + 0.06),
                validationAccuracy: withValidation
                    ? Float(0.97 - 0.7 * exp(-4.0 * progress)) : nil)
        }
    }

    private static func syntheticDataset(
        _ names: [String], _ imagesPerClass: Int
    ) -> LabeledImages {
        let side = imageSize
        let count = max(imagesPerClass, 1)
        var pixels = [UInt8]()
        pixels.reserveCapacity(names.count * count * side * side * 3)
        for index in names.indices {
            let (red, green, blue) = previewColor(hue: Double(index) / Double(max(names.count, 1)))
            var tile = [UInt8]()
            tile.reserveCapacity(side * side * 3)
            for row in 0 ..< side {
                for column in 0 ..< side {
                    let band = abs(row - column) < side / 6
                    for channel in [red, green, blue] {
                        tile.append(band ? UInt8(min(Int(channel) + 70, 255)) : channel)
                    }
                }
            }
            for _ in 0 ..< count { pixels += tile }
        }
        return LabeledImages(
            classNames: names,
            classCounts: Array(repeating: count, count: names.count),
            imageSize: side,
            pixels: pixels,
            labels: names.indices.flatMap { Array(repeating: Int32($0), count: count) },
            skippedFiles: 0)
    }

    /// A mid-saturation colour for `hue` in 0…1 (HSB with s = 0.55, b = 0.75).
    private static func previewColor(hue: Double) -> (UInt8, UInt8, UInt8) {
        let sector = (hue * 6).truncatingRemainder(dividingBy: 6)
        let fraction = sector - sector.rounded(.down)
        let value = 0.75, low = value * (1 - 0.55)
        let falling = value * (1 - 0.55 * fraction), rising = value * (1 - 0.55 * (1 - fraction))
        let (red, green, blue): (Double, Double, Double) = switch Int(sector) {
        case 0: (value, rising, low)
        case 1: (falling, value, low)
        case 2: (low, value, rising)
        case 3: (low, falling, value)
        case 4: (rising, low, value)
        default: (value, low, falling)
        }
        return (UInt8(red * 255), UInt8(green * 255), UInt8(blue * 255))
    }
}
#endif
