import Foundation

// MARK: - Device presets

struct DevicePreset: Identifiable, Hashable {
    /// Screen-size sections of the device menu.
    enum Group: String, CaseIterable {
        case pocket, phone, six, seven, eight, ten, thirteen, tablet, ratio, custom

        var label: String {
            switch self {
            case .pocket: return L("Pocket readers (under 5\")")
            case .phone: return L("Phone-shaped (6.1\")")
            case .six: return L("6\" readers")
            case .seven: return L("6.8–7\" readers")
            case .eight: return L("7.8–8\" readers")
            case .ten: return L("10–11\" readers")
            case .thirteen: return L("13\" readers")
            case .tablet: return L("Tablets")
            case .ratio: return L("Aspect ratios")
            case .custom: return L("Custom size")
            }
        }
    }

    /// Who makes the reader; decides the format it opens best.
    enum Brand {
        case kindle, kobo, supernote, boox, xteink, tablet, other

        var recommendedFormat: ExportFormat? {
            switch self {
            case .kindle: return .kindle
            case .supernote: return .pdf
            case .kobo: return .kepub
            case .boox: return .cbz
            case .xteink: return .xtc
            case .tablet: return .pdf
            case .other: return nil
            }
        }
    }

    let id: String
    /// Menu label: the model line-up, such as "Kobo Clara BW / 2E".
    let name: String
    /// The readers that share this screen, shown under the menu.
    var devices: String = ""
    let width: Int
    let height: Int
    let group: Group
    var brand: Brand = .other
    /// Screen diagonal in inches, where known (decides panel-by-panel reading and text size).
    var inches: Double = 0
    var color = false

    var recommendedFormat: ExportFormat? { brand.recommendedFormat }

    /// Pixels per inch, if the screen size is known.
    var ppi: Double? { inches > 0 ? (Double(width * width + height * height)).squareRoot() / inches : nil }

    /// Narrow screens (under 3 inches wide, such as Xteink readers and BOOX Palma) show a whole
    /// comic page too small to read, so they read panel by panel.
    var isSmallScreen: Bool {
        if let ppi { return Double(min(width, height)) / ppi <= 3.0 }
        return min(width, height) <= 600
    }

    /// Colour screens (tablets, Kindle Colorsoft, Kobo Colour models); the rest are e-ink greys.
    var isColorScreen: Bool { color || group == .tablet }

    /// Menu label: resolution first, then the short device name.
    var menuLabel: String {
        switch group {
        case .custom: return L("Custom size")
        case .ratio: return "\(L(name))  \(width)×\(height)"
        default: return "\(width)×\(height)  ·  \(L(name))"
        }
    }

    var displayName: String {
        group == .custom ? L("Custom size") : "\(L(name))  \(width)×\(height)"
    }

    static let customID = "custom"

