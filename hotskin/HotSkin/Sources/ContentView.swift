//
//  ContentView.swift
//  HotSkin
//
//  Two panes under one roof: Wallet card artwork, and the lock screen keypad. Both are
//  "give it a photo and it writes the files"; the only difference is which cache the
//  result lands in.
//

import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - model

final class AppModel: ObservableObject {

    /// The card whose skin is open in the preview sheet.
    struct CardSelection: Identifiable {
        let card: HDWalletCard
        var id: String { card.identifier }
    }

    @Published var cards: [HDWalletCard] = []
    @Published var log: [String] = []
    @Published var busy = false
    @Published var status = "проверяю доступ"
    @Published var error: String?
    @Published var hasCarrier = false
    @Published var showingLog = false
    @Published var pickingCarrier = false

    // photo picking
    @Published var showingPhotoPicker = false
    @Published var editingCard: CardSelection?

    // passcode pane
    @Published var passcodeMode: PasscodeSkin.Mode = .seamless
    @Published var passcodePreview: UIImage?
    @Published var hasPasscodeTheme = false
    @Published var pickingTheme = false
    @Published var importedTheme: String?
    @Published var showingDone = false
    @Published var doneText = ""
    @Published var posterLines: [String] = []
    @Published var posterChecked = false
    @Published var pickingTendies = false
    @Published var tendiesLines: [String] = []

    private var keypadCacheProbed = false
    private var passcodeSource: UIImage?
    private var tiles: [String: Data] = [:]
    /// Set when the current preview came from a .passthm package rather than a photo.
    private var themeFolders: [String: [String: Data]]?
    private let queue = DispatchQueue(label: "hotskin.work", qos: .userInitiated)

    init() {
        HDWallet.shared().setLogHandler { [weak self] line in
            DispatchQueue.main.async { self?.append(line) }
        }
        hasCarrier = HDWallet.shared().hasCarrier()
        _ = HDWallet.shared().restoreCarrier()
        hasCarrier = HDWallet.shared().hasCarrier()
        status = hasCarrier ? "готово" : "нужна папка-носитель"
#if DEBUG
        if ProcessInfo.processInfo.environment["HOTSKIN_DEMO"] == "1" {
            loadPasscodeSource(AppModel.demoImage())
        }
        if let sample = ProcessInfo.processInfo.environment["HOTSKIN_TENDIES"], !sample.isEmpty,
           let url = Bundle.main.url(forResource: "demo", withExtension: "tendies") {
            inspectTendies(url: url)
        }
        if let package = ProcessInfo.processInfo.environment["HOTSKIN_PASSTHM"], !package.isEmpty {
            // "bundle" reads a package shipped inside the app, which is how the import path
            // is exercised in the simulator without a real Files picker.
            let url = package == "bundle"
                ? Bundle.main.url(forResource: "demo", withExtension: "passthm")
                : URL(fileURLWithPath: package)
            if let url { importTheme(url: url) }
        }
#endif
    }

#if DEBUG
    /// A stand-in photo so the keypad pane can be rendered and screenshotted without the
    /// photo picker. Debug builds only.
    static func demoImage() -> UIImage {
        let size = CGSize(width: 1200, height: 1500)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            let colors = [UIColor(red: 0.10, green: 0.12, blue: 0.30, alpha: 1).cgColor,
                          UIColor(red: 0.85, green: 0.35, blue: 0.45, alpha: 1).cgColor,
                          UIColor(red: 0.98, green: 0.75, blue: 0.30, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: colors as CFArray, locations: [0, 0.55, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero,
                                                 end: CGPoint(x: size.width, y: size.height),
                                                 options: [])
            UIColor.white.withAlphaComponent(0.9).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: size.width * 0.55, y: size.height * 0.15,
                                                     width: 420, height: 420))
        }
    }
