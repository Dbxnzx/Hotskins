//
//  PasscodeSkin.swift
//  HotSkin
//
//  The lock screen keypad. iOS reads one PNG per digit out of
//  /private/var/mobile/Library/Caches/TelephonyUI-<version>/ and names them by language,
//  digit, subtext and weight: "en-5-J K L--white.png", "ru-5-М Н О П--white.png",
//  "en-0-+--white-bold.png", … One photo is sliced into the ten tiles, then every name
//  variant iOS might ask for is emitted from the same bytes.
//
//  Geometry and naming follow AirCard-iOS (Models.swift, slicePoster / KeypadLocales).
//

import UIKit

enum PasscodeSkin {

    enum Mode: String, CaseIterable, Identifiable {
        case seamless
        case circles

        var id: String { rawValue }

        var title: String {
            switch self {
            case .seamless: return "Бесшовно"
            case .circles: return "Круги"
            }
        }

        var detail: String {
            switch self {
            case .seamless: return "Фото продолжается из кнопки в кнопку"
            case .circles: return "В каждой кнопке своя круглая вырезка"
            }
        }
    }

    /// Keypad order: the tiles are named by digit, laid out in this grid.
    static let digits = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    /// The whole keypad, in points at @3x.
    static let gridSize = CGSize(width: 915, height: 1148)
    private static let colWidth: CGFloat = 305
    private static let rowHeight: CGFloat = 287
    private static let circleDiameter: CGFloat = 225

    private static let positions: [String: (row: Int, col: Int)] = [
        "1": (0, 0), "2": (0, 1), "3": (0, 2),
        "4": (1, 0), "5": (1, 1), "6": (1, 2),
        "7": (2, 0), "8": (2, 1), "9": (2, 2),
        "0": (3, 0),
    ]

    private static let latinSubtexts: [String: String] = [
        "0": "+", "1": "", "2": "A B C", "3": "D E F", "4": "G H I", "5": "J K L",
        "6": "M N O", "7": "P Q R S", "8": "T U V", "9": "W X Y Z",
    ]

    private static let cyrillicRU: [String: String] = [
        "2": "А Б В Г", "3": "Д Е Ж З", "4": "И Й К Л", "5": "М Н О П",
        "6": "Р С Т У", "7": "Ф Х Ц Ч", "8": "Ш Щ Ъ Ы", "9": "Ь Э Ю Я",
    ]

    private static let cyrillicUK: [String: String] = [
        "2": "А Б В Г", "3": "Д Е Ж З", "4": "І Ї Й К", "5": "Л М Н О",
        "6": "П Р С Т", "7": "У Ф Х Ц", "8": "Ч Ш Щ Ь", "9": "Ю Я",
    ]

    // MARK: - tiles

    /// One PNG per digit, already sliced to the right size for the chosen mode.
    static func tiles(from image: UIImage, mode: Mode) -> [String: Data] {
        let canvas = filled(image, into: gridSize)
        var out: [String: Data] = [:]
        for digit in digits {
            guard let rect = cellRect(for: digit) else { continue }
            let tile: UIImage?
            switch mode {
            case .seamless:
                tile = crop(canvas, rect: rect)
            case .circles:
                tile = circle(from: canvas, cell: rect)
            }
            if let data = tile?.pngData() { out[digit] = data }
        }
        return out
    }

    /// Every file name iOS may look for, all pointing at the same ten tiles.
    static func files(from tiles: [String: Data], languages: [String], bold: Bool) -> [String: Data] {
        let names = ["", "-bold"] as [String]
        let weights = bold ? names : [""]
        var out: [String: Data] = [:]

        for lang in languages {
            for weight in weights {
                for (digit, data) in tiles {
                    if digit == "0" {
                        out["\(lang)-0---white\(weight).png"] = data
                        out["\(lang)-0-+--white\(weight).png"] = data
                        continue
                    }
                    if digit == "1" {
                        out["\(lang)-1---white\(weight).png"] = data
                        continue
                    }
                    out["\(lang)-\(digit)---white\(weight).png"] = data
                    if let sub = latinSubtexts[digit], !sub.isEmpty {
                        out["\(lang)-\(digit)-\(sub)--white\(weight).png"] = data
                        let compact = sub.replacingOccurrences(of: " ", with: "")
                        if compact != sub {
                            out["\(lang)-\(digit)-\(compact)--white\(weight).png"] = data
                        }
                    }
                    if lang == "ru", let sub = cyrillicRU[digit] {
                        out["\(lang)-\(digit)-\(sub)--white\(weight).png"] = data
                    }
                    if lang == "uk", let sub = cyrillicUK[digit] {
                        out["\(lang)-\(digit)-\(sub)--white\(weight).png"] = data
                    }
                }
            }
        }
        return out
    }

    /// The languages worth writing: the system one plus the two fallbacks iOS uses when
    /// a subtext has no localised tile.
    static func defaultLanguages() -> [String] {
        let system = Locale.current.language.languageCode?.identifier ?? "en"
        var seen: [String] = []
        for code in [system, "en", "other"] where !seen.contains(code) {
            seen.append(code)
        }
        return seen
    }

    // MARK: - preview

    /// A third-scale render of the finished keypad, so the choice is visible before writing.
    static func preview(tiles: [String: Data], mode: Mode) -> UIImage? {
        // Assemble at full size first and scale the finished keypad once: drawing each
        // tile straight into the small canvas leaves a hairline seam at every boundary.
        let full = UIGraphicsImageRendererFormat()
        full.scale = 1
        full.opaque = true
        let atFullSize = UIGraphicsImageRenderer(size: gridSize, format: full).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: gridSize))
            for digit in digits {
                guard let data = tiles[digit], let tile = UIImage(data: data),
                      let cell = cellRect(for: digit) else { continue }
                if mode == .circles {
                    let inset = (cell.width - circleDiameter) / 2
                    tile.draw(in: cell.insetBy(dx: inset, dy: inset))
                } else {
                    tile.draw(in: cell)
                }
            }
        }
        let size = CGSize(width: gridSize.width / 3, height: gridSize.height / 3)
        let small = UIGraphicsImageRendererFormat()
        small.scale = 1
        small.opaque = true
        return UIGraphicsImageRenderer(size: size, format: small).image { _ in
            atFullSize.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    // MARK: - geometry

    private static func cellRect(for digit: String) -> CGRect? {
        guard let pos = positions[digit] else { return nil }
        let width = digit == "0" ? colWidth * 3 : colWidth
        return CGRect(x: CGFloat(pos.col) * colWidth,
                      y: CGFloat(pos.row) * rowHeight,
                      width: width,
                      height: rowHeight)
    }

    private static func filled(_ image: UIImage, into size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            guard image.size.width > 0, image.size.height > 0 else { return }
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: (size.width - drawSize.width) / 2,
                                  y: (size.height - drawSize.height) / 2,
                                  width: drawSize.width,
                                  height: drawSize.height))
        }
    }

    private static func crop(_ image: UIImage, rect: CGRect) -> UIImage? {
        guard let cg = image.cgImage?.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }

    private static func circle(from image: UIImage, cell: CGRect) -> UIImage? {
        let side = CGSize(width: circleDiameter, height: circleDiameter)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: side, format: format)
        return renderer.image { context in
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: side)).addClip()
            // Align the cell's centre with the tile's centre.
            let offsetX = (cell.width - circleDiameter) / 2
            let offsetY = (cell.height - circleDiameter) / 2
            image.draw(at: CGPoint(x: -(cell.minX + offsetX), y: -(cell.minY + offsetY)))
        }
    }
}
