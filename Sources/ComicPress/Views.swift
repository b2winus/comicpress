import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @State private var dropTargeted = false

    var body: some View {
        NavigationSplitView {
            BookListView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 280, max: 420)
        } detail: {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    PreviewPane()
                    if !model.books.isEmpty {
                        Divider()
                        PageStrip()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                InspectorView()
                    .frame(width: 340)
            }
        }
        .toolbar {
            // One clearly labelled button. Removing (Delete key, right-click) and converting
            // (the button under the settings) live where people look for them.
            ToolbarItem(placement: .primaryAction) {
                Button { model.openPanel() } label: {
                    Label(L("Add Files"), systemImage: "plus").labelStyle(.titleAndIcon)
                }
                .help(L("Import files or folders (⌘O)"))
            }
        }
        // Picking a reader also picks the file type it opens best.
        .onChange(of: model.settings.presetID) { _ in
            let rec = DevicePreset.preset(id: model.settings.presetID).recommendedFormat
            if let rec, ExportFormat.available.contains(rec) { model.settings.exportFormat = rec }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.importURLs(urls)
            return !urls.isEmpty
        } isTargeted: { dropTargeted = $0 }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10]))
                    .background(Color.accentColor.opacity(0.08))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if model.isImporting {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(L("Importing…")) }
                    .padding(10)
                    .background(.regularMaterial, in: Capsule())
                    .padding()
            }
        }
        .alert("ComicPress", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(L("OK"), role: .cancel) {}
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}

// MARK: - Book list (sidebar)

struct BookListView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.books.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text(L("Drop comic files here"))
                    .multilineTextAlignment(.center)
                    .font(.headline)
                Text("PDF · EPUB · CBZ/ZIP · CBR/7Z\nJPG · PNG · WebP · HEIC · " + L("image folders"))
                    .multilineTextAlignment(.center)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button { model.openPanel() } label: { Label(L("Add Files"), systemImage: "plus") }
                    .controlSize(.large)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(selection: $model.selectedBookIDs) {
                Section {
                    ForEach(model.books) { book in
                        BookRow(book: book, coverPage: book.effectivePages(model.settings.coverMode).first)
                    }
                    .onMove { model.moveBooks(from: $0, to: $1) }
                } header: {
                    Text(L("%d volume(s)", model.books.count))
                }
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: UUID.self) { ids in
                Button(L("Convert")) { model.export(ids: model.books.map(\.id).filter { ids.contains($0) }) }
                Divider()
                Button(L("Remove from List")) { model.removeBooks(ids) }
            }
            .onDeleteCommand { model.removeBooks(model.selectedBookIDs) }
        }
    }
}

struct BookRow: View {
    let book: Book
    let coverPage: PageItem?
    @State private var cover: CGImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let cover {
                    Image(decorative: cover, scale: 1).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(width: 34, height: 48)

            VStack(alignment: .leading, spacing: 3) {
                Text(book.displayTitle).lineLimit(1).truncationMode(.middle)
                StatusLine(book: book)
            }
        }
        .padding(.vertical, 2)
        .task(id: coverPage?.id) {
            if let first = coverPage { cover = await ThumbnailCache.shared.thumbnail(for: first) }
        }
    }
}

struct StatusLine: View {
    let book: Book

    var body: some View {
        switch book.status {
        case .idle:
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        case .queued:
            Label(L("Waiting"), systemImage: "clock").font(.caption).foregroundStyle(.secondary)
        case .processing(let done, let total, let bytes):
            HStack(spacing: 6) {
                ProgressView(value: Double(done), total: Double(max(1, total)))
                    .frame(maxWidth: 110)
                Text("\(done)/\(total)").font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                if done > 0 && bytes > 0 {
                    // Projected size of the whole volume from the pages done so far.
                    let estimate = bytes * Int64(total) / Int64(done)
                    Text(L("≈ %@", formatBytes(estimate))).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        .help(L("So far %@", formatBytes(bytes)))
                }
            }
        case .done(let url, let bytes):
            Label(bytes > 0 ? L("Done · %@", formatBytes(bytes)) : L("Done"), systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
                .help(url.path)
        case .failed(let msg):
            Label(L("Problem"), systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange)
                .help(msg)
        case .cancelled:
            Label(L("Cancelled"), systemImage: "xmark.circle").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if !book.metadata.series.isEmpty {
            parts.append(book.metadata.volume.isEmpty ? book.metadata.series
                                                      : "\(book.metadata.series) #\(book.metadata.volume)")
        }
        parts.append(L("%d pages", book.pages.count))
        return parts.joined(separator: " · ")
    }
}

final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, CGImage>()

    init() { cache.countLimit = 800 }

    func thumbnail(for page: PageItem) async -> CGImage? {
        let key = page.id.uuidString as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let source = page.source
        let img = await Task.detached(priority: .utility) { PageLoader.thumbnail(for: source) }.value
        if let img { cache.setObject(img, forKey: key) }
        return img
    }
}

// MARK: - Preview

struct PreviewPane: View {
    @EnvironmentObject var model: AppModel
    @State private var mode: Mode = .sideBySide
    @State private var zoom: CGFloat = 1
    @State private var focus: UnitPoint = .center