    static let all: [DevicePreset] = [
        // Under 5": a whole page is too small, so these read panel by panel.
        .init(id: "xteink-x3", name: "Xteink X3", devices: "Xteink X3 (2026)",
              width: 528, height: 792, group: .pocket, brand: .xteink, inches: 3.7),
        .init(id: "xteink-x4", name: "Xteink X4 / X4 Pro", devices: "Xteink X4, X4 Pro",
              width: 480, height: 800, group: .pocket, brand: .xteink, inches: 4.3),

        // Tall, narrow 6.1" screens: also panel by panel.
        .init(id: "boox-palma", name: "BOOX Palma / Palma 2 / Palma 3", devices: "BOOX Palma, Palma 2, Palma 2 Pro, Palma 3 (2026)",
              width: 824, height: 1648, group: .phone, brand: .boox, inches: 6.13),

        // 6"
        .init(id: "kindle-basic", name: "Kindle (2022, 2024) / Paperwhite 10", devices: "Kindle (2022, 2024), Kindle Paperwhite 10th gen (2018)",
              width: 1072, height: 1448, group: .six, brand: .kindle, inches: 6),
        .init(id: "kobo-clara", name: "Kobo Clara BW / 2E", devices: "Kobo Clara BW, Clara 2E",
              width: 1072, height: 1448, group: .six, brand: .kobo, inches: 6),
        .init(id: "kobo-clara-colour", name: "Kobo Clara Colour", devices: "Kobo Clara Colour",
              width: 1072, height: 1448, group: .six, brand: .kobo, inches: 6, color: true),
        .init(id: "boox-go6", name: "BOOX Go 6 / Poke 5", devices: "BOOX Go 6, Poke 5",
              width: 1072, height: 1448, group: .six, brand: .boox, inches: 6),

        // 6.8–7"
        .init(id: "kindle-pw11", name: "Kindle Paperwhite 11 (2021)", devices: "Kindle Paperwhite 11th gen (2021, 6.8\"), Signature Edition",
              width: 1236, height: 1648, group: .seven, brand: .kindle, inches: 6.8),
        .init(id: "kindle-pw12", name: "Kindle Paperwhite 12 (2024)", devices: "Kindle Paperwhite 12th gen (2024), Signature Edition",
              width: 1272, height: 1696, group: .seven, brand: .kindle, inches: 7),
        .init(id: "kindle-colorsoft", name: "Kindle Colorsoft", devices: "Kindle Colorsoft (2024, 2025)",
              width: 1272, height: 1696, group: .seven, brand: .kindle, inches: 7, color: true),
        .init(id: "kindle-oasis", name: "Kindle Oasis", devices: "Kindle Oasis (2017, 2019)",
              width: 1264, height: 1680, group: .seven, brand: .kindle, inches: 7),
        .init(id: "kobo-libra", name: "Kobo Libra 2 / H2O", devices: "Kobo Libra 2, Libra H2O",
              width: 1264, height: 1680, group: .seven, brand: .kobo, inches: 7),
        .init(id: "kobo-libra-colour", name: "Kobo Libra Colour", devices: "Kobo Libra Colour",
              width: 1264, height: 1680, group: .seven, brand: .kobo, inches: 7, color: true),
        .init(id: "boox-page", name: "BOOX Go 7 / Page / Leaf 2", devices: "BOOX Go 7, Page, Leaf 2",
              width: 1264, height: 1680, group: .seven, brand: .boox, inches: 7),

        // 7.8–8"
        .init(id: "sn-nomad", name: "Supernote Nomad / A6 X", devices: "Supernote Nomad (A6 X2), A6 X",
              width: 1404, height: 1872, group: .eight, brand: .supernote, inches: 7.8),
        .init(id: "kobo-sage", name: "Kobo Sage / Forma", devices: "Kobo Sage, Forma",
              width: 1440, height: 1920, group: .eight, brand: .kobo, inches: 8),

        // 10–11"
        .init(id: "sn-a5x", name: "Supernote A5 X", devices: "Supernote A5 X",
              width: 1404, height: 1872, group: .ten, brand: .supernote, inches: 10.3),
        .init(id: "boox-noteair", name: "BOOX Note Air / Go 10.3", devices: "BOOX Note Air, Go 10.3",
              width: 1404, height: 1872, group: .ten, brand: .boox, inches: 10.3),
        .init(id: "kobo-elipsa", name: "Kobo Elipsa 2E", devices: "Kobo Elipsa 2E",
              width: 1404, height: 1872, group: .ten, brand: .kobo, inches: 10.3),
        .init(id: "kindle-scribe", name: "Kindle Scribe (2022, 2024)", devices: "Kindle Scribe (2022, 2024)",
              width: 1860, height: 2480, group: .ten, brand: .kindle, inches: 10.2),
        .init(id: "sn-manta", name: "Supernote Manta (A5 X2)", devices: "Supernote Manta (A5 X2)",
              width: 1920, height: 2560, group: .ten, brand: .supernote, inches: 10.7),
        .init(id: "kindle-scribe3", name: "Kindle Scribe 3 / Scribe Colorsoft", devices: "Kindle Scribe 3, Scribe Colorsoft (2025)",
              width: 1986, height: 2648, group: .ten, brand: .kindle, inches: 11),

        // 13"
        .init(id: "boox-notemax", name: "BOOX Note Max", devices: "BOOX Note Max",
              width: 2400, height: 3200, group: .thirteen, brand: .boox, inches: 13.3),

        // Tablets
        .init(id: "ipad-11", name: "iPad 11\"", devices: "iPad Air / Pro 11\"",
              width: 1668, height: 2388, group: .tablet, brand: .tablet, inches: 11),
        .init(id: "ipad-13", name: "iPad 13\"", devices: "iPad Air / Pro 13\"",
              width: 2064, height: 2752, group: .tablet, brand: .tablet, inches: 13),

        // Generic aspect ratios
        .init(id: "ratio-3-4", name: "3:4 (most e-ink readers)", width: 1500, height: 2000, group: .ratio),
        .init(id: "ratio-2-3", name: "2:3", width: 1400, height: 2100, group: .ratio),
        .init(id: "ratio-3-5", name: "3:5", width: 960, height: 1600, group: .ratio),
        .init(id: "ratio-9-16", name: "9:16 (phones)", width: 1080, height: 1920, group: .ratio),
        .init(id: "ratio-a4", name: "A4 / B5 (1:1.414)", width: 1414, height: 2000, group: .ratio),

        .init(id: customID, name: "Custom size", width: 1404, height: 1872, group: .custom),
    ]

