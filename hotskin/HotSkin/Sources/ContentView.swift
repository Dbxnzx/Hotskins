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

    enum PhotoTarget {
        case card(HDWalletCard)
        case passcode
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
    @Published var photoTarget: PhotoTarget?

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

    func requestPhoto(for card: HDWalletCard) {
        photoTarget = .card(card)
        showingPhotoPicker = true
    }

    func requestPasscodePhoto() {
        photoTarget = .passcode
        showingPhotoPicker = true
    }

    func handlePickedImage(_ image: UIImage) {
        switch photoTarget {
        case .card(let card):
            applyCardSkins(image, to: card)
        case .passcode:
            loadPasscodeSource(image)
        case .none:
            break
        }
        photoTarget = nil
    }

    // MARK: card skins

    private func applyCardSkins(_ image: UIImage, to card: HDWalletCard) {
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

    private func loadPasscodeSource(_ image: UIImage) {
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
                        model.handlePickedImage(image)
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

// MARK: - shared bits

enum Palette {
    static let accent = Color(red: 0.36, green: 0.86, blue: 0.78)
    static let accentDeep = Color(red: 0.20, green: 0.62, blue: 0.95)
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.05, green: 0.06, blue: 0.11),
                                    Color(red: 0.08, green: 0.10, blue: 0.19),
                                    Color(red: 0.04, green: 0.05, blue: 0.09)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Palette.accent.opacity(0.20), .clear],
                           center: .topTrailing, startRadius: 8, endRadius: 420)
            RadialGradient(colors: [Palette.accentDeep.opacity(0.16), .clear],
                           center: .bottomLeading, startRadius: 8, endRadius: 380)
        }
        .ignoresSafeArea()
    }
}

struct StatusBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.hasCarrier ? Palette.accent : Color.orange)
                .frame(width: 8, height: 8)
                .shadow(color: (model.hasCarrier ? Palette.accent : .orange).opacity(0.8), radius: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.status)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.9))
                if let error = model.error {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
            }
            Spacer()
            if model.busy {
                ProgressView().controlSize(.small).tint(Palette.accent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(.white.opacity(0.08)))
    }
}

struct PrimaryButton: View {
    let title: String
    let icon: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                Text(title).fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(enabled
                        ? AnyShapeStyle(LinearGradient(colors: [Palette.accent, Palette.accentDeep],
                                                       startPoint: .leading, endPoint: .trailing))
                        : AnyShapeStyle(Color.white.opacity(0.08)),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .foregroundStyle(enabled ? Color.black : Color.white.opacity(0.4))
        }
        .disabled(!enabled)
    }
}

// MARK: - cards

struct CardsPane: View {
    @ObservedObject var model: AppModel

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    VStack(spacing: 16) {
                        StatusBar(model: model)

                        if !model.hasCarrier {
                            carrierPrompt
                        } else if model.cards.isEmpty {
                            emptyState
                        } else {
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(model.cards, id: \.identifier) { card in
                                    CardTile(card: card) { model.requestPhoto(for: card) }
                                }
                            }
                        }
                    }
                    .padding(16)
                    .padding(.bottom, 118)
                }
                .refreshable { model.refreshCards() }
            }
            .navigationTitle("Скины карт")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.showingLog = true
                    } label: { Image(systemName: "text.alignleft") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Найти карты", systemImage: "arrow.clockwise") { model.refreshCards() }
                        Button("Сменить папку-носитель", systemImage: "folder.badge.gearshape") {
                            model.chooseCarrier()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
    }

    private var carrierPrompt: some View {
        VStack(spacing: 14) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(Palette.accent)
            Text("Нужна папка-носитель")
                .font(.headline)
            Text("Один раз выбери любую папку в «На iPhone». Через её bookmark hotd0g получает доступ к файловой системе.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.65))
            PrimaryButton(title: "Выбрать папку", icon: "folder") { model.chooseCarrier() }
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "creditcard.and.123")
                .font(.system(size: 34))
                .foregroundStyle(.white.opacity(0.4))
            Text("Карт не видно")
                .font(.headline)
            Text("Проведи картой в Apple Pay хотя бы раз — тогда Wallet создаст для неё папку в Passes/Cards.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.6))
            PrimaryButton(title: "Обновить", icon: "arrow.clockwise") { model.refreshCards() }
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

struct CardTile: View {
    let card: HDWalletCard
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let data = card.preview, let image = UIImage(data: data) {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay(Image(systemName: "creditcard")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.35)))
                    }
                }
                .frame(height: 108)
                .frame(maxWidth: .infinity)
                .clipped()

                LinearGradient(colors: [.clear, .black.opacity(0.78)],
                               startPoint: .center, endPoint: .bottom)
                    .frame(height: 108)

                VStack(alignment: .leading, spacing: 2) {
                    Text(shortID)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                    Text(card.hasCache ? "в Wallet" : "без кэша")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .padding(10)

                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(7)
                            .background(.black.opacity(0.45), in: Circle())
                            .foregroundStyle(Palette.accent)
                    }
                    Spacer()
                }
                .padding(8)
            }
            .frame(height: 108)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    private var shortID: String {
        String(card.identifier.prefix(10)) + "…"
    }
}

// MARK: - passcode