#endif

    func append(_ line: String) {
        log.append(line)
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    // MARK: plumbing

    private func work(_ body: @escaping () throws -> String) {
        busy = true
        error = nil
        queue.async { [weak self] in
            do {
                let note = try body()
                let state = HDWallet.shared().stateText
                DispatchQueue.main.async {
                    guard let self else { return }
                    if !note.isEmpty { self.append(note) }
                    self.status = state
                    self.busy = false
                }
            } catch {
                let state = HDWallet.shared().stateText
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.status = state
                    self.error = error.localizedDescription
                    self.append("❌ \(error.localizedDescription)")
                    self.busy = false
                }
            }
        }
    }

    // MARK: access

    func chooseCarrier() { pickingCarrier = true }

    func installCarrier(url: URL) {
        busy = true
        error = nil
        queue.async { [weak self] in
            do {
                try HDWallet.shared().installCarrier(from: url)
                let found = try HDWallet.shared().cards()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.hasCarrier = true
                    self.cards = found
                    self.status = HDWallet.shared().stateText
                    self.append("✅ носитель принят, карт найдено: \(found.count)")
                    self.busy = false
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.error = error.localizedDescription
                    self.append("❌ \(error.localizedDescription)")
                    self.busy = false
                }
            }
        }
    }

    func refreshCards() {
        busy = true
        error = nil
        queue.async { [weak self] in
            do {
                let found = try HDWallet.shared().cards()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.cards = found
                    self.status = HDWallet.shared().stateText
                    self.append("✅ карт найдено: \(found.count)")
                    self.busy = false
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.error = error.localizedDescription
                    self.append("❌ \(error.localizedDescription)")
                    self.busy = false
                }
            }
        }
    }

    /// Which keypad cache folders the device has right now. Empty means iOS has not drawn
    /// the keypad since the last boot, and the theme will have to create one.
    func probeKeypadCache() {
        guard !keypadCacheProbed else { return }
        keypadCacheProbed = true
        queue.async { [weak self] in
            let telephony = HDWallet.shared().telephonyDirectories()
            let note: String
            if !telephony.isEmpty {
                note = "кэш клавиатуры: \(telephony.joined(separator: ", "))"
            } else {
                let all = HDWallet.shared().cacheDirectoryNames()
                let interesting = all.filter {
                    let lower = $0.lowercased()
                    return lower.contains("telephony") || lower.contains("keypad")
                        || lower.contains("passcode") || lower.contains("springboard")
                }
                note = interesting.isEmpty
                    ? "кэш клавиатуры не найден: среди \(all.count) каталогов Caches нет ни TelephonyUI, ни Keypad"
                    : "TelephonyUI нет, но есть: \(interesting.joined(separator: ", "))"
            }
            DispatchQueue.main.async { self?.append(note) }
        }
    }

    // MARK: photo picking

    /// Opens the preview; nothing is written until the sheet calls applyCardSkins.
    func editSkin(of card: HDWalletCard) {
        editingCard = CardSelection(card: card)
    }

    func requestPasscodePhoto() {
        showingPhotoPicker = true
    }

    // MARK: card skins

    func applyCardSkins(_ image: UIImage, to card: HDWalletCard) {
        busy = true
        error = nil
        queue.async { [weak self] in
            do {
                let skins = SkinRenderer.skins(from: image)
                guard !skins.isEmpty else {
                    throw NSError(domain: "HotSkin", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "не удалось собрать файлы скина"
                    ])
                }
                try HDWallet.shared().applySkins(skins, toCard: card.identifier, invalidateCache: true)
                let found = try HDWallet.shared().cards()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.cards = found
                    self.status = HDWallet.shared().stateText
                    self.append("✅ \(skins.count) файлов → \(card.identifier.prefix(10))…")
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.busy = false
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.error = error.localizedDescription
                    self.append("❌ \(error.localizedDescription)")
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    self.busy = false
                }
            }
        }
    }

    // MARK: PosterBoard (Tendies)

    /// Whether the wallpaper store of another app's container can be reached at all. The
    /// descriptors live under com.apple.PosterBoard, so this is the step that decides if
    /// .tendies injection is possible on this device.
    func probePosterBoard() {
        busy = true
        error = nil
        queue.async { [weak self] in
            var probeError: NSError?
            let info = HDWallet.shared().probePosterBoard(&probeError) as? [String: Any] ?? [:]
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.posterChecked = true
                var lines: [String] = []
                if let probeError {
                    lines.append("❌ \(probeError.localizedDescription)")
                }
                if let route = info["route"] as? String {
                    lines.append("маршрут: \(route == "photos" ? "PhotosFileProvider" : "inode walk")")
                }
                if let count = info["containers"] as? Int {
                    lines.append("контейнеров видно: \(count)")
                }
                if let found = info["found"] as? Bool, found {
                    lines.append("✅ контейнер PosterBoard: \(info["container"] as? String ?? "?")")
                    let versions = info["versions"] as? [String] ?? []
                    lines.append("версии хранилища: \(versions.isEmpty ? "нет" : versions.joined(separator: ", "))")
                    let extensions = info["extensions"] as? [String] ?? []
                    if !extensions.isEmpty {
                        lines.append("расширения: \(extensions.prefix(8).joined(separator: ", "))")
                    }
                    lines.append("дальше — инъекция дескрипторов .tendies в эту версию")
                } else if let detail = info["detail"] as? String {
                    lines.append("❌ \(detail)")
                }
                self.posterLines = lines
                self.append(lines.joined(separator: "\n"))
            }
        }
    }

    /// Read a .tendies package without touching the device: it is a zip holding a
    /// PosterBoard container tree, so listing it tells us what the injection would have to
    /// write, and whether the package is even in the shape AirCard expects.
    func inspectTendies(url: URL) {
        busy = true
        error = nil
        queue.async { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            let data = try? Data(contentsOf: url)
            if scoped { url.stopAccessingSecurityScopedResource() }

            var lines: [String] = []
            if let data {
                lines.append("файл: \(url.lastPathComponent), \(data.count / 1024) КБ")
                if let entries = ZipArchive.read(data) {
                    let images = entries.filter {
                        ["heic", "png", "jpg", "jpeg"].contains(($0.name as NSString).pathExtension.lowercased())
                    }
                    let total = entries.reduce(0) { $0 + $1.data.count }
                    lines.append("записей: \(entries.count), картинок: \(images.count), распаковано: \(total / 1024) КБ")

                    let hasContainer = entries.contains { $0.name.lowercased().contains("container/") }
                    lines.append("дерево Container: \(hasContainer ? "есть" : "нет")")
                    let hasSQLite = entries.contains {
                        $0.name.lowercased().contains("pbfposterextensiondatastoresqlitedatabase")
                    }
                    if hasSQLite { lines.append("⚠️ внутри sqlite базы PosterBoard") }

                    let kinds = images.map { ($0.name as NSString).pathExtension.lowercased() }
                    let counts = Dictionary(kinds.map { ($0, 1) }, uniquingKeysWith: +)
                    lines.append("форматы: " + counts.sorted { $0.key < $1.key }
                        .map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))

                    let top = Set(entries.compactMap { $0.name.split(separator: "/").first.map(String.init) })
                    lines.append("верхний уровень: " + top.sorted().prefix(6).joined(separator: ", "))
                } else {
                    lines.append("❌ это не zip: пакет не читается")
                }
            } else {
                lines.append("❌ не удалось прочитать файл")
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.tendiesLines = lines
                self.busy = false
                self.append(lines.joined(separator: "\n"))
            }
        }
    }

    // MARK: passcode theme

    func loadPasscodeSource(_ image: UIImage) {
        busy = true
        error = nil
        let mode = passcodeMode
        queue.async { [weak self] in
            guard let self else { return }
            let tiles = PasscodeSkin.tiles(from: image, mode: mode)
            let preview = PasscodeSkin.preview(tiles: tiles, mode: mode)
            DispatchQueue.main.async {
                self.passcodeSource = image
                self.themeFolders = nil
                self.importedTheme = nil
                self.tiles = tiles
                self.passcodePreview = preview
                self.hasPasscodeTheme = !tiles.isEmpty
                self.busy = false
                self.append("клавиатура: \(tiles.count) тайлов готово")
            }
        }
    }

    /// A .passthm package already holds the exact files iOS wants, so it is applied as-is:
    /// the preview is rebuilt from its own tiles, and its names are kept on write.
    func importTheme(url: URL) {
        busy = true
        error = nil
        queue.async { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            let data = try? Data(contentsOf: url)
            if scoped { url.stopAccessingSecurityScopedResource() }

            guard let data else {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    self.failImport("не удалось прочитать файл пакета")
                }
                return
            }
            guard let theme = PasscodeTheme.parse(data, name: url.lastPathComponent) else {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.busy = false
                    self.failImport("это не .passthm: внутри нет файлов TelephonyUI")
                }
                return
            }
            let preview = PasscodeSkin.preview(tiles: theme.tiles, mode: theme.mode)
            DispatchQueue.main.async {
                guard let self else { return }
                self.themeFolders = theme.folders
                self.importedTheme = theme.name
                self.passcodeSource = nil
                self.tiles = theme.tiles
                self.passcodeMode = theme.mode
                self.passcodePreview = preview
                self.hasPasscodeTheme = true
                self.busy = false
                self.append("пакет: \(theme.folders.keys.sorted().joined(separator: ", ")) · \(theme.fileCount) файлов")
            }
        }
    }

    private func failImport(_ message: String) {
        error = message
        append("❌ \(message)")
    }

    func setPasscodeMode(_ mode: PasscodeSkin.Mode) {
        guard mode != passcodeMode else { return }
        passcodeMode = mode
        guard let source = passcodeSource else { return }
        busy = true
        queue.async { [weak self] in
            let tiles = PasscodeSkin.tiles(from: source, mode: mode)
            let preview = PasscodeSkin.preview(tiles: tiles, mode: mode)
            DispatchQueue.main.async {
                guard let self else { return }
                self.tiles = tiles
                self.passcodePreview = preview
                self.busy = false
            }
        }
    }

    func applyPasscode() {
        guard !tiles.isEmpty else { return }
        busy = true
        error = nil
        let tiles = self.tiles
        let package = themeFolders
        queue.async { [weak self] in
            do {
                if let package {
                    var themeError: NSError?
                    let written = HDWallet.shared().applyPasscodeThemes(package, error: &themeError)
                    guard !written.isEmpty else {
                        throw themeError ?? NSError(domain: "HotSkin", code: 4, userInfo: [
                            NSLocalizedDescriptionKey: "пакет не записался"
                        ])
                    }
                    let total = package.values.reduce(0) { $0 + $1.count }
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.status = HDWallet.shared().stateText
                        self.append("✅ пакет: \(total) файлов → \(written.joined(separator: ", "))")
                        self.doneText = "Записано \(total) файлов в \(written.joined(separator: ", ")).\n\nПолностью перезагрузи iPhone — блокировка и разблокировка кэш клавиатуры не перечитывают."
                        self.showingDone = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        self.busy = false
                    }
                    return
                }

                let folders = HDWallet.shared().telephonyDirectories()
                let note = folders.isEmpty
                    ? "каталога кэша нет — создаю TelephonyUI-10"
                    : "пишу в \(folders.joined(separator: ", "))"
                DispatchQueue.main.async { self?.append(note) }
                let files = PasscodeSkin.files(from: tiles,
                                               languages: PasscodeSkin.defaultLanguages(),
                                               bold: true)
                var themeError: NSError?
                let folder = HDWallet.shared().applyPasscodeTheme(files, error: &themeError)
                guard !folder.isEmpty else {
                    throw themeError ?? NSError(domain: "HotSkin", code: 3, userInfo: [
                        NSLocalizedDescriptionKey: "не удалось записать тему клавиатуры"
                    ])
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.status = HDWallet.shared().stateText
                    self.append("✅ \(files.count) файлов → \(folder)")
                    self.doneText = "Записано \(files.count) файлов в \(folder).\n\nПолностью перезагрузи iPhone — блокировка и разблокировка кэш клавиатуры не перечитывают."
                    self.showingDone = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.busy = false
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.error = error.localizedDescription
                    self.append("❌ \(error.localizedDescription)")
                    self.busy = false
                }
            }
        }
    }
}

