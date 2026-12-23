import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published var books: [Book] = []
    @Published var selectedBookIDs: Set<UUID> = [] {
        didSet {
            if primaryBookID != lastPrimaryID {
                lastPrimaryID = primaryBookID
                pageIndex = 0
                schedulePreview()
            }
        }
    }
    @Published var pageIndex: Int = 0 {
        didSet { if pageIndex != oldValue { schedulePreview() } }
    }
    @Published var settings = ProcessingSettings.load() {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            if settings.withoutExportOptions != oldValue.withoutExportOptions || settings.coverMode != oldValue.coverMode {
                schedulePreview()
            } else if settings.effectiveQuality != oldValue.effectiveQuality || settings.exportFormat != oldValue.exportFormat {
                updateSizeEstimate()
            }
        }
    }
    @Published var language: AppLanguage = AppLanguage.load() {
        didSet {
            L10n.current = language.resolved
            language.save()
        }
    }
    @Published var originalPreview: CGImage?
    @Published var processedPreview: ProcessResult?
    /// Encoded size of the previewed page at the current quality, for the size estimate.
    @Published var previewPageBytes: Int?
    private var estimateTask: Task<Void, Never>?
    @Published var isPreviewLoading = false
    @Published var isImporting = false
    @Published var isBatchRunning = false
    @Published var alertMessage: String?

    let metadataStore = MetadataStore()
    private var lastPrimaryID: UUID?
    private var profileCache: [String: ToneProfile] = [:]
    @Published var onlineStatus: String?
    private var previewTask: Task<Void, Never>?
    private var cancelFlag: CancelFlag?
    private var pendingJobs: [(UUID, ExportDestination)] = []

    init() {
        L10n.current = language.resolved
    }

    // MARK: Selection

    /// The book shown in the preview: the first selected book in list order.
    var primaryBookID: UUID? {
        books.first { selectedBookIDs.contains($0.id) }?.id
    }

    var primaryBook: Book? {
        guard let id = primaryBookID else { return nil }
        return books.first { $0.id == id }
    }

    var selectedBooks: [Book] { books.filter { selectedBookIDs.contains($0.id) } }

    /// Pages of the previewed book as they will be exported (online cover applied).
    var previewPages: [PageItem] { primaryBook?.effectivePages(settings.coverMode) ?? [] }

    var selectedPage: PageItem? {
        let pages = previewPages
        guard pages.indices.contains(pageIndex) else { return nil }
        return pages[pageIndex]
    }

    func step(_ delta: Int) {
        let pages = previewPages
        guard !pages.isEmpty else { return }
        pageIndex = max(0, min(pages.count - 1, pageIndex + delta))
    }

    // MARK: Import

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = L("Choose comic files (PDF, EPUB, CBZ/ZIP, CBR, images) or image folders")
        panel.prompt = L("Import")
        if panel.runModal() == .OK { importURLs(panel.urls) }
    }

    func importURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isImporting = true
        Task {
            let res = await Task.detached(priority: .userInitiated) { Importer.importBooks(from: urls) }.value
            for b in res.books { metadataStore.set(b.metadata, for: b.id) }
            books.append(contentsOf: res.books)
            if selectedBookIDs.isEmpty, let first = res.books.first { selectedBookIDs = [first.id] }
            isImporting = false
            if !res.errors.isEmpty {
                alertMessage = L("Some files could not be imported.") + "\n\n" + res.errors.joined(separator: "\n")
            }
        }
    }

    func isBusy(_ id: UUID) -> Bool {
        guard let b = books.first(where: { $0.id == id }) else { return false }
        switch b.status {
        case .queued, .processing: return true
        default: return false
        }
    }

    func removeBooks(_ ids: Set<UUID>) {
        let removable = ids.filter { !isBusy($0) }
        books.removeAll { removable.contains($0.id) }
        removable.forEach { metadataStore.remove($0) }
        selectedBookIDs.subtract(removable)
    }

    func removeAll() {
        removeBooks(Set(books.map(\.id)))
    }

    func moveBooks(from source: IndexSet, to destination: Int) {
        books.move(fromOffsets: source, toOffset: destination)
    }

    // MARK: Metadata

    func metadataBinding(for id: UUID) -> Binding<BookMetadata> {
        Binding(
            get: { [weak self] in self?.books.first { $0.id == id }?.metadata ?? BookMetadata() },
            set: { [weak self] newValue in
                guard let self, let i = self.books.firstIndex(where: { $0.id == id }) else { return }
                self.books[i].metadata = newValue
                self.metadataStore.set(newValue, for: id)
            }
        )
    }

    /// Writes one field into every selected book (e.g. the same series or author).
    func applyToSelected(_ keyPath: WritableKeyPath<BookMetadata, String>, _ value: String) {
        for i in books.indices where selectedBookIDs.contains(books[i].id) {
            books[i].metadata[keyPath: keyPath] = value
            metadataStore.set(books[i].metadata, for: books[i].id)
        }
    }

    /// Numbers the selected books 1, 2, 3… in list order.
    func numberSelectedVolumes(startingAt start: Int = 1) {
        var n = start
        for i in books.indices where selectedBookIDs.contains(books[i].id) {
            books[i].metadata.volume = String(n)
            metadataStore.set(books[i].metadata, for: books[i].id)
            n += 1
        }
    }

    /// Re-reads series/volume from each selected file name.
    func guessFromFileNames() {
        for i in books.indices where selectedBookIDs.contains(books[i].id) {
            let g = MetadataReader.guess(fromFileName: books[i].sourceName)
            if !g.series.isEmpty { books[i].metadata.series = g.series }
            if !g.volume.isEmpty { books[i].metadata.volume = g.volume }
            metadataStore.set(books[i].metadata, for: books[i].id)
        }
    }

    // MARK: Online metadata and covers

    /// Applies a search result to the given volumes and, if asked, fetches each volume's cover.
    func applyOnline(_ match: OnlineMatch, to ids: [UUID], includeCover: Bool, overwrite: Bool) async {
        let lang = settings.titleLanguage
        // Kakao lists printed volumes: each selected volume gets its own book (title, date, cover).
        var perVolume: [UUID: OnlineMatch] = [:]
        if match.source == .kakao {
            onlineStatus = L("Looking up each volume…")
            for id in ids {
                guard let book = books.first(where: { $0.id == id }), !book.metadata.volume.isEmpty else { continue }
                if let v = await OnlineMetadata.kakaoVolume(like: match, volume: book.metadata.volume) { perVolume[id] = v }
            }
            onlineStatus = nil
        }
        for i in books.indices where ids.contains(books[i].id) {
            let m = perVolume[books[i].id] ?? match
            books[i].metadata = OnlineMetadata.apply(m, to: books[i].metadata, titleLanguage: lang, overwrite: overwrite)
            metadataStore.set(books[i].metadata, for: books[i].id)
        }
        guard includeCover else { return }

        let locale: String
        switch lang {
        case .korean: locale = "ko"
        case .english: locale = "en"
        default: locale = "ja"
        }
        onlineStatus = L("Looking for covers…")
        let mdID = match.source.isEdition ? nil : await OnlineMetadata.mangaDexID(for: match)
        var found = 0, missing: [String] = []
        for id in ids {
            guard let book = books.first(where: { $0.id == id }) else { continue }
            var coverURL: URL? = perVolume[id]?.coverURL
            if coverURL == nil, let mdID, !book.metadata.volume.isEmpty {
                coverURL = await OnlineMetadata.volumeCover(mangaDexID: mdID, volume: book.metadata.volume, locale: locale)
            }
            // A single volume (or a book without volume number) can use the series cover.
            if coverURL == nil, ids.count == 1 || book.metadata.volume.isEmpty { coverURL = match.coverURL }
            guard let url = coverURL else { missing.append(book.displayTitle); continue }
            onlineStatus = L("Downloading cover: %@", book.displayTitle)
            if let file = try? await OnlineMetadata.downloadCover(url),
               let i = books.firstIndex(where: { $0.id == id }) {
                books[i].setOnlineCover(file)
                found += 1
            } else {
                missing.append(book.displayTitle)
            }
        }
        onlineStatus = nil
        if lastPrimaryID != nil { schedulePreview() }
        if !missing.isEmpty {
            alertMessage = L("Covers found: %d. No cover for:", found) + "\n" + missing.joined(separator: "\n")
        }
    }

    func clearOnlineCover(_ ids: Set<UUID>) {
        for i in books.indices where ids.contains(books[i].id) { books[i].setOnlineCover(nil) }
        pageIndex = 0
        schedulePreview()
    }

    // MARK: Preview

    func schedulePreview() {
        previewTask?.cancel()
        guard let page = selectedPage else {
            originalPreview = nil
            processedPreview = nil
            isPreviewLoading = false
            return
        }
        let settings = self.settings
        let bookID = primaryBookID
        let allPages = previewPages
        let isFirstPage = pageIndex == 0
        let profileKey = bookID.map { "\($0)-\(settings.flattenLighting)-\(settings.whiteBalance)-\(settings.autoLevels)-\(settings.autoCrop)-\(settings.cleanScanMarks)" }
        let cachedProfile = profileKey.flatMap { profileCache[$0] }
        isPreviewLoading = true
        previewTask = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }
            let out = await Task.detached(priority: .userInitiated) { () -> (CGImage?, ProcessResult?, ToneProfile?) in
                var profile = cachedProfile
                if (settings.uniformTone || settings.autoCrop) && profile == nil {
                    profile = ToneProfile.build(for: allPages, settings: settings)
                }
                guard let cg = PageLoader.image(for: page.source, settings: settings) else { return (nil, nil, profile) }
                let r = ImageProcessor.process(cg, settings: settings,
                                               profile: (settings.uniformTone || settings.autoCrop) ? profile : nil,
                                               isCover: page.isCover, isFirstPage: isFirstPage)
                return (cg, r, profile)
            }.value
            if let key = profileKey, let p = out.2 { profileCache[key] = p }
            if Task.isCancelled { return }
            originalPreview = out.0
            processedPreview = out.1
            isPreviewLoading = false
            updateSizeEstimate()
        }
    }

    func updateSizeEstimate() {
        estimateTask?.cancel()
        guard let images = processedPreview?.images, !images.isEmpty else { previewPageBytes = nil; return }
        if settings.exportFormat == .xtc {
            // Xteink pages are uncompressed: a fixed size per screen.
            let w = settings.targetWidth, h = settings.targetHeight
            let perPage = settings.xtcGray ? w * ((h + 7) / 8) * 2 : ((w + 7) / 8) * h
            previewPageBytes = images.count * (perPage + 22 + 16)
            return
        }
        let q = settings.effectiveQuality
        estimateTask = Task {
            let bytes = await Task.detached(priority: .utility) {
                images.reduce(0) { $0 + (ImageEncoder.jpeg($1, quality: q)?.count ?? 0) }
            }.value
            if !Task.isCancelled { previewPageBytes = bytes }
        }
    }

    /// Rough size of the previewed volume: this page's size times the page count.
    var volumeEstimate: Int64? {
        guard let b = previewPageBytes, !previewPages.isEmpty else { return nil }
        var est = Int64(b) * Int64(previewPages.count)
        if settings.maxVolumeMB > 0 { est = min(est, Int64(settings.maxVolumeMB) * 1_000_000) }
        return est
    }

    // MARK: Batch export

    var batchProgress: (done: Int, total: Int) {
        var done = 0, total = 0
        for b in books {
            switch b.status {
            case .queued: total += 1
            case .processing: total += 1
            case .done, .failed, .cancelled: if batchMembers.contains(b.id) { total += 1; done += 1 }
            case .idle: break
            }
        }
        return (done, total)
    }

    private var batchMembers: Set<UUID> = []

    func exportSelected() { export(ids: selectedBooks.map(\.id)) }
    func exportAll() { export(ids: books.map(\.id)) }

    func export(ids: [UUID]) {
        let ids = ids.filter { !isBusy($0) }
        guard !ids.isEmpty else { return }
        let format = settings.exportFormat
        var jobs: [(UUID, ExportDestination)] = []

        if ids.count == 1, !isBatchRunning, let ext = settings.outputExtension,
           let book = books.first(where: { $0.id == ids[0] }) {
            let panel = NSSavePanel()
            let base = Exporter.baseName(for: book.metadata, sourceName: book.sourceName, naming: settings.fileNaming)
            panel.nameFieldStringValue = "\(base).\(ext)"
            panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            jobs = [(book.id, .file(url))]
        } else {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = L("Save Here")
            panel.message = L("Choose a folder for %d volume(s) as %@", ids.count, format.label)
            guard panel.runModal() == .OK, let dir = panel.url else { return }
            jobs = ids.map { ($0, .folder(dir)) }
        }
        enqueue(jobs)
    }

    private func setStatus(_ id: UUID, _ status: BookStatus) {
        if let i = books.firstIndex(where: { $0.id == id }) { books[i].status = status }
    }

    private func enqueue(_ jobs: [(UUID, ExportDestination)]) {
        for (id, _) in jobs { setStatus(id, .queued); batchMembers.insert(id) }
        pendingJobs.append(contentsOf: jobs)
        guard !isBatchRunning else { return }  // running workers pick these up

        isBatchRunning = true
        let flag = CancelFlag()
        cancelFlag = flag
        let settings = self.settings
        let workers = max(1, min(4, settings.concurrentBooks))
        Task {
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<workers {
                    group.addTask { await self.workerLoop(settings: settings, flag: flag) }
                }
            }
            finishBatch(flag: flag)
        }
    }

    private func workerLoop(settings: ProcessingSettings, flag: CancelFlag) async {
        while !flag.isCancelled, !pendingJobs.isEmpty {
            let (id, destination) = pendingJobs.removeFirst()
            guard let book = books.first(where: { $0.id == id }) else { continue }
            setStatus(id, .processing(done: 0, total: book.effectivePages(settings.coverMode).count, bytes: 0))
            let store = metadataStore
            let fallback = book.metadata
            do {
                let summary = try await Task.detached(priority: .userInitiated) {
                    try Exporter.export(book: book, settings: settings, to: destination,
                                        metadata: { store.get(id) ?? fallback }, cancel: flag) { done, total, bytes in
                        Task { @MainActor in
                            if case .processing = self.books.first(where: { $0.id == id })?.status {
                                self.setStatus(id, .processing(done: done, total: total, bytes: bytes))
                            }
                        }
                    }
                }.value
                if summary.failedPages > 0 {
                    setStatus(id, .failed(L("%d page(s) could not be read and were skipped", summary.failedPages)))
                } else if summary.isOverCap(settings) {
                    // Saved, but the size cap could not be met even at the lowest quality.
                    setStatus(id, .failed(L("Saved, but %@ is still over the %d MB limit at the lowest quality.",
                                            formatBytes(summary.bytes), settings.maxVolumeMB)))
                } else {
                    setStatus(id, .done(summary.url, bytes: summary.bytes))
                }
                doneURLs.append(summary.url)
            } catch is CancellationError {
                setStatus(id, .cancelled)
            } catch {
                setStatus(id, .failed(error.localizedDescription))
            }
        }
    }

    private var doneURLs: [URL] = []

    private func finishBatch(flag: CancelFlag) {
        for (id, _) in pendingJobs { setStatus(id, .cancelled) }
        pendingJobs.removeAll()
        isBatchRunning = false
        cancelFlag = nil

        let members = books.filter { batchMembers.contains($0.id) }
        let failed = members.compactMap { b -> String? in
            if case .failed(let msg) = b.status { return "\(b.displayTitle): \(msg)" }
            return nil
        }
        var msg = flag.isCancelled
            ? L("Export cancelled. %d volume(s) finished before cancelling.", doneURLs.count)
            : L("Saved %d volume(s).", doneURLs.count)
        if !failed.isEmpty { msg += "\n\n" + L("Problems:") + "\n" + failed.joined(separator: "\n") }
        alertMessage = msg
        if !doneURLs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(doneURLs) }
        doneURLs.removeAll()
        batchMembers.removeAll()
    }

    func cancelBatch() {
        cancelFlag?.cancel()
    }
}

extension ProcessingSettings {
    /// Settings that change the processed image (export-only options removed), for preview refreshes.
    var withoutExportOptions: ProcessingSettings {
        var s = self
        s.exportFormat = .cbz
        s.jpegQuality = 0.85
        s.sizePreset = .balanced
        s.maxVolumeMB = 0
        s.fileNaming = .title
        s.concurrentBooks = 2
        s.coverMode = .replace
        s.titleLanguage = .korean
        return s
    }
}
