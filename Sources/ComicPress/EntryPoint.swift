import SwiftUI
import AppKit

@main
enum Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--convert" {
            exit(CLI.run(Array(args.dropFirst())))
        }
        ComicPressApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        Importer.cleanTemp()
    }
}

struct ComicPressApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("ComicPress") {
            ContentView()
                // Rebuild the view tree when the language changes: segmented and
                // menu pickers otherwise keep showing their old labels.
                .id(model.language)
                .environmentObject(model)
                .environment(\.locale, Locale(identifier: model.language.resolved.localeID))
                .frame(minWidth: 1180, minHeight: 720)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(L("Import…")) { model.openPanel() }
                    .keyboardShortcut("o")
                Button(L("Convert Selected…")) { model.exportSelected() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Button(L("Convert All…")) { model.exportAll() }
                    .keyboardShortcut("e")
            }
        }
        Settings {
            PreferencesView()
                .environmentObject(model)
        }
    }
}

/// Headless mode, handy for batch jobs and testing:
///   ComicPress --convert <files/folders…> --out <dir> [--preset sn-manta] [--format cbz|epub|kepub|pdf|kindle|mobi|xtc|folder] [--no-strips] [--overview] [--bw] [--no-ai]
///                        [--ltr] [--color] [--no-deskew] [--no-crop] [--no-scan-cleanup] [--no-split]
///                        [--naming title|seriesVolume|original] [--title t] [--series s] [--volume n] [--writer w]
///                        [--lang en|ko|ja|zh|fr|es]   (language of messages)
///                        [--fetch anilist|mangadex|kakao|googleBooks] (kakao: KAKAO_REST_API_KEY) [--cover-mode replace|prepend|keep]
///                        [--contrast 1.2] [--clarity 0.5] [--no-flatten] [--no-uniform]
///                        [--size best|balanced|small|smallest] [--quality 0.8] [--gray-levels 16] [--max-mb 100]
enum CLI {
    static func run(_ args: [String]) -> Int32 {
        var inputs: [URL] = []
        var outDir: URL?
        var settings = ProcessingSettings()
        var overrides: [String: String] = [:]
        var fetchSource: OnlineSource?
        var i = 0
        while i < args.count {
            let a = args[i]
            func next() -> String? { i += 1; return i < args.count ? args[i] : nil }
            switch a {
            case "--out": outDir = next().map { URL(fileURLWithPath: $0) }
            case "--preset": settings.presetID = next() ?? settings.presetID
            case "--format":
                let name = next() ?? ""
                guard let f = ExportFormat(rawValue: name), ExportFormat.available.contains(f) else {
                    print("unsupported format: \(name) (available: \(ExportFormat.available.map(\.rawValue).joined(separator: "|")))")
                    return 2
                }
                settings.exportFormat = f
            case "--ltr": settings.readingDirection = .ltr
            case "--color": settings.colorMode = .color
            case "--gray": settings.colorMode = .grayscale
            case "--no-deskew": settings.deskew = false
            case "--no-crop": settings.autoCrop = false
            case "--no-scan-cleanup": settings.cleanScanMarks = false
            case "--no-split": settings.spreadMode = .keep
            case "--spreads": settings.spreadMode = SpreadMode(rawValue: next() ?? "") ?? settings.spreadMode
            case "--no-sort-title": settings.kindleSortTitle = false
            case "--no-strips": settings.smallScreenStrips = false
            case "--no-ai": settings.aiUpscale = false
            case "--no-overview": settings.stripOverviewPage = false
            case "--overview": settings.stripOverviewPage = true
            case "--bw": settings.xtcGray = false
            case "--fit": settings.fitMode = FitMode(rawValue: next() ?? "") ?? settings.fitMode
            case "--max-trim": settings.fillMaxTrimPercent = Double(next() ?? "") ?? settings.fillMaxTrimPercent
            case "--naming": settings.fileNaming = FileNaming(rawValue: next() ?? "") ?? settings.fileNaming
            case "--title", "--series", "--writer", "--volume":
                overrides[String(a.dropFirst(2))] = next() ?? ""
            case "--fetch": fetchSource = OnlineSource(rawValue: next() ?? "")
            case "--cover-mode": settings.coverMode = CoverMode(rawValue: next() ?? "") ?? settings.coverMode
            case "--contrast": settings.contrast = Double(next() ?? "") ?? settings.contrast
            case "--clarity": settings.clarity = Double(next() ?? "") ?? settings.clarity
            case "--no-flatten": settings.flattenLighting = false
            case "--no-uniform": settings.uniformTone = false
            case "--size": settings.sizePreset = SizePreset(rawValue: next() ?? "") ?? settings.sizePreset
            case "--quality":
                settings.sizePreset = .custom
                settings.jpegQuality = Double(next() ?? "") ?? settings.jpegQuality
            case "--gray-levels": settings.grayLevels = Int(next() ?? "") ?? 0
            case "--max-mb": settings.maxVolumeMB = Int(next() ?? "") ?? 0
            case "--lang":
                if let l = AppLanguage(rawValue: next() ?? "") { L10n.current = l.resolved }
            case "--list-presets":
                for p in DevicePreset.all { print("\(p.id)\t\(p.width)x\(p.height)\t\(p.devices.isEmpty ? p.name : p.devices)") }
                return 0
            default: inputs.append(URL(fileURLWithPath: a))
            }
            i += 1
        }
        guard !inputs.isEmpty, let outDir else {
            print("usage: ComicPress --convert <files…> --out <dir> [--preset id] [--format \(ExportFormat.available.map(\.rawValue).joined(separator: "|"))] [--ltr]")
            return 2
        }
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let (books, errors) = Importer.importBooks(from: inputs)
        errors.forEach { print("import failed: \($0)") }
        var status: Int32 = errors.isEmpty ? 0 : 1
        for var book in books {
            if let src = fetchSource {
                let query = book.metadata.series.isEmpty ? book.metadata.effectiveTitle : book.metadata.series
                let volume = book.metadata.volume
                let lang = settings.titleLanguage
                let found: (BookMetadata, URL?)? = blocking {
                    let match: OnlineMatch
                    do {
                        let q = src == .kakao && !volume.isEmpty ? "\(query) \(volume)" : query
                        guard let first = try await OnlineMetadata.search(q, source: src).first else { return nil }
                        match = first
                    } catch {
                        print("  online (\(src.label)): \(error.localizedDescription)")
                        return nil
                    }
                    let meta = OnlineMetadata.apply(match, to: book.metadata, titleLanguage: lang, overwrite: false)
                    var cover: URL?
                    if !src.isEdition, !volume.isEmpty, let md = await OnlineMetadata.mangaDexID(for: match) {
                        cover = await OnlineMetadata.volumeCover(mangaDexID: md, volume: volume, locale: "ko")
                    }
                    var file: URL?
                    if let url = cover ?? match.coverURL { file = try? await OnlineMetadata.downloadCover(url) }
                    print("  online (\(src.label)): \(match.title(preferring: lang)) · cover: \(cover?.absoluteString ?? match.coverURL?.absoluteString ?? "none")")
                    return (meta, file)
                }
                if let f = found {
                    book.metadata = f.0
                    book.setOnlineCover(f.1)
                } else {
                    print("  online (\(src.label)): no match for \(query)")
                }
            }
            var meta = book.metadata
            if let v = overrides["title"] { meta.title = v }
            if let v = overrides["series"] { meta.series = v }
            if let v = overrides["writer"] { meta.writer = v }
            if let v = overrides["volume"] { meta.volume = v }
            print("convert: \(meta.effectiveTitle) [series=\(meta.series) vol=\(meta.volume) writer=\(meta.writer)] (\(book.pages.count) pages)")
            do {
                let s = try Exporter.export(book: book, settings: settings, to: .folder(outDir),
                                            metadata: { meta }, cancel: CancelFlag()) { done, total, bytes in
                    print("  \(done)/\(total)  \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                }
                print("  done: \(s.outputPages) pages, \(s.failedPages) failed, \(s.bytes) bytes → \(s.url.path)")
                if s.failedPages == 0 && s.isOverCap(settings) {
                    print("  warning: over the --max-mb limit at the lowest quality")
                }
            } catch {
                print("  failed: \(error.localizedDescription)")
                status = 1
            }
        }
        Importer.cleanTemp()
        return status
    }

    /// Runs async work from the synchronous command-line path.
    static func blocking<T>(_ work: @escaping () async -> T) -> T {
        let sem = DispatchSemaphore(value: 0)
        var result: T?
        Task.detached {
            result = await work()
            sem.signal()
        }
        sem.wait()
        return result!
    }
}