// MARK: - root

struct ContentView: View {
    @StateObject private var model = AppModel()
    @State private var picked: PhotosPickerItem?

    /// The PosterBoard pane: the probe that decides whether .tendies wallpapers are
    /// reachable on this device. Off — the container access is the blocker, see README.
    private let posterEnabled = false

    /// The keypad theme pane is compiled in but off: on iOS 27 the writes land (verified in
    /// TelephonyUI-10/9, names matching the system tiles) and SpringBoard still renders its
    /// own keypad, so the cache it reads is not the one we can write. Flip this to true to
    /// bring the pane back for testing on an older iOS, where the cache is authoritative.
    private let keypadEnabled = false

    @State private var tab: Int = {
#if DEBUG
        if let raw = ProcessInfo.processInfo.environment["HOTSKIN_TAB"] {
            if raw == "passcode" { return 2 }
            if let index = Int(raw) { return index }
        }
        return 0
#else
        0
#endif
    }()

    var body: some View {
        root
            .tint(Palette.accent)
            .fontDesign(.rounded)
            .preferredColorScheme(.dark)
            .fileImporter(isPresented: $model.pickingCarrier,
                          allowedContentTypes: [.folder],
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    model.installCarrier(url: url)
                }
            }
            .fileImporter(isPresented: $model.pickingTendies,
                          allowedContentTypes: [UTType(importedAs: "com.example.hotskin.tendies")],
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    model.inspectTendies(url: url)
                }
            }
            .fileImporter(isPresented: $model.pickingTheme,
                          allowedContentTypes: [UTType(importedAs: "com.example.hotskin.passthm")],
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    model.importTheme(url: url)
                }
            }
            .photosPicker(isPresented: $model.showingPhotoPicker,
                          selection: $picked,
                          matching: .images)
            .onChange(of: picked) { _, item in
                guard let item else { return }
                picked = nil
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        model.loadPasscodeSource(image)
                    }
                }
            }
            .alert("Тема записана", isPresented: $model.showingDone) {
                Button("Понятно", role: .cancel) {}
            } message: {
                Text(model.doneText)
            }
            .onOpenURL { url in
                // "Open in Skins" / Share sheet with a .passthm.
                if url.pathExtension.lowercased() == "passthm" { model.importTheme(url: url) }
            }
            .sheet(isPresented: $model.showingLog) {
                LogSheet(model: model)
            }
    }

    @ViewBuilder
    private var root: some View {
        if keypadEnabled || posterEnabled {
            TabView(selection: $tab) {
                CardsPane(model: model)
                    .tabItem { Label("Карты", systemImage: "creditcard.fill") }
                    .tag(0)
                if posterEnabled {
                    PosterPane(model: model)
                        .tabItem { Label("Обои", systemImage: "photo.on.rectangle.angled") }
                        .tag(1)
                }
                if keypadEnabled {
                    PasscodePane(model: model)
                        .tabItem { Label("Пароль", systemImage: "circle.grid.3x3.fill") }
                        .tag(2)
                }
            }
        } else {
            CardsPane(model: model)
        }
    }
}

