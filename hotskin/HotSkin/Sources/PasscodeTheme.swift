//
//  PasscodeTheme.swift
//  HotSkin
//
//  A .passthm package: a zip whose members are already the exact files iOS reads,
//  grouped per keypad cache version:
//
//      TelephonyUI-10/en-5-J K L--white.png
//      TelephonyUI-10/_big
//      TelephonyUI-9/en-5-J K L--white.png
//
//  Applying one means copying those members into the matching folders under
//  Library/Caches. The package's own names are kept verbatim, so a theme built for
//  Cowabunga or Nugget lands exactly as its author intended — including languages and
//  weights this app would not have generated itself.
//

import UIKit

struct PasscodeTheme {

    /// "TelephonyUI-10" -> file name -> bytes.
    let folders: [String: [String: Data]]
    /// One file per digit, for the on-screen keypad preview.
    let tiles: [String: Data]
    /// Inferred from the tile shape: square tiles are cut-out circles.
    let mode: PasscodeSkin.Mode
    let name: String

    var fileCount: Int {
        folders.values.reduce(0) { $0 + $1.count }
    }

    // MARK: - parsing

    static func parse(_ data: Data, name: String) -> PasscodeTheme? {
        guard let entries = ZipArchive.read(data), !entries.isEmpty else { return nil }

        var folders: [String: [String: Data]] = [:]
        for entry in entries {
            let parts = entry.name.split(separator: "/").map(String.init)
            guard let file = parts.last, !file.isEmpty else { continue }
            guard file.hasSuffix(".png") || file == "_big" else { continue }
            // Packages normally nest under "TelephonyUI-<n>/"; a flat package gets the
            // current version, which is where the keypad reads from anyway.
            let folder = parts.count > 1 && isTelephonyFolder(parts[parts.count - 2])
                ? parts[parts.count - 2]
                : "TelephonyUI-10"
            var files = folders[folder] ?? [:]
            files[file] = entry.data
            folders[folder] = files
        }
        guard !folders.isEmpty else { return nil }

        // Preview from the newest folder the package ships.
        let folderNames = folders.keys.sorted { $0 > $1 }
        let preferred = folderNames.first(where: { $0 == "TelephonyUI-10" }) ?? folderNames[0]
        let files = folders[preferred] ?? [:]

        var tiles: [String: Data] = [:]
        for (digit, data) in tilesByDigit(in: files) {
            tiles[digit] = data
        }
        guard !tiles.isEmpty else { return nil }

        return PasscodeTheme(folders: folders, tiles: tiles,
                             mode: mode(for: tiles), name: name)
    }

    private static func isTelephonyFolder(_ name: String) -> Bool {
        guard name.hasPrefix("TelephonyUI-") else { return false }
        let suffix = name.dropFirst("TelephonyUI-".count)
        return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
    }

    /// Pick one tile per digit, preferring the plain "-<digit>---white.png" variant, which
    /// is the one with no letter row under the number.
    private static func tilesByDigit(in files: [String: Data]) -> [String: Data] {
        var best: [String: (rank: Int, data: Data)] = [:]
        for (name, data) in files {
            guard name.hasSuffix(".png"), let digit = digit(in: name) else { continue }
            // rank: the tile with no letter row beats one with a subtext, because the
            // preview draws the art and the keypad adds the letters itself.
            var rank = 2
            if name.contains("---white") { rank = 0 }
            else if name.contains("--white") { rank = 1 }
            if best[digit] == nil || rank < best[digit]!.rank {
                best[digit] = (rank, data)
            }
        }
        return best.mapValues(\.data)
    }

    /// "en-5-J K L--white.png" -> "5";  "ru-0-+--white-bold.png" -> "0".
    private static func digit(in name: String) -> String? {
        let characters = Array(name)
        var index = 1
        while index < characters.count - 1 {
            if characters[index].isNumber, characters[index - 1] == "-" {
                return String(characters[index])
            }
            index += 1
        }
        return nil
    }

    private static func mode(for tiles: [String: Data]) -> PasscodeSkin.Mode {
        if let data = tiles["5"], let image = UIImage(data: data),
           abs(image.size.width - image.size.height) < 1 {
            return .circles
        }
        return .seamless
    }
}
