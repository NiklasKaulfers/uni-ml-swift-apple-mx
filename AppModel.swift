import CoreGraphics
import Foundation
import Observation

@Observable
final class AppModel {
    /// Side length images are resized to. Must be divisible by 8.
    nonisolated static let imageSize = 48

    var config = TrainingConfig()

    private(set) var dataset: LabeledImages?
    private(set) var datasetName: String?
    private(set) var classifier: TrafficSignClassifier?
    private(set) var history: [EpochReport] = []
    private(set) var status = "Choose a folder with one subfolder per traffic sign."
    private(set) var isBusy = false
    private(set) var loadingProgress: Double?

    private(set) var testImage: CGImage?
    private(set) var predictions: [Prediction] = []

    private var work: Task<Void, Never>?

    private static var modelURL: URL {
        URL.applicationSupportDirectory.appending(path: "TrafficSignModel.safetensors")
    }

    init() {
        if FileManager.default.fileExists(atPath: Self.modelURL.path(percentEncoded: false)),
           let saved = try? TrafficSignClassifier.load(from: Self.modelURL) {
            classifier = saved
            status = "Loaded saved model with \(saved.classNames.count) classes."
        }
    }

    // MARK: Dataset

    func importDataset(from folder: URL) {
        cancel()
        isBusy = true
        loadingProgress = 0
        datasetName = folder.lastPathComponent
        status = "Reading images…"

        work = Task {
            let result = await Self.loadDataset(from: folder) { done, total in
                Task { @MainActor in self.loadingProgress = Double(done) / Double(total) }
            }

            loadingProgress = nil
            isBusy = false
            switch result {
            case .success(let data):
                dataset = data
                let skipped = data.skippedFiles > 0 ? " (\(data.skippedFiles) unreadable files skipped)" : ""
                status = "Loaded \(data.count) images in \(data.classNames.count) classes\(skipped)."
            case .failure(is CancellationError):
                status = "Import cancelled."
            case .failure(let error):
                dataset = nil
                status = error.localizedDescription
            }
        }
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

    // MARK: Training

    func train() {
        guard let dataset else { return }
        let kept = Set(activeClasses.map(\.name))
        guard kept.count >= 2 else {
            status = "Training needs at least two classes that are not ignored."
            return
        }
        cancel()
        isBusy = true
        history = []
        predictions = []
        status = "Training on \(kept.count) of \(dataset.classNames.count) classes…"
        let config = self.config

        work = Task {
            let trained = await Self.runTraining(on: dataset, keeping: kept, config: config) { report in
                Task { @MainActor in self.record(report) }
            }

            isBusy = false
            if Task.isCancelled {
                status = "Training stopped. Kept the previous model."
                return
            }
            classifier = trained
            do {
                try FileManager.default.createDirectory(
                    at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
                try trained.save(to: Self.modelURL)
                status = "Training finished. Model saved."
            } catch {
                status = "Training finished, but saving failed: \(error.localizedDescription)"
            }
        }
    }

    // Heavy work runs off the main actor. `@concurrent` (instead of Task.detached) keeps it
    // inside the calling task, so `cancel()` reaches the loops via Task.isCancelled.

    @concurrent
    private nonisolated static func loadDataset(
        from folder: URL, progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> Result<LabeledImages, Error> {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        return Result { try TrafficSignDataset.load(from: folder, imageSize: imageSize, progress: progress) }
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
        status = "Epoch \(report.epoch)/\(report.epochs): loss \(String(format: "%.3f", report.trainLoss))\(accuracy)"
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
            status = "Could not read \(url.lastPathComponent)."
            return
        }
        testImage = image
        predictions = classifier?.predict(image) ?? []
    }
}