// MARK: - design system

enum Palette {
    static let accent = Color(red: 1.00, green: 0.36, blue: 0.62)
    static let accentDeep = Color(red: 0.49, green: 0.32, blue: 1.00)
    static let warm = Color(red: 1.00, green: 0.62, blue: 0.25)

    static let brand = LinearGradient(colors: [accentDeep, accent, warm],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
}

private enum Motion {
    /// Touch feedback: quick, with a little bounce.
    static let press = Animation.spring(response: 0.28, dampingFraction: 0.65)
    /// Layout and content changes.
    static let smooth = Animation.spring(response: 0.45, dampingFraction: 0.82)
}

@MainActor
private enum Haptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

private struct GlassCard: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.08)))
    }
}

private extension View {
    func glassCard(radius: CGFloat = 22) -> some View {
        modifier(GlassCard(radius: radius))
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            Color(red: 0.05, green: 0.03, blue: 0.10)
            glow(Palette.accentDeep, at: .topLeading, radius: 460)
            glow(Palette.accent, at: .trailing, radius: 340)
            glow(Palette.warm, at: .bottomLeading, radius: 380)
        }
        .ignoresSafeArea()
    }

    private func glow(_ color: Color, at point: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(colors: [color.opacity(0.42), .clear],
                       center: point, startRadius: 0, endRadius: radius)
    }
}

/// The scrolling column every pane shares: backdrop, status on top, content below.
private struct PaneScroll<Content: View>: View {
    @ObservedObject var model: AppModel
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                StatusBar(model: model)
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background { Backdrop() }
    }
}

struct StatusBar: View {
    @ObservedObject var model: AppModel