struct PasscodePane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    VStack(spacing: 12) {
                        StatusBar(model: model)
                        previewCard
                        modePicker
                        PrimaryButton(title: model.hasPasscodeTheme ? "Применить тему" : "Выбрать фото",
                                      icon: model.hasPasscodeTheme ? "checkmark.circle" : "photo") {
                            model.hasPasscodeTheme ? model.applyPasscode() : model.requestPasscodePhoto()
                        }
                        .disabled(model.busy)

                        Button {
                            model.pickingTheme = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "shippingbox")
                                Text(model.importedTheme == nil ? "Импорт .passthm" : "Другой .passthm")
                                    .fontWeight(.medium)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(.ultraThinMaterial,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Palette.accent.opacity(0.35)))
                            .foregroundStyle(Palette.accent)
                        }
                        .disabled(model.busy)
                        footnote
                    }
                    .padding(16)
                    .padding(.bottom, 118)
                }
            }
            .navigationTitle("Клавиатура пароля")
            .task { model.probeKeypadCache() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.showingLog = true
                    } label: { Image(systemName: "text.alignleft") }
                }
            }
        }
    }

    private var previewCard: some View {
        VStack(spacing: 10) {
            Group {
                if let preview = model.passcodePreview {
                    Image(uiImage: preview)
                        .resizable()
                        .aspectRatio(915.0 / 1148.0, contentMode: .fit)
                } else {
                    ZStack {
                        Color.black
                        VStack(spacing: 8) {
                            Image(systemName: "circle.grid.3x3.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(.white.opacity(0.25))
                            Text("выбери фото — клавиатура\nсоберётся из него")
                                .font(.caption)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .aspectRatio(915.0 / 1148.0, contentMode: .fit)
                }
            }
            .frame(maxWidth: 168)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.14)))

            if let theme = model.importedTheme {
                HStack(spacing: 6) {
                    Image(systemName: "shippingbox.fill").font(.caption2)
                    Text(theme).font(.caption2.monospaced()).lineLimit(1).truncationMode(.middle)
                }
                .foregroundStyle(.white.opacity(0.55))
            }

            if model.hasPasscodeTheme {
                HStack(spacing: 16) {
                    Button {
                        model.requestPasscodePhoto()
                    } label: {
                        Label("Из фото", systemImage: "photo.on.rectangle.angled")
                            .font(.footnote.weight(.medium))
                    }
                    if model.importedTheme != nil {
                        Button {
                            model.pickingTheme = true
                        } label: {
                            Label("Пакет", systemImage: "shippingbox")
                                .font(.footnote.weight(.medium))
                        }
                    }
                }
                .tint(Palette.accent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private var modePicker: some View {
        HStack(spacing: 10) {
            ForEach(PasscodeSkin.Mode.allCases) { mode in
                let selected = model.passcodeMode == mode
                Button {
                    model.setPasscodeMode(mode)
                } label: {
                    VStack(spacing: 3) {
                        Text(mode.title)
                            .font(.footnote.weight(.semibold))
                        Text(mode.detail)
                            .font(.system(size: 10))
                            .foregroundStyle(selected ? .black.opacity(0.65) : .white.opacity(0.5))
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(selected ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(Color.white.opacity(0.07)),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(selected ? Color.black : Color.white)
                }
                .buttonStyle(.plain)
            }
        }
        .disabled(model.importedTheme != nil)
        .opacity(model.importedTheme == nil ? 1 : 0.45)
    }

    private var footnote: some View {
        Text("Заблокируй и разблокируй телефон, чтобы увидеть тему. После перезагрузки iOS может собрать клавиатуру заново — просто примени ещё раз.")
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.45))
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - PosterBoard

struct PosterPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    VStack(spacing: 12) {
                        StatusBar(model: model)
                        card
                        PrimaryButton(title: model.posterChecked ? "Проверить снова" : "Проверить PosterBoard",
                                      icon: "magnifyingglass") {
                            model.probePosterBoard()
                        }
                        .disabled(model.busy)

                        Button {
                            model.pickingTendies = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "square.stack.3d.up")
                                Text("Разобрать .tendies")
                                    .fontWeight(.medium)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(.ultraThinMaterial,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Palette.accent.opacity(0.35)))
                            .foregroundStyle(Palette.accent)
                        }
                        .disabled(model.busy)

                        if !model.tendiesLines.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(model.tendiesLines.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(.caption2, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(12)
                            .background(.ultraThinMaterial,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        footnote
                    }
                    .padding(16)
                    .padding(.bottom, 118)
                }
            }
            .navigationTitle("Обои PosterBoard")
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "wallpaper")
                    .foregroundStyle(Palette.accent)
                Text("Обои Tendies")
                    .font(.headline)
            }
            Text("Обои PosterBoard живут в контейнере com.apple.PosterBoard: дескрипторы в PRBPosterExtensionDataStore, настройки в Library/Preferences. Это другой контейнер, поэтому сначала проверяем, достаём ли мы его вообще.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
            if model.posterLines.isEmpty {
                Text(model.posterChecked ? "нет данных" : "проверка ещё не запускалась")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.35))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(model.posterLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption2, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private var footnote: some View {
        Text("Если контейнер найден — следующим шагом будет разбор .tendies и запись дескрипторов с перезапуском PosterBoard. Если нет — обои на этой прошивке недоступны, и остаются только карты.")
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - log

struct LogSheet: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption2, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
            }
            .background(Color.black.opacity(0.9))
            .textSelection(.enabled)
            .navigationTitle("Лог")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { model.showingLog = false }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Копировать") {
                        UIPasteboard.general.string = model.log.joined(separator: "\n")
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
