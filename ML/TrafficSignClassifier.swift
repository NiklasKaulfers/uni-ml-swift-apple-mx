import CoreGraphics
import Foundation
import MLX
import MLXNN
import MLXOptimizers

nonisolated struct TrainingConfig: Sendable {
    var epochs = 15
    var batchSize = 64
    var learningRate: Float = 1e-3
    /// Fraction of images held out to measure accuracy on unseen data.
    var validationSplit = 0.15
}

nonisolated struct EpochReport: Sendable, Identifiable {
    let epoch: Int
    let epochs: Int
    let trainLoss: Float
    /// `nil` when the dataset is too small to hold out a validation set.
    let validationAccuracy: Float?

    var id: Int { epoch }
}

nonisolated struct Prediction: Sendable, Identifiable {
    let label: String
    let confidence: Float

    var id: String { label }
}

nonisolated enum ClassifierError: LocalizedError {
    case invalidModelFile

    var errorDescription: String? {
        "The saved model file is missing its class list or image size."
    }
}

/// Wraps the MLX model: training, inference, and persistence.
///
/// Not thread-safe: use one instance from one task at a time (MLX evaluation itself
/// is not meant to be driven concurrently from several threads).
nonisolated final class TrafficSignClassifier: @unchecked Sendable {
    let classNames: [String]
    let imageSize: Int
    private let model: TrafficSignNet

    init(classNames: [String], imageSize: Int) {
        self.classNames = classNames
        self.imageSize = imageSize
        self.model = TrafficSignNet(numClasses: classNames.count, imageSize: imageSize)
        eval(model)
    }

    // MARK: Training

    /// Trains from scratch on `data`. Stops early (keeping the weights so far) if the
    /// surrounding task is cancelled.
    func train(
        on data: LabeledImages,
        config: TrainingConfig,
        progress: (EpochReport) -> Void
    ) {
        precondition(data.imageSize == imageSize && data.classNames == classNames)

        let n = data.count
        let images = MLXArray(data.pixels, [n, imageSize, imageSize, 3])
        let labels = MLXArray(data.labels)

        let shuffled = Array(0..<n).shuffled()
        let validationCount = n >= 50 ? Int(Double(n) * config.validationSplit) : 0
        let validationIndices = Array(shuffled[..<validationCount])
        let trainIndices = Array(shuffled[validationCount...])

        let optimizer = Adam(learningRate: config.learningRate)
        let lossAndGradient = valueAndGrad(model: model) { model, x, y in
            crossEntropy(logits: model(x), targets: y, reduction: .mean)
        }

        for epoch in 1...config.epochs {
            model.train(true)
            var lossSum: Float = 0
            let order = trainIndices.shuffled()

            for start in stride(from: 0, to: order.count, by: config.batchSize) {
                if Task.isCancelled { return }
                let batch = MLXArray(order[start..<min(start + config.batchSize, order.count)].map(Int32.init))
                let x = Self.normalize(images.take(batch, axis: 0))
                let y = labels.take(batch, axis: 0)

                let (loss, gradients) = lossAndGradient(model, x, y)
                optimizer.update(model: model, gradients: gradients)
                eval(model, optimizer, loss)
                lossSum += loss.item(Float.self) * Float(batch.size)
            }

            let accuracy = validationIndices.isEmpty
                ? nil
                : accuracy(images: images, labels: labels, indices: validationIndices)
            progress(EpochReport(
                epoch: epoch,
                epochs: config.epochs,
                trainLoss: lossSum / Float(max(trainIndices.count, 1)),
                validationAccuracy: accuracy
            ))
        }
        model.train(false)
    }

    private func accuracy(images: MLXArray, labels: MLXArray, indices: [Int]) -> Float {
        model.train(false)
        defer { model.train(true) }
        var correct = 0
        for start in stride(from: 0, to: indices.count, by: 256) {
            let batch = MLXArray(indices[start..<min(start + 256, indices.count)].map(Int32.init))
            let logits = model(Self.normalize(images.take(batch, axis: 0)))
            let hits = (logits.argMax(axis: 1).asType(.int32) .== labels.take(batch, axis: 0))
            correct += Int(hits.asType(.int32).sum().item(Int32.self))
        }
        return Float(correct) / Float(indices.count)
    }

    // MARK: Inference

    func predict(_ image: CGImage, topK: Int = 5) -> [Prediction] {
        guard let rgb = ImageLoader.rgbPixels(of: image, size: imageSize) else { return [] }
        model.train(false)
        let x = Self.normalize(MLXArray(rgb, [1, imageSize, imageSize, 3]))
        let probabilities = softmax(model(x), axis: -1).asArray(Float.self)
        return zip(classNames, probabilities)
            .map { Prediction(label: $0, confidence: $1) }
            .sorted { $0.confidence > $1.confidence }
            .prefix(topK)
            .map { $0 }
    }

    /// uint8 [0, 255] → float32 roughly in [-1, 1].
    private static func normalize(_ x: MLXArray) -> MLXArray {
        x.asType(.float32) / 127.5 - 1
    }

    // MARK: Persistence (single .safetensors file; class names live in its metadata)

    func save(to url: URL) throws {
        let weights = Dictionary(uniqueKeysWithValues: model.parameters().flattened())
        let classesJSON = String(decoding: try JSONEncoder().encode(classNames), as: UTF8.self)
        try MLX.save(
            arrays: weights,
            metadata: ["classNames": classesJSON, "imageSize": String(imageSize)],
            url: url
        )
    }

    static func load(from url: URL) throws -> TrafficSignClassifier {
        let (weights, metadata) = try loadArraysAndMetadata(url: url)
        guard let classesJSON = metadata["classNames"],
              let classNames = try? JSONDecoder().decode([String].self, from: Data(classesJSON.utf8)),
              let imageSize = metadata["imageSize"].flatMap(Int.init)
        else { throw ClassifierError.invalidModelFile }

        let classifier = TrafficSignClassifier(classNames: classNames, imageSize: imageSize)
        try classifier.model.update(
            parameters: ModuleParameters.unflattened(weights), verify: [.all])
        eval(classifier.model)
        return classifier
    }
}