    private var tone: Color { model.hasCarrier ? Palette.accent : .orange }

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(tone)
                .frame(width: 8, height: 8)
                .shadow(color: tone.opacity(0.8), radius: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status)
                    .font(.footnote.weight(.medium))
                    .contentTransition(.opacity)
                if let error = model.error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 0)
            if model.busy {
                ProgressView()
                    .controlSize(.small)
                    .tint(Palette.accent)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassCard(radius: 16)
        .animation(Motion.smooth, value: model.busy)
        .animation(Motion.smooth, value: model.error)
        .animation(Motion.smooth, value: model.status)
    }
}

// MARK: buttons

/// Scales down under the finger; used for tiles and custom controls.
private struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

private struct ActionButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        ActionButtonBody(configuration: configuration, prominent: prominent)
    }
}

/// A view of its own so that it can read `isEnabled` from the environment.
private struct ActionButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    private var fill: AnyShapeStyle {
        guard prominent else { return AnyShapeStyle(.ultraThinMaterial) }
        guard isEnabled else { return AnyShapeStyle(Color.white.opacity(0.08)) }
        return AnyShapeStyle(Palette.brand)
    }

    private var foreground: Color {
        guard isEnabled else { return .white.opacity(0.4) }
        return .white
    }

    var body: some View {
        let shape = Capsule(style: .continuous)
        configuration.label
            .font(.body.weight(.bold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .foregroundStyle(foreground)
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(prominent ? 0.25 : 0.14)))
            .contentShape(shape)
            .shadow(color: Palette.accent.opacity(prominent && isEnabled ? 0.45 : 0), radius: 16, y: 8)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(Motion.press, value: configuration.isPressed)
            .animation(Motion.smooth, value: isEnabled)
    }
}

struct PrimaryButton: View {
    let title: String
    let icon: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.medium)
            action()
        } label: {
            Label(title, systemImage: icon)
        }
        .buttonStyle(ActionButtonStyle(prominent: true))
        .disabled(!enabled)
    }
}

private struct SecondaryButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            Label(title, systemImage: icon)
        }
        .buttonStyle(ActionButtonStyle(prominent: false))
    }
}

private struct LogButton: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button {
            Haptics.impact(.light)
            model.showingLog = true
        } label: {
            Image(systemName: "text.alignleft")
        }
        .accessibilityLabel("Лог")
    }
}

// MARK: small pieces

/// Icon, headline, explanation and one action: the "nothing here yet" card.
private struct PromptCard: View {
    let title: String
    let message: String
    let buttonTitle: String
    let buttonIcon: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            CardFan()
                .padding(.vertical, 18)
            Text(title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            PrimaryButton(title: buttonTitle, icon: buttonIcon, action: action)
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(radius: 32)
    }
}

/// Three floating cards: what the app is about, at a glance.
private struct CardFan: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lifted = false

    var body: some View {
        ZStack {
            face([Palette.accentDeep, .blue])
                .rotationEffect(.degrees(lifted ? -16 : -10))
                .offset(x: -44, y: 6)
            face([Palette.warm, .yellow])
                .rotationEffect(.degrees(lifted ? 16 : 10))
                .offset(x: 44, y: 6)
            face([Palette.accent, Palette.accentDeep])
                .offset(y: lifted ? -8 : 2)
        }
        .animation(.spring(response: 2.2, dampingFraction: 0.7).repeatForever(autoreverses: true),
                   value: lifted)
        .onAppear { lifted = !reduceMotion }
        .accessibilityHidden(true)
    }

    private func face(_ colors: [Color]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return shape
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 160, height: 101)
            .overlay(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(.white.opacity(0.75))
                    .frame(width: 26, height: 19)
                    .padding(14)
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "wave.3.right")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(14)
            }
            .overlay(shape.strokeBorder(.white.opacity(0.35)))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
    }
}

/// Which build is on the phone: the quickest way to tell an old install from a new one.
private struct VersionFooter: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    var body: some View {
        Text("HotSkin \(version)")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.tertiary)
            .padding(.top, 8)
    }
}

private struct Footnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

private struct MonospacedLines: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(.caption2, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - cards

struct CardsPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationStack {
            PaneScroll(model: model) {
                content
                    .animation(Motion.smooth, value: model.hasCarrier)
                    .animation(Motion.smooth, value: model.cards.map { $0.identifier })
                VersionFooter()
            }
            .refreshable { model.refreshCards() }
            .navigationTitle("HotSkin")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { LogButton(model: model) }
                ToolbarItem(placement: .topBarTrailing) { CardsMenu(model: model) }
            }
        }
        .sheet(item: $model.editingCard) { selection in
            SkinPreviewSheet(model: model, card: selection.card)
        }
    }

    @ViewBuilder
    private var content: some View {
        if !model.hasCarrier {
            PromptCard(title: "Нужна папка-носитель",
                       message: "Один раз выбери любую папку в «На iPhone». Через её bookmark hotd0g получает доступ к файловой системе.",
                       buttonTitle: "Выбрать папку",
                       buttonIcon: "folder") { model.chooseCarrier() }
                .transition(.scale(scale: 0.95).combined(with: .opacity))
        } else if model.cards.isEmpty {
            PromptCard(title: "Карт не видно",
                       message: "Проведи картой в Apple Pay хотя бы раз — тогда Wallet создаст для неё папку в Passes/Cards.",
                       buttonTitle: "Обновить",
                       buttonIcon: "arrow.clockwise") { model.refreshCards() }
                .disabled(model.busy)
                .transition(.scale(scale: 0.95).combined(with: .opacity))
        } else {
            CardsGrid(cards: model.cards) { model.editSkin(of: $0) }
                .disabled(model.busy)
                .transition(.opacity)
        }
    }
}