    /// Ids merged into another entry, so saved settings still find their screen.
    private static let renamed = ["kindle-pw10": "kindle-basic"]

    static func preset(id: String) -> DevicePreset {
        let id = renamed[id] ?? id
        return all.first { $0.id == id } ?? all.first { $0.id == "sn-manta" }!
    }
}

// MARK: - Options

enum ExportFormat: String, CaseIterable, Identifiable, Codable {
    /// kindle = AZW3 written by ComicPress itself; mobi = MOBI made by Amazon's kindlegen (personal build only).
    case cbz, epub, kepub, pdf, kindle, mobi, xtc, folder

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cbz: return "CBZ"
        case .epub: return "EPUB"
        case .kepub: return "Kobo (KEPUB)"
        case .pdf: return "PDF"
        case .kindle: return "Kindle (AZW3)"
        case .mobi: return "MOBI (kindlegen)"
        case .xtc: return "Xteink (XTC)"
        case .folder: return L("JPG folder")
        }
    }

    /// Formats offered in this build. The App Store build has no MOBI format,
    /// because kindlegen cannot run under the strict App Store sandbox.
    /// Its Kindle (AZW3) format is written by ComicPress itself and works everywhere.
    static var available: [ExportFormat] {
        #if APPSTORE
        return allCases.filter { $0 != .mobi }
        #else
        return allCases
        #endif
    }

    /// Formats whose pages must be exactly the screen size (Kindle fixed layout).
    var isKindle: Bool { self == .kindle || self == .mobi }

    /// File extension, or nil when the output is a folder.
    var fileExtension: String? {
        switch self {
        case .cbz: return "cbz"
        case .epub: return "epub"
        case .kepub: return "kepub.epub"
        case .pdf: return "pdf"
        case .kindle: return "azw3"
        case .mobi: return "mobi"
        case .xtc: return "xtc"
        case .folder: return nil
        }
    }
}

enum ReadingDirection: String, CaseIterable, Identifiable, Codable {
    case rtl, ltr
    var id: String { rawValue }
    var label: String { self == .rtl ? L("Right to left (manga)") : L("Left to right (comics, webtoon)") }
}

enum ColorMode: String, CaseIterable, Identifiable, Codable {
    case auto, grayscale, color
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return L("Detect automatically")
        case .grayscale: return L("Grayscale")
        case .color: return L("Keep color")
        }
    }
}

enum FitMode: String, CaseIterable, Identifiable, Codable {
    case fill, pad, fit
    var id: String { rawValue }
    var label: String {
        switch self {
        case .fill: return L("Fill the screen (trim edges slightly)")
        case .pad: return L("Screen size with white margins")
        case .fit: return L("Fit inside the screen (no padding)")
        }
    }
}

/// What to do with a landscape two-page spread.
enum SpreadMode: String, CaseIterable, Identifiable, Codable {
    case split, rotate, both, keep
    var id: String { rawValue }
    var label: String {
        switch self {
        case .split: return L("Split into two pages")
        case .rotate: return L("Rotate to fill the screen")
        case .both: return L("Rotated, then split")
        case .keep: return L("Keep as one page")
        }
    }
}

