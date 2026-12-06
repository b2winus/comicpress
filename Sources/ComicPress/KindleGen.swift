import Foundation

/// Kindle-native output (MOBI/AZW3 "KF8" with fixed layout) is made by Amazon's kindlegen,
/// which ships inside the free Kindle Previewer 3 app. ComicPress builds a Kindle-flavoured
/// fixed-layout EPUB and hands it to kindlegen, the same approach Kindle Comic Converter uses.
enum KindleGen {
    static let downloadURL = URL(string: "https://www.amazon.com/Kindle-Previewer/b?node=21381691011")!

    private static var realHome: String {
        // Inside the App Sandbox NSHomeDirectory() is the container, so ask the user database.
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }

    static var candidates: [String] {
        let rel = "Kindle Previewer 3.app/Contents/lib/fc/bin/kindlegen"
        return [
            "/Applications/" + rel,
            realHome + "/Applications/" + rel,
            "/opt/homebrew/bin/kindlegen",
            "/usr/local/bin/kindlegen",
        ]
    }

    static var path: String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isAvailable: Bool { path != nil }

    enum KindleGenError: LocalizedError {
        case notInstalled, failed(String)
        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return L("Kindle output needs the free Kindle Previewer 3 app from Amazon (it contains kindlegen).")
            case .failed(let log): return L("kindlegen could not build the book: %@", log)
            }
        }
    }

    /// Converts `epub` and returns the .mobi file written next to it.
    static func convert(epub: URL) throws -> URL {
        guard let tool = path else { throw KindleGenError.notInstalled }
        let outName = epub.deletingPathExtension().lastPathComponent + ".mobi"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = [epub.path, "-dont_append_source", "-c0", "-locale", "en", "-o", outName]
        p.currentDirectoryURL = epub.deletingLastPathComponent()
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = epub.deletingLastPathComponent().appendingPathComponent(outName)
        // Exit code 1 means "built with warnings"; only a missing file is a failure.
        guard FileManager.default.fileExists(atPath: out.path) else {
            let log = String(decoding: data, as: UTF8.self)
                .components(separatedBy: .newlines).filter { $0.contains("Error") }
                .suffix(3).joined(separator: "\n")
            throw KindleGenError.failed(log.isEmpty ? "exit \(p.terminationStatus)" : log)
        }
        return out
    }
}