private struct CardsMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Menu {
            Button("Найти карты", systemImage: "arrow.clockwise") {
                Haptics.impact(.light)
                model.refreshCards()
            }
            Button("Сменить папку-носитель", systemImage: "folder.badge.gearshape") {
                Haptics.impact(.light)
                model.chooseCarrier()
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Действия")
    }
}

private struct CardsGrid: View {
    let cards: [HDWalletCard]
    let onSelect: (HDWalletCard) -> Void

    var body: some View {
        LazyVStack(spacing: 20) {
            ForEach(cards, id: \.identifier) { card in
                CardTile(card: card) { onSelect(card) }
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
    }
}

struct CardTile: View {
    let card: HDWalletCard
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.impact(.light)
            action()
        } label: {
            CardArtwork(image: card.preview.flatMap { UIImage(data: $0) }, radius: 22)
                .overlay(alignment: .bottom) {
                    CardCaption(card: card)
                        .padding(10)
                }
                .shadow(color: Palette.accentDeep.opacity(0.45), radius: 20, y: 12)
        }
        .buttonStyle(PressableStyle())
        .accessibilityHint("Открывает предпросмотр скина")
    }
}

private struct CardCaption: View {
    let card: HDWalletCard

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(card.identifier.prefix(10)) + "…")
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                Text(card.hasCache ? "в Wallet" : "без кэша")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "paintbrush.pointed.fill")
                .font(.subheadline)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Palette.brand, in: Circle())
        }
        .foregroundStyle(.white)
        .padding(.leading, 14)
        .padding([.vertical, .trailing], 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A card face with the proportions SkinRenderer writes, filled the same way it fills them,
/// so the crop on screen is the crop that ends up in Wallet.
private struct CardArtwork: View {
    let image: UIImage?
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.clear
            .aspectRatio(SkinRenderer.size3x.width / SkinRenderer.size3x.height, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    placeholder
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.12)))
            .contentShape(shape)
    }

    private var placeholder: some View {
        Palette.brand
            .opacity(0.55)
            .overlay {
                Image(systemName: "creditcard")
                    .font(.title2)
                    .foregroundStyle(.tertiary)
            }
    }
}

// MARK: - skin preview

/// Try a photo on the card before anything is written. Only "Применить" touches the device.
private struct SkinPreviewSheet: View {
    @ObservedObject var model: AppModel
    let card: HDWalletCard

    @Environment(\.dismiss) private var dismiss
    @State private var original: UIImage?
    @State private var picked: PhotosPickerItem?
    @State private var pickingPhoto = false
    /// The full photo goes to the renderer, the scaled-down copy is what the screen draws.
    @State private var source: UIImage?
    @State private var thumbnail: UIImage?
    @State private var showingOriginal = false
    @State private var loading = false
    @State private var failed = false

    init(model: AppModel, card: HDWalletCard) {
        self.model = model
        self.card = card
        _original = State(initialValue: card.preview.flatMap { UIImage(data: $0) })
    }

