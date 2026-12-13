//
//  SkinRenderer.swift
//  HotSkin
//
//  Turns one photo into the exact image set Wallet reads for a card. The names and
//  pixel sizes come from AirCard-iOS (Models.swift, prepareAllCardSkins): the same
//  11 files, the same two raster sizes, the same three vector variants.
//

import UIKit

enum SkinRenderer {

    /// Width x height of the rendered card face.
    static let size3x = CGSize(width: 1536, height: 969)
    static let size2x = CGSize(width: 1024, height: 646)

    static let rasterBases = ["cardBackgroundCombined", "diffuse", "background", "strip"]
    static let vectorBases = ["cardBackgroundCombined", "background", "strip"]

    /// Every file for one card, keyed by the name it must have inside the .pkpass.
    static func skins(from image: UIImage) -> [String: Data] {
        let source = normalized(image, maxDimension: 2560)
        var out: [String: Data] = [:]

        if let data3x = png(filling: source, size: size3x) {
            for base in rasterBases { out["\(base)@3x.png"] = data3x }
        }
        if let data2x = png(filling: source, size: size2x) {
            for base in rasterBases { out["\(base)@2x.png"] = data2x }
        }
        if let pdf = vector(source) {
            for base in vectorBases { out["\(base).pdf"] = pdf }
        }
        return out
    }

    // MARK: - rendering

    /// Cap the source before any resizing: a 48 MP photo decoded at full size is
    /// several hundred megabytes of backing store and gets the app jetsam-killed.
    private static func normalized(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return image }
        let scale = min(1, maxDimension / longest)
        guard scale < 1 else { return image }
        let target = CGSize(width: max(1, floor(image.size.width * scale)),
                            height: max(1, floor(image.size.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// Aspect-fill: scale so the image covers the target, then let the renderer clip the
    /// overflow. Never stretch — that is what makes a skin look squashed on the card.
    private static func filledRect(for image: UIImage, in size: CGSize) -> CGRect {
        guard image.size.width > 0, image.size.height > 0 else { return .zero }
        let scale = max(size.width / image.size.width, size.height / image.size.height)
        let scaled = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return CGRect(x: (size.width - scaled.width) / 2,
                      y: (size.height - scaled.height) / 2,
                      width: scaled.width,
                      height: scaled.height)
    }

    private static func png(filling image: UIImage, size: CGSize) -> Data? {
        let rect = filledRect(for: image, in: size)
        guard rect != .zero else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: rect)
        }
        return rendered.pngData()
    }

    private static func vector(_ image: UIImage) -> Data? {
        let rect = filledRect(for: image, in: size3x)
        guard rect != .zero else { return nil }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size3x))
        return renderer.pdfData { context in
            context.beginPage()
            image.draw(in: rect)
        }
    }
}
