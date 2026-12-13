//
//  ContentView.swift
//  HotSkin
//
//  One screen, same flow as AirCard: pick a folder once so hotd0g has a carrier, let the
//  app list the cards, then hand it a photo per card and it rewrites that card's artwork
//  on the device. No pairing file, no tunnel, no computer in the loop.
//

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

final class SkinModel: ObservableObject {
    @Published var cards: [HDWalletCard] = []
    @Published var log: [String] = []
    @Published var stateText = "not started"
    @Published var busy = false
    @Published var errorText: String?
    @Published var showingPicker = false
    @Published var pendingCard: HDWalletCard?
    @Published var pickingCarrier = false

    private let queue = DispatchQueue(label: "hotskin.work", qos: .userInitiated)

    var hasCarrier: Bool { HDWallet.shared().hasCarrier() }

    init() {
        HDWallet.shared().setLogHandler { [weak self] line in
            DispatchQueue.main.async { self?.append(line) }
        }
        _ = HDWallet.shared().restoreCarrier()
        stateText = HDWallet.shared().stateText
    }

    func append(_ line: String) {
        log.append(line)
        if log.count > 400 { log.removeFirst(log.count - 400) }
    }

    // MARK: - plumbing

    /// Every call into the shim is a blocking XPC round trip, so none of it touches main.
    private func work(_ body: @escaping () throws -> String) {
        busy = true
        errorText = nil
        queue.async { [weak self] in
            do {
                let note = try body()
                let state = HDWallet.shared().stateText
                DispatchQueue.main.async {
                    guard let self else { return }
                    if !note.isEmpty { self.append(note) }
                    self.stateText = state
                    self.busy = false
                }
            } catch {
                let state = HDWallet.shared().stateText
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.stateText = state
                    self.errorText = error.localizedDescription
                    self.append("❌ \(error.localizedDescription)")
                    self.busy = false
                }
            }
        }
    }

    private func reloadCards(_ done: ((Int) -> Void)? = nil) {
        queue.async { [weak self] in
            do {
                let found = try HDWallet.shared().cards()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.cards = found
                    self.stateText = HDWallet.shared().stateText
                    done?(found.count)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.errorText = error.localizedDescription
                    self.append("❌ \(error.localizedDescription)")
                    self.busy = false
                }
            }
        }
    }

    // MARK: - actions

    func chooseCarrier() { pickingCarrier = true }

    func installCarrier(url: URL) {
        work {
            try HDWallet.shared().installCarrier(from: url)
            return "carrier accepted"
        }
        // The grant only becomes meaningful once a carrier parses, so list afterwards.
        queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            self?.reloadCards { count in
                self?.append("✅ \(count) card(s) on this device")
            }
        }
    }

    func refresh() {
        busy = true
        errorText = nil
        reloadCards { [weak self] count in
            guard let self else { return }
            self.append("✅ \(count) card(s) on this device")
            self.busy = false
        }
    }

    func askPhoto(for card: HDWalletCard) {
        pendingCard = card
        showingPicker = true
    }

    func apply(item: PhotosPickerItem?) {
        guard let item, let card = pendingCard else { return }
        pendingCard = nil
        busy = true
        errorText = nil

        Task(priority: .userInitiated) {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else {
                    throw NSError(domain: "HotSkin", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "could not decode that photo"
                    ])
                }
                let skins = SkinRenderer.skins(from: image)
                guard !skins.isEmpty else {
                    throw NSError(domain: "HotSkin", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "could not render the skin files"
                    ])
                }
                await MainActor.run {
                    self.append("→ \(skins.count) files for \(card.identifier.prefix(12))…")
                }
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    self.queue.async {
                        do {
                            try HDWallet.shared().applySkins(skins, toCard: card.identifier,
                                                             invalidateCache: true)
                            cont.resume()
                        } catch {
                            cont.resume(throwing: error)
                        }
                    }
                }
                let found = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[HDWalletCard], Error>) in
                    self.queue.async {
                        do { cont.resume(returning: try HDWallet.shared().cards()) }
                        catch { cont.resume(throwing: error) }
                    }
                }
                await MainActor.run {
                    self.cards = found
                    self.stateText = HDWallet.shared().stateText
                    self.append("✅ skins applied — close Wallet from the app switcher and reopen it")
                    self.busy = false
                }
            } catch {
                await MainActor.run {
                    self.errorText = error.localizedDescription
                    self.append("❌ \(error.localizedDescription)")
                    self.busy = false
                }
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var model = SkinModel()
    @State private var pickedItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                accessSection
                cardsSection
                logSection
            }
            .navigationTitle("Skins")
            .navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $model.pickingCarrier,
                          allowedContentTypes: [.folder],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { model.installCarrier(url: url) }
                case .failure(let error):
                    model.errorText = error.localizedDescription
                }
            }
            .photosPicker(isPresented: $model.showingPicker,
                          selection: $pickedItem,
                          matching: .images)
            .onChange(of: pickedItem) { _, item in
                model.apply(item: item)
                pickedItem = nil
            }
        }
    }

    // MARK: - sections

    private var accessSection: some View {
        Section {
            LabeledContent("Состояние", value: model.stateText)
            if !model.hasCarrier {
                Button {
                    model.chooseCarrier()
                } label: {
                    Label("Выбрать папку-носитель", systemImage: "folder.badge.plus")
                }
                Text("Нужно один раз: выбери папку в «На iPhone». Через её bookmark hotd0g получает доступ к файловой системе.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    model.refresh()
                } label: {
                    Label("Найти карты", systemImage: "arrow.clockwise")
                }
                .disabled(model.busy)
                Button("Сменить папку-носитель") { model.chooseCarrier() }
                    .font(.footnote)
            }
            if let error = model.errorText {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Доступ")
        }
    }

    private var cardsSection: some View {
        Section {
            if model.cards.isEmpty {
                Text(model.hasCarrier ? "Нажми «Найти карты»" : "Сначала выбери папку-носитель")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.cards, id: \.identifier) { card in
                    Button {
                        model.askPhoto(for: card)
                    } label: {
                        HStack(spacing: 12) {
                            thumbnail(card)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(card.identifier.prefix(14)) + "…")
                                    .font(.system(.footnote, design: .monospaced))
                                    .foregroundStyle(.primary)
                                Text(card.hasCache ? "карта в Wallet" : "без кэша")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "photo.badge.plus")
                                .foregroundStyle(.tint)
                        }
                    }
                    .disabled(model.busy)
                }
            }
        } header: {
            Text("Карты")
        } footer: {
            if model.busy { ProgressView() }
        }
    }

    private func thumbnail(_ card: HDWalletCard) -> some View {
        Group {
            if let data = card.preview, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.secondary.opacity(0.15)
                    Image(systemName: "creditcard").foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 72, height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var logSection: some View {
        Section("Лог") {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(.caption2, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                }
                .frame(height: 260)
                .onChange(of: model.log.count) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            Button("Очистить") { model.log.removeAll() }
        }
    }
}