    private var displayed: UIImage? {
        showingOriginal ? original : (thumbnail ?? original)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    TiltCard(image: displayed)
                        .overlay { if loading { ProgressView().controlSize(.large) } }
                    if thumbnail != nil, original != nil {
                        comparison
                            .transition(.scale(scale: 0.95).combined(with: .opacity))
                    }
                    hint
                }
                .padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) { actions }
            .navigationTitle("Предпросмотр")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
        .tint(Palette.accent)
        .preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.7), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground { Backdrop() }
        .presentationCornerRadius(36)
        .photosPicker(isPresented: $pickingPhoto, selection: $picked, matching: .images)
        .task(id: picked) { await loadPicked() }
    }

    private var comparison: some View {
        Picker("Сравнение", selection: $showingOriginal.animation(Motion.smooth)) {
            Text("Сейчас").tag(true)
            Text("Новый скин").tag(false)
        }
        .pickerStyle(.segmented)
        .onChange(of: showingOriginal) { _, _ in Haptics.impact(.soft) }
    }

    private var hint: some View {
        Text(hintText)
            .font(.footnote)
            .foregroundStyle(failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .multilineTextAlignment(.center)
    }

    private var hintText: String {
        if failed { return "Не удалось открыть это фото. Попробуй другое." }
        return source == nil
            ? "Выбери фото — оно появится на карте. До применения ничего не записывается."
            : "Так фото ляжет на карту. Проведи по ней пальцем, чтобы наклонить."
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let source {
                PrimaryButton(title: "Применить", icon: "checkmark.circle.fill",
                              enabled: !model.busy && !loading) {
                    model.applyCardSkins(source, to: card)
                    dismiss()
                }
                SecondaryButton(title: "Другое фото", icon: "photo.on.rectangle.angled") {
                    pickingPhoto = true
                }
            } else {
                PrimaryButton(title: "Выбрать фото", icon: "photo.on.rectangle.angled",
                              enabled: !loading) {
                    pickingPhoto = true
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// Runs under `.task(id:)`, so picking another photo cancels a load still in flight.
    @MainActor
    private func loadPicked() async {
        guard let picked else { return }
        loading = true
        failed = false
        let data = try? await picked.loadTransferable(type: Data.self)
        guard !Task.isCancelled else { return }
        guard let data, let image = UIImage(data: data) else {
            loading = false
            failed = true
            return
        }
        let small = await Self.thumbnail(of: image)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.smooth) {
            source = image
            thumbnail = small
            showingOriginal = false
            loading = false
        }
        Haptics.impact(.soft)
    }

    /// A 48 MP photo redrawn on every frame of the tilt would stutter.
    private static func thumbnail(of image: UIImage) async -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > 1400 else { return image }
        let scale = 1400 / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return await image.byPreparingThumbnail(ofSize: size) ?? image
    }
}

/// Leans towards the finger and springs back when released.
private struct TiltCard: View {
    let image: UIImage?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.5, dampingFraction: 0.55)))
    private var tilt: CGSize = .zero

    init(image: UIImage?) {
        self.image = image
    }

    private var isTilting: Bool { tilt != .zero }

    var body: some View {
        CardArtwork(image: image, radius: 22)
            .overlay { glare }
            .rotation3DEffect(.degrees(Double(tilt.width)), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(Double(-tilt.height)), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .scaleEffect(isTilting ? 1.02 : 1)
            .shadow(color: .black.opacity(0.45), radius: 22, x: -tilt.width, y: 14)
            .animation(Motion.press, value: tilt)
            .gesture(drag, including: reduceMotion ? .none : .all)
            .onChange(of: isTilting) { _, tilting in
                if tilting { Haptics.impact(.soft) }
            }
            .accessibilityElement()
            .accessibilityLabel("Предпросмотр карты")
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4)
            .updating($tilt) { value, state, _ in
                state = CGSize(width: Self.clamp(value.translation.width / 9),
                               height: Self.clamp(value.translation.height / 9))
            }
    }

    private var glare: some View {
        LinearGradient(colors: [.white.opacity(0.35), .clear],
                       startPoint: UnitPoint(x: 0.5 - Double(tilt.width) / 28, y: 0),
                       endPoint: .bottom)
            .opacity(isTilting ? 1 : 0)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .allowsHitTesting(false)
    }

    private static func clamp(_ value: CGFloat) -> CGFloat {
        min(14, max(-14, value))
    }
}

// MARK: - passcode

struct PasscodePane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationStack {
            PaneScroll(model: model) {
                PasscodePreviewCard(model: model)
                PasscodeModePicker(selection: model.passcodeMode) { model.setPasscodeMode($0) }
                    .disabled(model.importedTheme != nil || model.busy)
                    .opacity(model.importedTheme == nil ? 1 : 0.45)
                PasscodeActions(model: model)
                Footnote(text: "Заблокируй и разблокируй телефон, чтобы увидеть тему. После перезагрузки iOS может собрать клавиатуру заново — просто примени ещё раз.")
            }
            .navigationTitle("Клавиатура пароля")
            .task { model.probeKeypadCache() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { LogButton(model: model) }
            }
        }
    }
}

private struct PasscodeActions: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            if model.hasPasscodeTheme {
                PrimaryButton(title: "Применить тему", icon: "checkmark.circle.fill") {
                    model.applyPasscode()
                }
                SecondaryButton(title: "Другое фото", icon: "photo.on.rectangle.angled") {
                    model.requestPasscodePhoto()
                }
            } else {
                PrimaryButton(title: "Выбрать фото", icon: "photo.on.rectangle.angled") {
                    model.requestPasscodePhoto()
                }
            }
            SecondaryButton(title: model.importedTheme == nil ? "Импорт .passthm" : "Другой .passthm",
                            icon: "shippingbox") {
                model.pickingTheme = true
            }
        }
        .disabled(model.busy)
        .animation(Motion.smooth, value: model.hasPasscodeTheme)
    }
}

private struct PasscodePreviewCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            if let preview = model.passcodePreview {
                // A package's artwork may already have the digits drawn in.
                KeypadPreview(image: preview, showsDigits: model.importedTheme == nil)
                    .transition(.scale(scale: 0.95).combined(with: .opacity))
            } else {
                placeholder
                    .transition(.opacity)
            }
            if let theme = model.importedTheme {
                Label(theme, systemImage: "shippingbox.fill")
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .glassCard(radius: 26)
        .animation(Motion.smooth, value: model.passcodePreview)
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "circle.grid.3x3.fill")
                .font(.system(size: 36))
                .foregroundStyle(.tertiary)
            Text("Выбери фото — клавиатура\nсоберётся из него")
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }
}

/// The rendered keypad with live keys on top: tap the digits as on the lock screen.
private struct KeypadPreview: View {
    let image: UIImage
    let showsDigits: Bool

    @State private var entered = 0
    private let codeLength = 6

    init(image: UIImage, showsDigits: Bool) {
        self.image = image
        self.showsDigits = showsDigits
    }

