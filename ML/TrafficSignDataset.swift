import Foundation

/// All images of a dataset, decoded and resized, ready to be turned into MLX arrays.
nonisolated struct LabeledImages: Sendable {
    let classNames: [String]
    /// Number of images per class, same order as `classNames`.
    let classCounts: [Int]
    let imageSize: Int
    /// `count * imageSize * imageSize * 3` RGB bytes.
    let pixels: [UInt8]
    /// Class index per image.
    let labels: [Int32]
    /// Files with an image extension that could not be decoded.
    let skippedFiles: Int

    var count: Int { labels.count }

    /// A copy holding only the images of the classes named in `kept`. Class order is
    /// preserved and labels are renumbered to index into the new `classNames`.
    func keeping(classes kept: Set<String>) -> LabeledImages {
        guard !kept.isSuperset(of: classNames) else { return self }

        // Old class index → new class index, or -1 when the class is dropped.
        var newIndex = [Int32](repeating: -1, count: classNames.count)
        var next: Int32 = 0
        for (index, name) in classNames.enumerated() where kept.contains(name) {
            newIndex[index] = next
            next += 1
        }

        let bytesPerImage = imageSize * imageSize * 3
        let keptCount = zip(classNames, classCounts).reduce(0) { $0 + (kept.contains($1.0) ? $1.1 : 0) }
        var newPixels = [UInt8]()
        newPixels.reserveCapacity(keptCount * bytesPerImage)
        var newLabels = [Int32]()
        newLabels.reserveCapacity(keptCount)

        for (image, label) in labels.enumerated() {
            let mapped = newIndex[Int(label)]
            guard mapped >= 0 else { continue }
            let start = image * bytesPerImage
            newPixels.append(contentsOf: pixels[start ..< start + bytesPerImage])
            newLabels.append(mapped)
        }

        let keptClasses = classNames.indices.filter { newIndex[$0] >= 0 }
        return LabeledImages(
            classNames: keptClasses.map { classNames[$0] },
            classCounts: keptClasses.map { classCounts[$0] },
            imageSize: imageSize,
            pixels: newPixels,
            labels: newLabels,
            skippedFiles: skippedFiles
        )
    }
}

nonisolated enum DatasetError: LocalizedError {
    case noClassFolders(URL)
    case noImages(URL)

    var errorDescription: String? {
        switch self {
        case .noClassFolders(let url):
            "“\(url.lastPathComponent)” has no subfolders. Put each traffic sign class in its own folder."
        case .noImages(let url):
            "No readable images were found in “\(url.lastPathComponent)”."
        }
    }
}

/// Loads a folder-per-class dataset:
///
///     TrafficSigns/
///       stop/            img001.png, img002.jpg, img003.bmp, …
///       yield/           …
///       speed_limit_50/  …
///
/// Each direct subfolder is one class (its name is the label); images may sit in nested
/// folders below it. Non-image files (CSV annotations etc.) are ignored.
nonisolated enum TrafficSignDataset {
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "ppm", "bmp", "gif", "heic", "heif", "tif", "tiff", "webp",
    ]

    static func classFolders(in root: URL) throws -> [URL] {
        try FileManager.default
            .contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func imageFiles(in folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return [] }
        return enumerator
            .compactMap { $0 as? URL }
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.path < $1.path }
    }

    /// - Parameter progress: called with (processed, total) while decoding.
    static func load(
        from root: URL,
        imageSize: Int,
        progress: (Int, Int) -> Void = { _, _ in }
    ) throws -> LabeledImages {
        let folders = try classFolders(in: root)
        guard !folders.isEmpty else { throw DatasetError.noClassFolders(root) }

        let filesPerClass = folders.map(imageFiles(in:))
        let total = filesPerClass.reduce(0) { $0 + $1.count }

        var pixels = [UInt8]()
        pixels.reserveCapacity(total * imageSize * imageSize * 3)
        var labels = [Int32]()
        labels.reserveCapacity(total)
        var counts = [Int](repeating: 0, count: folders.count)
        var skipped = 0
        var processed = 0

        for (classIndex, files) in filesPerClass.enumerated() {
            for file in files {
                try Task.checkCancellation()
                autoreleasepool {
                    if let image = ImageLoader.cgImage(at: file),
                       let rgb = ImageLoader.rgbPixels(of: image, size: imageSize) {
                        pixels.append(contentsOf: rgb)
                        labels.append(Int32(classIndex))
                        counts[classIndex] += 1
                    } else {
                        skipped += 1
                    }
                }
                processed += 1
                if processed % 250 == 0 || processed == total { progress(processed, total) }
            }
        }

        guard !labels.isEmpty else { throw DatasetError.noImages(root) }

        return LabeledImages(
            classNames: folders.map(\.lastPathComponent),
            classCounts: counts,
            imageSize: imageSize,
            pixels: pixels,
            labels: labels,
            skippedFiles: skipped
        )
    }
}