/// How hard to compress page images. Each step lowers the JPEG quality.
enum SizePreset: String, CaseIterable, Identifiable, Codable {
    case best, balanced, small, smallest, custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .best: return L("Best quality")
        case .balanced: return L("Balanced")
        case .small: return L("Smaller files")
        case .smallest: return L("Smallest files")
        case .custom: return L("Custom JPEG quality")
        }
    }
    /// nil for custom (the JPEG quality slider is used).
    var quality: Double? {
        switch self {
        case .best: return 0.92
        case .balanced: return 0.82
        case .small: return 0.70
        case .smallest: return 0.55
        case .custom: return nil
        }
    }
}

enum CoverMode: String, CaseIterable, Identifiable, Codable {
    case replace, prepend, keep
    var id: String { rawValue }
    var label: String {
        switch self {
        case .replace: return L("Replace the first page")
        case .prepend: return L("Add before the first page")
        case .keep: return L("Don't use online covers")
        }
    }
}

enum FileNaming: String, CaseIterable, Identifiable, Codable {
    case title, seriesVolume, original
    var id: String { rawValue }
    var label: String {
        switch self {
        case .title: return L("Title")
        case .seriesVolume: return L("Series + volume")
        case .original: return L("Original file name")
        }
    }
}

// MARK: - Settings

struct ProcessingSettings: Codable, Equatable {
    var presetID: String = "sn-manta"
    var customWidth: Int = 1404
    var customHeight: Int = 1872
    var fitMode: FitMode = .fill
    var fillMaxTrimPercent: Double = 8
    var allowUpscale: Bool = true

    var deskew: Bool = true
    var autoCrop: Bool = true
    /// The crop also removes slanted scanner borders, page numbers, stamps and dust (ScanCleanup).
    var cleanScanMarks: Bool = true
    var cropMarginPercent: Double = 1.0
    var whiteBalance: Bool = true
    var autoLevels: Bool = true
    var midtoneGamma: Double = 1.15
    var contrast: Double = 1.0
    var clarity: Double = 0.0
    var sharpen: Bool = true
    /// Pages much smaller than the screen are enlarged with the comic AI model (Upscaler).
    var aiUpscale: Bool = true
    var flattenLighting: Bool = true
    var uniformTone: Bool = true

    var colorMode: ColorMode = .auto
    var splitSpreads: Bool = true   // kept for older saved settings; spreadMode is used
    var spreadMode: SpreadMode = .split
    /// Kindle cannot group sideloaded books by series, so the title starts with
    /// "Series 01" and the library sorts the volumes in order.
    var kindleSortTitle: Bool = true
    /// Small screens (Xteink X4): read upright panel by panel (PanelSplitter), so the text is
    /// big enough to read.
    var smallScreenStrips: Bool = true
    /// Before the strips, also show the whole page once. (Renamed from stripOverview in 0.8.3 so
    /// the new default, off, applies: the whole page is too small to read on a 480×800 screen.)
    var stripOverviewPage: Bool = false
    /// Xteink: 4 grey levels (XTCH) instead of black and white (XTC). Text edges stay smooth;
    /// page turns take a little longer.
    var xtcGray: Bool = true
    var readingDirection: ReadingDirection = .rtl

    var exportFormat: ExportFormat = .cbz
    var jpegQuality: Double = 0.85
    var sizePreset: SizePreset = .balanced
    /// Grey levels kept on grayscale pages (0 = all 256). E-ink screens show 16.
    var grayLevels: Int = 0
    /// Largest file per volume in MB (0 = no limit). Quality is lowered page by page to fit.
    var maxVolumeMB: Int = 0
    var fileNaming: FileNaming = .title
    var concurrentBooks: Int = 2
    var coverMode: CoverMode = .replace
    var titleLanguage: TitleLanguage = .korean

    /// The JPEG quality actually used.
    var effectiveQuality: Double { sizePreset.quality ?? jpegQuality }

    /// Short name of the chosen reader, for the convert button caption.
    var deviceName: String {
        presetID == DevicePreset.customID ? "\(targetWidth)×\(targetHeight)"
                                         : L(DevicePreset.preset(id: presetID).name)
    }

    var targetWidth: Int {
        presetID == DevicePreset.customID ? max(100, customWidth) : DevicePreset.preset(id: presetID).width
    }