    var body: some View {
        VStack(spacing: 16) {
            dots
            Image(uiImage: image)
                .resizable()
                .aspectRatio(PasscodeSkin.gridSize.width / PasscodeSkin.gridSize.height, contentMode: .fit)
                .overlay {
                    GeometryReader { proxy in
                        ForEach(Array(PasscodeSkin.digits.enumerated()), id: \.element) { index, digit in
                            key(digit, index: index, in: proxy.size)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(.white.opacity(0.14)))
        }
        .frame(maxWidth: 260)
    }

    private var dots: some View {
        HStack(spacing: 14) {
            ForEach(0..<codeLength, id: \.self) { index in
                Circle()
                    .strokeBorder(.white.opacity(0.8), lineWidth: 1)
                    .background(Circle().fill(index < entered ? Color.white : .clear))
                    .frame(width: 11, height: 11)
                    .scaleEffect(index == entered - 1 ? 1.2 : 1)
            }
        }
        .accessibilityHidden(true)
    }

    private func key(_ digit: String, index: Int, in size: CGSize) -> some View {
        // Three columns by four rows; the lone "0" sits in the middle of the last row.
        let column = digit == "0" ? 1 : index % 3
        let row = index / 3
        let cell = CGSize(width: size.width / 3, height: size.height / 4)
        let diameter = min(cell.width, cell.height) * 0.78

        return Button {
            Haptics.impact(.light)
            withAnimation(Motion.press) {
                entered = entered >= codeLength ? 1 : entered + 1
            }
        } label: {
            Text(showsDigits ? digit : "")
                .font(.system(size: diameter * 0.46, weight: .regular))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 3)
                .frame(width: diameter, height: diameter)
        }
        .buttonStyle(KeypadKeyStyle())
        .accessibilityLabel(digit)
        .position(x: cell.width * (CGFloat(column) + 0.5),
                  y: cell.height * (CGFloat(row) + 0.5))
    }
}

private struct KeypadKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.4 : 0)))
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 1.08 : 1)
            .animation(Motion.press, value: configuration.isPressed)
    }
}

private struct PasscodeModePicker: View {
    let selection: PasscodeSkin.Mode
    let onSelect: (PasscodeSkin.Mode) -> Void

    @Namespace private var highlight

    init(selection: PasscodeSkin.Mode, onSelect: @escaping (PasscodeSkin.Mode) -> Void) {
        self.selection = selection
        self.onSelect = onSelect
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PasscodeSkin.Mode.allCases) { mode in
                option(mode)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(4)
        .glassCard(radius: 20)
        .animation(Motion.smooth, value: selection)
    }

    private func option(_ mode: PasscodeSkin.Mode) -> some View {
        let selected = selection == mode
        return Button {
            Haptics.impact(.light)
            onSelect(mode)
        } label: {
            VStack(spacing: 3) {
                Text(mode.title)
                    .font(.subheadline.weight(.semibold))
                Text(mode.detail)
                    .font(.caption2)
                    .opacity(0.65)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Palette.accent)
                        .matchedGeometryEffect(id: "selection", in: highlight)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - PosterBoard

struct PosterPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationStack {
            PaneScroll(model: model) {
                PosterStatusCard(checked: model.posterChecked, lines: model.posterLines)
                VStack(spacing: 10) {
                    PrimaryButton(title: model.posterChecked ? "Проверить снова" : "Проверить PosterBoard",
                                  icon: "magnifyingglass") { model.probePosterBoard() }
                    SecondaryButton(title: "Разобрать .tendies", icon: "square.stack.3d.up") {
                        model.pickingTendies = true
                    }
                }
                .disabled(model.busy)

                if !model.tendiesLines.isEmpty {
                    MonospacedLines(lines: model.tendiesLines)
                        .padding(14)
                        .glassCard(radius: 18)
                        .transition(.scale(scale: 0.95).combined(with: .opacity))
                }
                Footnote(text: "Если контейнер найден — следующим шагом будет разбор .tendies и запись дескрипторов с перезапуском PosterBoard. Если нет — обои на этой прошивке недоступны, и остаются только карты.")
            }
            .animation(Motion.smooth, value: model.tendiesLines)
            .navigationTitle("Обои PosterBoard")
        }
    }
}

private struct PosterStatusCard: View {
    let checked: Bool
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Обои Tendies")
            } icon: {
                Image(systemName: "photo.on.rectangle.angled")
                    .foregroundStyle(Palette.accent)
            }
            .font(.headline)
            Text("Обои PosterBoard живут в контейнере com.apple.PosterBoard: дескрипторы в PRBPosterExtensionDataStore, настройки в Library/Preferences. Это другой контейнер, поэтому сначала проверяем, достаём ли мы его вообще.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if lines.isEmpty {
                Text(checked ? "нет данных" : "проверка ещё не запускалась")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                MonospacedLines(lines: lines)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .animation(Motion.smooth, value: lines)
    }
}

// MARK: - log

struct LogSheet: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationStack {
            ScrollView {
                MonospacedLines(lines: model.log)
                    .padding(16)
            }
            .textSelection(.enabled)
            .navigationTitle("Лог")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { model.showingLog = false }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Копировать") {
                        Haptics.impact(.light)
                        UIPasteboard.general.string = model.log.joined(separator: "\n")
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
    }
}
