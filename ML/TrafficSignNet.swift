import MLX
import MLXNN

/// Small VGG-style CNN for traffic sign classification.
///
/// Input: `[batch, imageSize, imageSize, 3]` (NHWC, normalized floats).
/// Output: `[batch, numClasses]` logits.
/// `imageSize` must be divisible by 8 (three 2×2 max-pools).
nonisolated final class TrafficSignNet: Module, UnaryLayer {
    @ModuleInfo var conv1a: Conv2d
    @ModuleInfo var conv1b: Conv2d
    @ModuleInfo var conv2a: Conv2d
    @ModuleInfo var conv2b: Conv2d
    @ModuleInfo var conv3a: Conv2d
    @ModuleInfo var conv3b: Conv2d
    @ModuleInfo var fc1: Linear
    @ModuleInfo var fc2: Linear

    let pool = MaxPool2d(kernelSize: 2, stride: 2)
    let dropout = Dropout(p: 0.5)

    init(numClasses: Int, imageSize: Int) {
        precondition(imageSize % 8 == 0, "imageSize must be divisible by 8")
        conv1a = Conv2d(inputChannels: 3, outputChannels: 32, kernelSize: 3, padding: 1)
        conv1b = Conv2d(inputChannels: 32, outputChannels: 32, kernelSize: 3, padding: 1)
        conv2a = Conv2d(inputChannels: 32, outputChannels: 64, kernelSize: 3, padding: 1)
        conv2b = Conv2d(inputChannels: 64, outputChannels: 64, kernelSize: 3, padding: 1)
        conv3a = Conv2d(inputChannels: 64, outputChannels: 128, kernelSize: 3, padding: 1)
        conv3b = Conv2d(inputChannels: 128, outputChannels: 128, kernelSize: 3, padding: 1)
        let featureSide = imageSize / 8
        fc1 = Linear(128 * featureSide * featureSide, 256)
        fc2 = Linear(256, numClasses)
        super.init()
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        var x = x
        x = pool(relu(conv1b(relu(conv1a(x)))))
        x = pool(relu(conv2b(relu(conv2a(x)))))
        x = pool(relu(conv3b(relu(conv3a(x)))))
        x = x.flattened(start: 1)
        x = dropout(relu(fc1(x)))
        return fc2(x)
    }
}