    /// Screens this small get pages cut into readable strips (when the option is on).
    /// File extension of the output: Xteink's grey version is .xtch.
    var outputExtension: String? {
        exportFormat == .xtc && xtcGray ? "xtch" : exportFormat.fileExtension
    }
    var isSmallScreen: Bool {
        presetID == DevicePreset.customID ? min(targetWidth, targetHeight) <= 600 : DevicePreset.preset(id: presetID).isSmallScreen
    }

    /// Smallest letter height in screen pixels when reading panel by panel: about 1.75 mm,
    /// which is 15 px on the Xteink X4 (217 ppi) and about 21 px on the BOOX Palma (300 ppi).
    var letterTargetPixels: Double {
        guard presetID != DevicePreset.customID, let ppi = DevicePreset.preset(id: presetID).ppi else { return 15 }
        return 15 * ppi / 217
    }

    var targetHeight: Int {
        presetID == DevicePreset.customID ? max(100, customHeight) : DevicePreset.preset(id: presetID).height
    }

    private static let defaultsKey = "ComicPress.settings.v1"

    init() {}

    /// Missing keys (from older versions) fall back to defaults instead of resetting everything.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProcessingSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ fallback: T) -> T { (try? c.decode(T.self, forKey: k)) ?? fallback }
        presetID = v(.presetID, d.presetID)
        customWidth = v(.customWidth, d.customWidth)
        customHeight = v(.customHeight, d.customHeight)
        fitMode = v(.fitMode, d.fitMode)
        fillMaxTrimPercent = v(.fillMaxTrimPercent, d.fillMaxTrimPercent)
        // Settings saved before 0.4 used "fit" by default, which leaves margins on e-readers.
        if !c.contains(.fillMaxTrimPercent) && fitMode == .fit { fitMode = .fill }
        allowUpscale = v(.allowUpscale, d.allowUpscale)
        deskew = v(.deskew, d.deskew)
        autoCrop = v(.autoCrop, d.autoCrop)
        cleanScanMarks = v(.cleanScanMarks, d.cleanScanMarks)
        cropMarginPercent = v(.cropMarginPercent, d.cropMarginPercent)
        whiteBalance = v(.whiteBalance, d.whiteBalance)
        autoLevels = v(.autoLevels, d.autoLevels)
        midtoneGamma = v(.midtoneGamma, d.midtoneGamma)
        contrast = v(.contrast, d.contrast)
        clarity = v(.clarity, d.clarity)
        sharpen = v(.sharpen, d.sharpen)
        aiUpscale = v(.aiUpscale, d.aiUpscale)
        flattenLighting = v(.flattenLighting, d.flattenLighting)
        uniformTone = v(.uniformTone, d.uniformTone)
        colorMode = v(.colorMode, d.colorMode)
        splitSpreads = v(.splitSpreads, d.splitSpreads)
        spreadMode = v(.spreadMode, splitSpreads ? d.spreadMode : .keep)
        kindleSortTitle = v(.kindleSortTitle, d.kindleSortTitle)
        smallScreenStrips = v(.smallScreenStrips, d.smallScreenStrips)
        stripOverviewPage = v(.stripOverviewPage, d.stripOverviewPage)
        xtcGray = v(.xtcGray, d.xtcGray)
        readingDirection = v(.readingDirection, d.readingDirection)
        exportFormat = v(.exportFormat, d.exportFormat)
        // Both builds share one container: a Kindle choice saved by the personal build
        // must not leak into the App Store build, which has no Kindle format.
        if !ExportFormat.available.contains(exportFormat) { exportFormat = d.exportFormat }
        jpegQuality = v(.jpegQuality, d.jpegQuality)
        sizePreset = v(.sizePreset, d.sizePreset)
        // Grey levels are no longer shown in the app (they made JPEGs larger); only the CLI sets them.
        grayLevels = d.grayLevels
        maxVolumeMB = v(.maxVolumeMB, d.maxVolumeMB)
        fileNaming = v(.fileNaming, d.fileNaming)
        concurrentBooks = v(.concurrentBooks, d.concurrentBooks)
        coverMode = v(.coverMode, d.coverMode)
        titleLanguage = v(.titleLanguage, d.titleLanguage)
    }

    static func load() -> ProcessingSettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let s = try? JSONDecoder().decode(ProcessingSettings.self, from: data) else {
            return ProcessingSettings()
        }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