    enum Mode: String, CaseIterable, Identifiable {
        case sideBySide, processed, device
        var id: String { rawValue }
        var label: String {
            switch self {
            case .processed: return L("Result")
            case .sideBySide: return L("Before / After")
            case .device: return L("On Device")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker(L("View"), selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
                Spacer()
                // Zoom and page controls mean nothing until a volume is loaded.
                if model.primaryBook != nil {
                    ZoomControl(zoom: $zoom, focus: $focus)
                    if model.isPreviewLoading { ProgressView().controlSize(.small) }
                    Text("\(model.pageIndex + 1) / \(model.previewPages.count)")
                        .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    Button { model.step(-1) } label: { Image(systemName: "chevron.left") }
                        .keyboardShortcut("[", modifiers: [])
                        .help(L("Previous page ( [ )"))
                    Button { model.step(1) } label: { Image(systemName: "chevron.right") }
                        .keyboardShortcut("]", modifiers: [])
                        .help(L("Next page ( ] )"))
                }
            }
            .padding(8)
            Divider()
            content
            if !model.books.isEmpty {
            Divider()
            HStack {
                if let summary = model.processedPreview?.summary {
                    Label(L("What was fixed"), systemImage: "wand.and.stars")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(summary + "\n" + L("Target %d×%d", model.settings.targetWidth, model.settings.targetHeight))
                }
                Spacer()
                if let page = model.previewPageBytes, let volume = model.volumeEstimate {
                    Text(L("Estimated size ≈ %@", formatBytes(volume)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(L("This page %@ · volume ≈ %@", formatBytes(Int64(page)), formatBytes(volume)) + "\n"
                              + L("Estimated from the page shown. Pages with more detail are larger."))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    @ViewBuilder private var content: some View {
        if model.books.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("Get started")).font(.title2.weight(.semibold))
                Label(L("Click Add Files, or drop comic files or folders on the left"), systemImage: "1.circle.fill")
                Label(L("Choose your reading device and file format on the right"), systemImage: "2.circle.fill")
                Label(L("Check the preview, then click Convert"), systemImage: "3.circle.fill")
            }
            .font(.title3)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.selectedPage == nil {
            Text(L("Select a volume on the left"))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if mode == .device {
            DevicePreview(images: model.processedPreview?.images ?? [], settings: model.settings,
                          zoom: $zoom, focus: $focus, spans: resultSpans)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 20) {
                if mode == .sideBySide {
                    panel(L("Original"), model.originalPreview.map { [$0] } ?? [])
                }
                panel(L("Result"), model.processedPreview?.images ?? [],
                      spans: resultSpans)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Which horizontal part of the original page each result image comes from, so that a split
    /// spread zooms to the same spot in the original and in both halves.
    private var resultSpans: [ZoomSpan] {
        guard let r = model.processedPreview else { return [] }
        var spans = Array(repeating: ZoomSpan.whole, count: r.images.count)
        if r.wasSplit, r.stripCount == 0, r.images.count >= 2 {
            let rtl = model.settings.readingDirection == .rtl
            spans[r.images.count - 2] = rtl ? .rightHalf : .leftHalf
            spans[r.images.count - 1] = rtl ? .leftHalf : .rightHalf
        }
        return spans
    }

    private func panel(_ title: String, _ images: [CGImage], spans: [ZoomSpan] = []) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(images.indices, id: \.self) { i in
                    ZoomableImage(image: images[i], zoom: $zoom, focus: $focus,
                                  span: i < spans.count ? spans[i] : .whole)
                        .aspectRatio(CGFloat(images[i].width) / CGFloat(max(images[i].height, 1)),
                                     contentMode: .fit)
                        .background(Color.white)
                        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The result inside a reader-shaped frame at the screen's aspect ratio, in greys on e-ink screens,
/// to judge before converting how a page will look on the device.
struct DevicePreview: View {
    let images: [CGImage]
    let settings: ProcessingSettings
    @Binding var zoom: CGFloat
    @Binding var focus: UnitPoint
    var spans: [ZoomSpan] = []

    private var preset: DevicePreset { DevicePreset.preset(id: settings.presetID) }

    /// Xteink files hold already-dithered pages: show exactly those dots.
    private var shown: [CGImage] {
        guard settings.exportFormat == .xtc else { return images }
        return images.map {
            XTCWriter.simulate($0, width: settings.targetWidth, height: settings.targetHeight,
                               gray: settings.xtcGray) ?? $0
        }
    }

    var body: some View {
        let shown = shown
        VStack(spacing: 8) {
            HStack(spacing: 24) {
                ForEach(shown.indices, id: \.self) { i in
                    screen(shown[i], span: i < spans.count ? spans[i] : .whole)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(settings.exportFormat == .xtc
                 ? L(settings.xtcGray ? "%@ · 4 greys, as the reader shows them" : "%@ · black and white, as the reader shows them",
                     settings.deviceName)
                 : preset.isColorScreen ? settings.deviceName
                                        : L("%@ · shown in e-ink greys", settings.deviceName))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func screen(_ img: CGImage, span: ZoomSpan) -> some View {
        let w = CGFloat(settings.targetWidth), h = CGFloat(settings.targetHeight)
        return ZStack {
            Color(white: 0.96)
            Image(decorative: img, scale: 1)
                .resizable()
                .interpolation(zoom >= 3 ? .none : .high)
                .aspectRatio(contentMode: .fit)
                .saturation(preset.isColorScreen ? 1 : 0)
        }
        .zoomable(zoom: $zoom, focus: $focus, span: span)
        .aspectRatio(w / h, contentMode: .fit)
        .clipped()
        .padding(EdgeInsets(top: 18, leading: 14, bottom: 30, trailing: 14))
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(white: 0.15)))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }
}

struct PageStrip: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if model.primaryBook != nil {
                let pages = model.previewPages
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: true) {
                        LazyHStack(spacing: 6) {
                            ForEach(pages.indices, id: \.self) { i in
                                PageThumb(page: pages[i], selected: i == model.pageIndex)
                                    .id(i)
                                    .onTapGesture { model.pageIndex = i }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                    }
                    .onChange(of: model.pageIndex) { i in
                        withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(i, anchor: .center) }
                    }
                }
            } else {
                Color.clear
            }
        }
        .frame(height: 84)
    }
}

struct PageThumb: View {
    let page: PageItem
    let selected: Bool
    @State private var thumb: CGImage?

    var body: some View {
        Group {
            if let thumb {
                Image(decorative: thumb, scale: 1).resizable().aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: 50, height: 70)
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(selected ? Color.accentColor : .clear, lineWidth: 3))
        .task(id: page.id) { thumb = await ThumbnailCache.shared.thumbnail(for: page) }
    }
}

// MARK: - Inspector

struct InspectorView: View {
    @EnvironmentObject var model: AppModel
    @State private var tab: Tab = .options

    enum Tab: String, CaseIterable, Identifiable {
        case options, metadata
        var id: String { rawValue }
        var label: String { self == .options ? L("Settings") : L("Book Info") }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)
            Divider()
            switch tab {
            case .options: OptionsPanel()
            case .metadata: MetadataPanel()
            }
            Divider()
            BatchBar()
        }
    }
}

struct BatchBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 8) {
            if model.isBatchRunning {
                let p = model.batchProgress
                HStack {
                    Text(L("Converting %d / %d volumes", p.done, p.total)).font(.callout)
                    Spacer()
                    Button(L("Cancel")) { model.cancelBatch() }
                }
                ProgressView(value: Double(p.done), total: Double(max(1, p.total)))
                Text(L("You can keep editing metadata. Changes are written when each volume finishes."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                model.exportAll()
            } label: {
                Text(model.books.count > 1 ? L("Convert All %d Volumes", model.books.count) : L("Convert"))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.books.isEmpty || model.isBatchRunning)
            // Only offered when some, not all, volumes are selected.
            if model.books.count > 1, !model.selectedBookIDs.isEmpty,
               model.selectedBookIDs.count < model.books.count {
                Button(L("Only the %d selected", model.selectedBookIDs.count)) { model.exportSelected() }
                    .buttonStyle(.link)
                    .font(.callout)
                    .disabled(model.isBatchRunning)
            }
            Text(L("Saves as %@ for %@", model.settings.exportFormat.label, model.settings.deviceName))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(12)
    }

}

// MARK: - Options

/// Under the device menu: which readers share this screen, and its size.
struct DeviceCaption: View {
    let preset: DevicePreset

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !preset.devices.isEmpty {
                Text(L("Devices: %@", preset.devices))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(screenLine)
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    private var screenLine: String {
        var parts = [L("Screen %@ pixels", "\(preset.width)×\(preset.height)")]
        if preset.inches > 0 { parts.append(String(format: "%g\"", preset.inches)) }
        if let ppi = preset.ppi { parts.append("\(Int(ppi.rounded())) ppi") }
        return parts.joined(separator: " · ")
    }
}

/// The everyday choices (reader, format, direction, quality) are always visible;
/// everything else sits under "Advanced settings", which starts closed.
struct OptionsPanel: View {
    @EnvironmentObject var model: AppModel
    // Starts closed on every launch so a beginner first sees only the three steps.
    @State private var showAdvanced = false

    private var preset: DevicePreset { DevicePreset.preset(id: model.settings.presetID) }

    var body: some View {
        Form {
            Section(L("1. Reading device")) {
                StackedRow(L("Device")) {
                    Picker(L("Device"), selection: $model.settings.presetID) {
                        ForEach(DevicePreset.Group.allCases, id: \.self) { group in
                            Section(group.label) {
                                ForEach(DevicePreset.all.filter { $0.group == group }) { p in
                                    // Resolution and a short name; the full device list is shown below.
                                    Text(p.menuLabel).tag(p.id)
                                }
                            }
                        }
                    }
                    if model.settings.presetID != DevicePreset.customID {
                        DeviceCaption(preset: preset)
                    }
                }
                if model.settings.presetID == DevicePreset.customID {
                    HStack {
                        TextField(L("Width"), value: $model.settings.customWidth, format: .number)
                        Text("×")
                        TextField(L("Height"), value: $model.settings.customHeight, format: .number)
                    }
                }
                StackedRow(L("Reading direction")) {
                    Picker(L("Reading direction"), selection: $model.settings.readingDirection) {
                        ForEach(ReadingDirection.allCases) { Text($0.label).tag($0) }
                    }
                }
                // Only for small screens such as the Xteink X4 and BOOX Palma.
                if model.settings.isSmallScreen {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(L("Read panel by panel"), isOn: $model.settings.smallScreenStrips)
                        Text(L("Panels are shown upright in reading order. Text recognition finds the lettering: panels share a screen while their text stays readable, a small panel full of text gets a screen of its own, and big panels are never cut. The cover and big pictures without dialogue stay whole."))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.settings.smallScreenStrips {
                        Toggle(L("Show the whole page first"), isOn: $model.settings.stripOverviewPage)
                    }
                }
            }

            Section(L("2. Save as")) {
                StackedRow(L("Format")) {
                    Picker(L("Format"), selection: $model.settings.exportFormat) {
                        ForEach(ExportFormat.available) { f in
                            Text(f == preset.recommendedFormat ? L("%@ (recommended)", f.label) : f.label).tag(f)
                        }
                    }
                }
                // The format follows the device, so the explanation only shows when the
                // user picked something else (or when Kindle tools are missing).
                if model.settings.exportFormat != preset.recommendedFormat
                    || model.settings.exportFormat == .mobi {
                    FormatHint(format: model.settings.exportFormat)
                }
                if model.settings.exportFormat == .xtc {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(L("4 grey levels (smoother, sharper text)"), isOn: $model.settings.xtcGray)
                        Text(L(model.settings.xtcGray
                               ? "Saved as .xtch. Page turns take a moment longer than black and white."
                               : "Black and white only: the fastest page turns, but text edges are rougher."))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else if preset.brand == .xteink {
                    Text(L("On a small reader, pictures in EPUB, CBZ or PDF are decoded by the reader on every new page, so page turns are slow. The Xteink format is ready to show and turns fastest."))
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section(L("3. Quality and size")) {
                Picker(L("Image quality"), selection: $model.settings.sizePreset) {
                    ForEach(SizePreset.allCases) { Text($0.label).tag($0) }
                }
                if model.settings.sizePreset == .custom {
                    LabeledSlider(title: L("JPEG quality"), value: $model.settings.jpegQuality,
                                  range: 0.35...1.0, format: "%.2f")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(L("Enlarge small scans with AI"), isOn: $model.settings.aiUpscale)
                    Text(L("When a page is much smaller than the screen, an AI model made for comics enlarges it so lines and letters stay crisp. Conversion takes longer."))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // A plain disclosure row instead of a DisclosureGroup: inside a grouped
            // Form on macOS 13/14 a DisclosureGroup packs its children into one
            // cramped block (centred sub-headers, no row separators). Real Sections
            // shown below the row keep the normal grouped-form look.
            Section {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { showAdvanced.toggle() }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showAdvanced ? 90 : 0))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Advanced settings"))
                            if !showAdvanced {
                                Text(L("Scan cleanup, tone, page fit and file size limit. The defaults suit most scans."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if showAdvanced { advanced }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var advanced: some View {
        Section(L("Scan cleanup")) {
            Toggle(L("Straighten tilted pages"), isOn: $model.settings.deskew)
            Toggle(L("Crop borders automatically"), isOn: $model.settings.autoCrop)
            if model.settings.autoCrop {
                Toggle(L("Remove page numbers and scan marks"), isOn: $model.settings.cleanScanMarks)
                LabeledSlider(title: L("Margin to keep"), value: $model.settings.cropMarginPercent,
                              range: 0...8, format: "%.1f%%")
            }
            Toggle(L("White balance (fix yellowed paper)"), isOn: $model.settings.whiteBalance)
            Toggle(L("Auto levels (true black and white)"), isOn: $model.settings.autoLevels)
            Toggle(L("Remove scan shadows"), isOn: $model.settings.flattenLighting)
            Toggle(L("Match tone across the whole volume"), isOn: $model.settings.uniformTone)
        }
        Section(L("Tone")) {
            LabeledSlider(title: L("Contrast"), value: $model.settings.contrast,
                          range: 0.5...1.6, format: "%.2f")
            LabeledSlider(title: L("Clarity"), value: $model.settings.clarity,
                          range: 0...1, format: "%.2f")
            LabeledSlider(title: L("Darken midtones"), value: $model.settings.midtoneGamma,
                          range: 0.6...2.0, format: "%.2f")
            Toggle(L("Sharpen"), isOn: $model.settings.sharpen)
        }
        Section(L("Pages")) {
            StackedRow(L("Fit")) {
                Picker(L("Fit"), selection: $model.settings.fitMode) {
                    ForEach(FitMode.allCases) { Text($0.label).tag($0) }
                }
            }
            if model.settings.fitMode == .fill {
                LabeledSlider(title: L("Trim at most"), value: $model.settings.fillMaxTrimPercent,
                              range: 0...15, format: "%.0f%%")
            }
            Toggle(L("Enlarge small images"), isOn: $model.settings.allowUpscale)
            Picker(L("Color"), selection: $model.settings.colorMode) {
                ForEach(ColorMode.allCases) { Text($0.label).tag($0) }
            }
            // Label above the menu: beside it, the long choices ("Rotate to fill the screen")
            // are truncated in the 340pt inspector.
            StackedRow(L("Two-page spreads")) {
                Picker(L("Two-page spreads"), selection: $model.settings.spreadMode) {
                    ForEach(SpreadMode.allCases) { Text($0.label).tag($0) }
                }
            }
        }
        Section(L("File size")) {
            Toggle(L("Limit size per volume"), isOn: Binding(
                get: { model.settings.maxVolumeMB > 0 },
                set: { model.settings.maxVolumeMB = $0 ? 100 : 0 }))
            if model.settings.maxVolumeMB > 0 {
                Stepper(value: $model.settings.maxVolumeMB, in: 10...2000, step: 10) {
                    Text(L("At most %d MB per volume", model.settings.maxVolumeMB))
                }
                Text(L("Pages that would go over the limit are saved at lower quality."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Section(L("Online book info")) {
            KakaoKeyField()
        }
        Section(L("Output")) {
            if model.settings.exportFormat.isKindle {
                Toggle(L("Sort volumes in series order on Kindle"), isOn: $model.settings.kindleSortTitle)
                    .help(L("Kindle does not group copied books by series. The title starts with the series and volume number (“Series 01”) so the library lists them in order."))
            }
            Picker(L("File name"), selection: $model.settings.fileNaming) {
                ForEach(FileNaming.allCases) { Text($0.label).tag($0) }
            }
            Stepper(value: $model.settings.concurrentBooks, in: 1...4) {
                Text(L("Volumes at once: %d", model.settings.concurrentBooks))
            }
            LanguagePicker()
            Button(L("Reset to Defaults")) {
                let keep = model.settings
                var fresh = ProcessingSettings()
                fresh.exportFormat = keep.exportFormat
                fresh.presetID = keep.presetID
                fresh.titleLanguage = keep.titleLanguage
                fresh.readingDirection = keep.readingDirection
                model.settings = fresh
            }
        }
    }
}

/// A setting whose choices are long names: the label sits above and the menu gets the
/// full width of the inspector, so names like "Kindle Paperwhite 11th gen (6.8\")" are not cut off.
struct StackedRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            content
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Which file each reader opens best, and the Kindle tool check.
struct FormatHint: View {
    let format: ExportFormat
    @State private var kindleReady = KindleGen.isAvailable

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch format {
            case .kindle:
                Text(L("AZW3 with Kindle fixed layout: full screen, no margins, shown as a book with its cover. Copy it to the Kindle's documents folder over USB. No extra apps needed."))
            case .mobi:
                if kindleReady {
                    Text(L("MOBI made by Amazon's kindlegen. Use this if a Kindle does not open the AZW3 file."))
                } else {
                    Text(L("Kindle output needs the free Kindle Previewer 3 app from Amazon (it contains kindlegen)."))
                        .foregroundStyle(.orange)
                    HStack {
                        Link(L("Download Kindle Previewer 3"), destination: KindleGen.downloadURL)
                        Button(L("Check Again")) { kindleReady = KindleGen.isAvailable }
                    }
                }
            case .pdf:
                Text(L("Kindle shows PDFs with its own margins. For Kindle, use the Kindle format."))
            case .xtc:
                Text(L("Xteink's own format: pages made ready for the X4 screen, so they turn fastest. Copy it to the reader's SD card."))
            case .kepub:
                Text(L("EPUB for Kobo's fast comic reader. Copy it to the Kobo over USB; it keeps the .kepub.epub ending."))
            case .epub:
                Text(L("For Kobo, BOOX, Supernote and Apple Books. Kindle cannot open EPUB over USB."))
            case .cbz:
                Text(L("For Kobo, BOOX and comic reader apps. Kindle and Supernote cannot open CBZ."))
            case .folder:
                EmptyView()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct LanguagePicker: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Picker(L("Language"), selection: $model.language) {
            ForEach(AppLanguage.allCases) { Text($0.nativeName).tag($0) }
        }
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value)).monospacedDigit().foregroundStyle(.secondary)
            }
            // Hidden label: otherwise a grouped Form reserves a label column and
            // the slider starts a third of the way across the row.
            Slider(value: $value, in: range) { Text(title) }
                .labelsHidden()
        }
    }
}

// MARK: - Metadata

struct MetadataPanel: View {
    @EnvironmentObject var model: AppModel
    @State private var showSearch = false

    var body: some View {
        let selected = model.selectedBooks
        if selected.isEmpty {
            Text(L("Select one or more volumes on the left"))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                OnlineBar(books: selected, showSearch: $showSearch)
                Divider()
                if selected.count == 1, let book = selected.first {
                    SingleMetadataForm(book: book, metadata: model.metadataBinding(for: book.id))
                        .id(book.id)
                } else {
                    MultiMetadataForm(count: selected.count)
                        .id(selected.map(\.id))
                }
            }
            .sheet(isPresented: $showSearch) {
                OnlineSearchSheet(ids: selected.map(\.id), initialQuery: Self.query(for: selected))
                    .environmentObject(model)
            }
        }
    }

    static func query(for books: [Book]) -> String {
        guard let b = books.first else { return "" }
        if !b.metadata.series.isEmpty { return b.metadata.series }
        let g = MetadataReader.guess(fromFileName: b.sourceName)
        return g.series.isEmpty ? b.displayTitle : g.series
    }
}

struct OnlineBar: View {
    @EnvironmentObject var model: AppModel
    let books: [Book]
    @Binding var showSearch: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    showSearch = true
                } label: {
                    Label(L("Find Online…"), systemImage: "globe")
                }
                .disabled(model.onlineStatus != nil)
                Spacer()
                let withCover = books.filter { $0.onlineCover != nil }.count
                if withCover > 0 {
                    Text(L("Online covers: %d", withCover)).font(.caption).foregroundStyle(.secondary)
                    Button(L("Remove")) { model.clearOnlineCover(Set(books.map(\.id))) }
                        .controlSize(.small)
                }
            }
            if let status = model.onlineStatus {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(status).font(.caption).lineLimit(1)
                }
            }
        }
        .padding(10)
    }
}

struct OnlineSearchSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let ids: [UUID]
    let initialQuery: String

    @State private var query = ""
    @State private var source: OnlineSource = .anilist
    @State private var results: [OnlineMatch] = []
    @State private var selection: OnlineMatch.ID?
    @State private var searching = false
    @State private var applying = false
    @State private var error: String?
    @State private var includeCover = true
    @State private var overwrite = false
    @State private var hasKakaoKey = false

    private var selected: OnlineMatch? { results.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Find metadata and covers online")).font(.headline)
            HStack {
                TextField(L("Series or book title"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { search() }
                Picker("", selection: $source) {
                    ForEach(OnlineSource.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: 150)
                Button(L("Search")) { search() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searching)
            }
            Text(source.note + " · " + L("Only your search words are sent."))
                .font(.caption)
                .foregroundStyle(.secondary)
            // The key field shows only until a key is saved; after that it lives in
            // Advanced settings → Online book info.
            if source == .kakao && !hasKakaoKey {
                KakaoKeyField { hasKakaoKey = true; search() }
            }

            ZStack {
                List(results, selection: $selection) { m in
                    MatchRow(match: m, language: model.settings.titleLanguage).tag(m.id)
                }
                if searching { ProgressView() }
                if let error { Text(error).foregroundStyle(.red).padding() }
                if !searching && error == nil && results.isEmpty {
                    Text(L("No results yet")).foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 260)

            Form {
                Picker(L("Title language"), selection: $model.settings.titleLanguage) {
                    ForEach(TitleLanguage.allCases) { Text($0.label).tag($0) }
                }
                Toggle(L("Get covers (per volume when available)"), isOn: $includeCover)
                if includeCover {
                    Picker(L("Online cover"), selection: $model.settings.coverMode) {
                        ForEach(CoverMode.allCases) { Text($0.label).tag($0) }
                    }
                }
                Toggle(L("Overwrite fields that already have a value"), isOn: $overwrite)
            }
            .formStyle(.grouped)
            .frame(height: 190)

            HStack {
                if applying { ProgressView().controlSize(.small); Text(model.onlineStatus ?? "").font(.caption) }
                Spacer()
                Button(L("Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(ids.count > 1 ? L("Apply to %d Volumes", ids.count) : L("Apply")) { apply() }
                    .buttonStyle(.borderedProminent)
                    .disabled(selected == nil || applying)
            }
        }
        .padding(16)
        .frame(width: 680, height: source == .kakao && !hasKakaoKey ? 700 : 640)
        .onAppear {
            query = initialQuery
            hasKakaoKey = !OnlineMetadata.KakaoKey.value.isEmpty
            if Locale.current.language.languageCode?.identifier == "ko" || model.settings.titleLanguage == .korean,
               hasKakaoKey {
                source = .kakao
            }
            if !query.isEmpty { search() }
        }
        .onChange(of: source) { _ in if !query.isEmpty { search() } }
    }

    private func search() {
        let q = query, src = source
        searching = true
        error = nil
        Task {
            do {
                let r = try await OnlineMetadata.search(q, source: src)
                results = r
                selection = r.first?.id
            } catch {
                self.error = error.localizedDescription
                results = []
            }
            searching = false
        }
    }

    private func apply() {
        guard let m = selected else { return }
        applying = true
        Task {
            await model.applyOnline(m, to: ids, includeCover: includeCover, overwrite: overwrite)
            applying = false
            dismiss()
        }
    }
}

/// Kakao REST API key: entered once, then shown only as "saved" with Change / Remove.
struct KakaoKeyField: View {
    var onSaved: () -> Void = {}
    @State private var key = ""
    @State private var saved = !OnlineMetadata.KakaoKey.value.isEmpty
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if saved && !editing {
                HStack {
                    Label(L("Kakao REST API key saved"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Spacer()
                    Button(L("Change")) { key = ""; editing = true }
                    Button(L("Remove")) { OnlineMetadata.KakaoKey.save(""); saved = false }
                }
            } else {
                HStack {
                    SecureField(L("Kakao REST API key"), text: $key)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(save)
                    Button(L("Save"), action: save)
                        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    if editing { Button(L("Cancel")) { editing = false } }
                    Link(L("Get a key"), destination: URL(string: "https://developers.kakao.com/console/app")!)
                        .font(.caption)
                }
                Text(L("Free. Make an app in Kakao Developers and copy its REST API key. It is kept in your keychain."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func save() {
        guard !key.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        OnlineMetadata.KakaoKey.save(key)
        saved = true
        editing = false
        onSaved()
    }
}

struct MatchRow: View {
    let match: OnlineMatch
    let language: TitleLanguage

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AsyncImage(url: match.coverURL) { img in
                img.resizable().aspectRatio(contentMode: .fit)
            } placeholder: {
                Rectangle().fill(.quaternary)
            }
            .frame(width: 44, height: 62)
            VStack(alignment: .leading, spacing: 2) {
                Text(match.title(preferring: language)).font(.headline).lineLimit(1)
                let others = Set(match.titles.values).subtracting([match.title(preferring: language)])
                if !others.isEmpty {
                    Text(others.sorted().prefix(3).joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text([match.writer, match.year, match.publisher, match.source.label].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if !match.summary.isEmpty {
                    Text(match.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

enum MetadataField: String, CaseIterable, Identifiable {
    case title, series, volume, writer, artist, publisher, year, language, genre, summary
    var id: String { rawValue }

    var label: String {
        switch self {
        case .title: return L("Title")
        case .series: return L("Series")
        case .volume: return L("Volume")
        case .writer: return L("Writer")
        case .artist: return L("Artist")
        case .publisher: return L("Publisher")
        case .year: return L("Year")
        case .language: return L("Language")
        case .genre: return L("Genre")
        case .summary: return L("Summary")
        }
    }

    var keyPath: WritableKeyPath<BookMetadata, String> {
        switch self {
        case .title: return \.title
        case .series: return \.series
        case .volume: return \.volume
        case .writer: return \.writer
        case .artist: return \.artist
        case .publisher: return \.publisher
        case .year: return \.year
        case .language: return \.language
        case .genre: return \.genre
        case .summary: return \.summary
        }
    }

    static let shared: [MetadataField] = [.series, .writer, .artist, .publisher, .year, .language, .genre]
}

struct LanguageCodeField: View {
    @Binding var code: String
    static let codes = ["", "ko", "ja", "zh", "en", "fr", "es", "de", "it", "pt"]

    var body: some View {
        Picker(L("Language"), selection: $code) {
            ForEach(Self.codes.contains(code) ? Self.codes : Self.codes + [code], id: \.self) { c in
                Text(c.isEmpty ? "—" : "\(Locale(identifier: L10n.current.localeID).localizedString(forLanguageCode: c) ?? c) (\(c))")
                    .tag(c)
            }
        }
    }
}

struct SingleMetadataForm: View {
    @EnvironmentObject var model: AppModel
    let book: Book
    @Binding var metadata: BookMetadata

    var body: some View {
        Form {
            Section {
                LabeledContent(L("Source"), value: book.sourceURL.lastPathComponent)
                LabeledContent(L("Pages"), value: "\(book.pages.count)")
            }
            Section(L("Book")) {
                TextField(L("Title"), text: $metadata.title, prompt: Text(metadata.effectiveTitle))
                TextField(L("Series"), text: $metadata.series)
                TextField(L("Volume"), text: $metadata.volume)
                TextField(L("Year"), text: $metadata.year)
                LanguageCodeField(code: $metadata.language)
            }
            Section(L("People")) {
                TextField(L("Writer"), text: $metadata.writer)
                TextField(L("Artist"), text: $metadata.artist)
                TextField(L("Publisher"), text: $metadata.publisher)
            }
            Section(L("Description")) {
                TextField(L("Genre"), text: $metadata.genre, prompt: Text(L("Comma separated")))
                TextField(L("Summary"), text: $metadata.summary, axis: .vertical)
                    .lineLimit(3...8)
            }
            Section {
                Button(L("Read Series and Volume from File Name")) { model.guessFromFileNames() }
            } footer: {
                Text(L("Saved into ComicInfo.xml (CBZ), the EPUB package and PDF properties."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct MultiMetadataForm: View {
    @EnvironmentObject var model: AppModel
    let count: Int
    @State private var draft = BookMetadata()
    @State private var touched: Set<MetadataField> = []
    @State private var startNumber = 1

    private func binding(_ f: MetadataField) -> Binding<String> {
        Binding(
            get: { draft[keyPath: f.keyPath] },
            set: { draft[keyPath: f.keyPath] = $0; touched.insert(f) }
        )
    }

    var body: some View {
        Form {
            Section {
                Text(L("%d volumes selected. Fields you fill in here are applied to all of them.", count))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L("Shared fields")) {
                ForEach(MetadataField.shared) { f in
                    if f == .language {
                        LanguageCodeField(code: binding(.language))
                    } else {
                        TextField(f.label, text: binding(f), prompt: Text(placeholder(for: f)))
                    }
                }
                Button(L("Apply to %d Volumes", count)) {
                    for f in touched { model.applyToSelected(f.keyPath, draft[keyPath: f.keyPath]) }
                    touched.removeAll()
                }
                .disabled(touched.isEmpty)
            }
            Section(L("Volume numbers")) {
                Stepper(value: $startNumber, in: 0...999) {
                    Text(L("Start at %d", startNumber))
                }
                Button(L("Number in List Order")) { model.numberSelectedVolumes(startingAt: startNumber) }
                Button(L("Read Series and Volume from File Names")) { model.guessFromFileNames() }
                Text(L("Drag volumes in the list to change their order."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: loadCommonValues)
    }

    /// Pre-fill a field only when every selected volume has the same value.
    private func loadCommonValues() {
        let books = model.selectedBooks
        var d = BookMetadata()
        for f in MetadataField.shared {
            let values = Set(books.map { $0.metadata[keyPath: f.keyPath] })
            if values.count == 1, let v = values.first { d[keyPath: f.keyPath] = v }
        }
        draft = d
        touched = []
    }

    private func placeholder(for f: MetadataField) -> String {
        let values = Set(model.selectedBooks.map { $0.metadata[keyPath: f.keyPath] })
        return values.count > 1 ? L("Multiple values") : ""
    }
}

// MARK: - Settings window (⌘,)

struct PreferencesView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            LanguagePicker()
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .padding()
    }
}

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

// MARK: - Zoom

/// Zoom slider for the preview. All panels share one zoom level and one focus point, so the
/// original and the result show the same part of the page side by side.
struct ZoomControl: View {
    @Binding var zoom: CGFloat
    @Binding var focus: UnitPoint
    static let range: ClosedRange<CGFloat> = 1...8

    var body: some View {
        HStack(spacing: 6) {
            Button { set(zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(.borderless)
                .keyboardShortcut("-", modifiers: .command)
                .help(L("Zoom out (⌘−)"))
            Slider(value: $zoom, in: Self.range)
                .frame(width: 120)
                .help(L("Zoom in to check details. Drag the page to move around."))
            Button { set(zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(.borderless)
                .keyboardShortcut("=", modifiers: .command)
                .help(L("Zoom in (⌘+)"))
            Button { zoom = 1; focus = .center } label: {
                Text(String(format: "%.0f%%", Double(zoom) * 100))
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 44)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("0", modifiers: .command)
            .help(L("Back to whole page (⌘0)"))
        }
        .onChange(of: zoom) { z in if z <= 1.01 { focus = .center } }
    }

    private func set(_ z: CGFloat) {
        zoom = min(max(z, Self.range.lowerBound), Self.range.upperBound)
    }
}

/// The horizontal part of the shared page that one image shows: the whole page, or one half of
/// a spread that was split into two pages.
struct ZoomSpan: Equatable {
    var x0: CGFloat
    var width: CGFloat
    static let whole = ZoomSpan(x0: 0, width: 1)
    static let leftHalf = ZoomSpan(x0: 0, width: 0.5)
    static let rightHalf = ZoomSpan(x0: 0.5, width: 0.5)
}

struct ZoomableImage: View {
    let image: CGImage
    @Binding var zoom: CGFloat
    @Binding var focus: UnitPoint
    var span: ZoomSpan = .whole

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(zoom >= 3 ? .none : .high)
            .zoomable(zoom: $zoom, focus: $focus, span: span)
    }
}

private struct Zoomable: ViewModifier {
    @Binding var zoom: CGFloat
    @Binding var focus: UnitPoint
    var span: ZoomSpan
    @State private var dragStart: UnitPoint?
    @State private var pinchStart: CGFloat?
    @State private var hovering = false
    @State private var size: CGSize = .zero
    @State private var monitor: Any?

    /// The shared focus point in this image's own coordinates.
    private var localFocus: UnitPoint {
        UnitPoint(x: clamp((focus.x - span.x0) / span.width), y: focus.y)
    }

    func body(content: Content) -> some View {
        GeometryReader { geo in
            content
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(zoom, anchor: localFocus)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(drag(in: geo.size))
                .simultaneousGesture(pinch)
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { t in
                    if zoom > 1.01 {
                        zoom = 1; focus = .center
                    } else {
                        let lx = clamp(t.location.x / max(geo.size.width, 1))
                        focus = UnitPoint(x: span.x0 + lx * span.width,
                                          y: clamp(t.location.y / max(geo.size.height, 1)))
                        zoom = 3
                    }
                })
                .onHover { hovering = $0 }
                .onAppear { size = geo.size; installScrollMonitor() }
                .onChange(of: geo.size) { size = $0 }
                .onDisappear { removeScrollMonitor() }
        }
    }

    /// Moves the shared focus by a distance in this view's points.
    private func pan(from start: UnitPoint, dx: CGFloat, dy: CGFloat, in size: CGSize) {
        // With scaleEffect(anchor:), moving the anchor by d moves the content by d·(zoom−1).
        let k = max(zoom - 1, 0.0001)
        focus = UnitPoint(x: clamp(start.x - dx / (max(size.width, 1) * k) * span.width),
                          y: clamp(start.y - dy / (max(size.height, 1) * k)))
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                guard zoom > 1.01 else { return }
                if dragStart == nil { dragStart = focus }
                pan(from: dragStart ?? focus, dx: v.translation.width, dy: v.translation.height, in: size)
            }
            .onEnded { _ in dragStart = nil }
    }

    private var pinch: some Gesture {
        MagnificationGesture()
            .onChanged { m in
                let start = pinchStart ?? zoom
                if pinchStart == nil { pinchStart = zoom }
                zoom = min(max(start * m, ZoomControl.range.lowerBound), ZoomControl.range.upperBound)
            }
            .onEnded { _ in pinchStart = nil }
    }

    /// Trackpad and mouse-wheel scrolling pan the zoomed page (SwiftUI on macOS 13 has no scroll
    /// gesture, so this listens to the window's scroll events while the pointer is over the image).
    private func installScrollMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard hovering, zoom > 1.01 else { return event }
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            pan(from: focus, dx: event.scrollingDeltaX * scale, dy: event.scrollingDeltaY * scale, in: size)
            return nil
        }
    }

    private func removeScrollMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func clamp(_ v: CGFloat) -> CGFloat { min(max(v, 0), 1) }
}

extension View {
    func zoomable(zoom: Binding<CGFloat>, focus: Binding<UnitPoint>, span: ZoomSpan = .whole) -> some View {
        modifier(Zoomable(zoom: zoom, focus: focus, span: span))
    }
}
