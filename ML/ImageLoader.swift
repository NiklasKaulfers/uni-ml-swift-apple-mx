import CoreGraphics
import Foundation
import ImageIO

/// Decodes images with ImageIO and turns them into fixed-size RGB pixel buffers.
nonisolated enum ImageLoader {
    static func cgImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        if (CGImageSourceGetType(source) as String?) == "com.microsoft.bmp" {
            return ignoringUnusedAlpha(image)
        }
        return image
    }

    /// Many tools write 32-bit BMPs whose alpha bytes are all 0 even though the header
    /// declares an alpha mask. ImageIO honours that mask, so the image decodes as fully
    /// transparent (and would end up pure white). If no pixel is visible, reinterpret the
    /// same bytes with the alpha channel ignored.
    static func ignoringUnusedAlpha(_ image: CGImage) -> CGImage {
        let opaqueInfo: CGImageAlphaInfo
        switch image.alphaInfo {
        case .last: opaqueInfo = .noneSkipLast
        case .first: opaqueInfo = .noneSkipFirst
        default: return image  // no alpha, or premultiplied (colour already lost)
        }
        guard isFullyTransparent(image) else { return image }

        let otherFlags = image.bitmapInfo.rawValue & ~CGBitmapInfo.alphaInfoMask.rawValue
        return CGImage(
            width: image.width,
            height: image.height,
            bitsPerComponent: image.bitsPerComponent,
            bitsPerPixel: image.bitsPerPixel,
            bytesPerRow: image.bytesPerRow,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: otherFlags | opaqueInfo.rawValue),
            provider: image.dataProvider!,
            decode: nil,
            shouldInterpolate: image.shouldInterpolate,
            intent: image.renderingIntent
        ) ?? image
    }

    private static func isFullyTransparent(_ image: CGImage) -> Bool {
        let width = image.width, height = image.height
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn && !alpha.contains { $0 != 0 }
    }

    /// Resizes `image` to `size`×`size` and returns its pixels as interleaved RGB bytes
    /// (`size * size * 3` values, row-major, HWC — the layout MLX convolutions expect).
    /// Transparent areas are composited onto white so cut-out PNGs and photos look alike.
    static func rgbPixels(of image: CGImage, size: Int) -> [UInt8]? {
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(rect)
            context.interpolationQuality = .high
            context.draw(image, in: rect)
            return true
        }
        guard drawn else { return nil }

        var rgb = [UInt8]()
        rgb.reserveCapacity(size * size * 3)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            rgb.append(rgba[i])
            rgb.append(rgba[i + 1])
            rgb.append(rgba[i + 2])
        }
        return rgb
    }
}
