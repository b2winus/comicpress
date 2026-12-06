import Foundation

/// Free, key-less sources for manga metadata and covers.
/// Nothing is sent anywhere unless the user presses a search button.
enum OnlineSource: String, CaseIterable, Identifiable, Codable {
    case anilist, mangadex, googleBooks
    var id: String { rawValue }
    var label: String {
        switch self {
        case .anilist: return "AniList"
        case .mangadex: return "MangaDex"
        case .googleBooks: return "Google Books"
        }
    }
    var note: String {
        switch self {
        case .anilist: return L("Series info for Japanese, Korean and Chinese comics")
        case .mangadex: return L("Per-volume covers and Korean titles")
        case .googleBooks: return L("Published editions: publisher and year")
        }
    }
}

enum TitleLanguage: String, CaseIterable, Identifiable, Codable {
    case korean, english, original, romaji
    var id: String { rawValue }
    var label: String {
        switch self {
        case .korean: return L("Korean")
        case .english: return L("English")
        case .original: return L("Original (Japanese etc.)")
        case .romaji: return L("Romanized")
        }
    }
}

struct OnlineMatch: Identifiable, Hashable {
    let id: String
    let source: OnlineSource
    /// Keys: "ko", "en", "native", "romaji", plus other language codes.
    var titles: [String: String]
    var writer = ""
    var artist = ""
    var publisher = ""
    var year = ""
    var genres: [String] = []
    var summary = ""
    var language = ""
    var coverURL: URL?
    var anilistID: Int?
    var mangadexID: String?

    func title(preferring lang: TitleLanguage) -> String {
        let order: [String]
        switch lang {
        case .korean: order = ["ko", "en", "native", "romaji"]
        case .english: order = ["en", "romaji", "native", "ko"]
        case .original: order = ["native", "ja", "romaji", "en"]
        case .romaji: order = ["romaji", "ja-ro", "en", "native"]
        }
        for k in order { if let t = titles[k], !t.isEmpty { return t } }
        return titles.values.first ?? ""
    }
}

enum OnlineError: LocalizedError {
    case http(Int), badResponse
    var errorDescription: String? {
        switch self {
        case .http(let code): return L("The server answered with error %d", code)
        case .badResponse: return L("Unexpected answer from the server")
        }
    }
}

enum OnlineMetadata {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": "ComicPress/0.7 (macOS)"]
        return URLSession(configuration: c)
    }()

    static func search(_ query: String, source: OnlineSource) async throws -> [OnlineMatch] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        switch source {
        case .anilist: return try await searchAniList(q)
        case .mangadex: return try await searchMangaDex(q)
        case .googleBooks: return try await searchGoogleBooks(q)
        }
    }

    private static func json(_ request: URLRequest) async throws -> Any {
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw OnlineError.http(http.statusCode)
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    private static func get(_ base: String, _ items: [URLQueryItem]) async throws -> Any {
        var c = URLComponents(string: base)!
        c.queryItems = items
        guard let url = c.url else { throw OnlineError.badResponse }
        return try await json(URLRequest(url: url))
    }

    // MARK: AniList (GraphQL)

    private static func searchAniList(_ q: String) async throws -> [OnlineMatch] {
        let query = """
        query ($search: String) {
          Page(perPage: 12) {
            media(search: $search, type: MANGA, sort: SEARCH_MATCH) {
              id countryOfOrigin
              title { romaji english native }
              synonyms
              startDate { year }
              genres
              description(asHtml: false)
              coverImage { extraLarge large }
              staff(perPage: 8) { edges { role node { name { full native } } } }
            }
          }
        }
        """
        var req = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": ["search": q]])
        guard let root = try await json(req) as? [String: Any],
              let data = root["data"] as? [String: Any],
              let page = data["Page"] as? [String: Any],
              let media = page["media"] as? [[String: Any]] else { throw OnlineError.badResponse }

        return media.compactMap { m in
            guard let id = m["id"] as? Int else { return nil }
            let t = m["title"] as? [String: Any] ?? [:]
            var titles: [String: String] = [:]
            if let v = t["romaji"] as? String { titles["romaji"] = v }
            if let v = t["english"] as? String { titles["en"] = v }
            if let v = t["native"] as? String { titles["native"] = v }
            for syn in m["synonyms"] as? [String] ?? [] where titles["ko"] == nil && containsHangul(syn) {
                titles["ko"] = syn
            }
            let country = m["countryOfOrigin"] as? String ?? ""
            if country == "KR", let n = titles["native"] { titles["ko"] = titles["ko"] ?? n }
            var match = OnlineMatch(id: "al-\(id)", source: .anilist, titles: titles)
            match.anilistID = id
            if let y = (m["startDate"] as? [String: Any])?["year"] as? Int { match.year = String(y) }
            match.genres = m["genres"] as? [String] ?? []
            match.summary = cleanText(m["description"] as? String ?? "")
            match.language = ["JP": "ja", "KR": "ko", "CN": "zh", "TW": "zh"][country] ?? ""
            let cover = m["coverImage"] as? [String: Any]
            match.coverURL = (cover?["extraLarge"] as? String ?? cover?["large"] as? String).flatMap { URL(string: $0) }
            let edges = (m["staff"] as? [String: Any])?["edges"] as? [[String: Any]] ?? []
            var story: [String] = [], art: [String] = []
            for e in edges {
                let role = (e["role"] as? String ?? "").lowercased()
                let name = ((e["node"] as? [String: Any])?["name"] as? [String: Any])?["full"] as? String ?? ""
                guard !name.isEmpty else { continue }
                if role.contains("story") && !story.contains(name) { story.append(name) }
                if role.contains("art") && !art.contains(name) { art.append(name) }
            }
            match.writer = story.joined(separator: ", ")
            match.artist = art.joined(separator: ", ")
            return match
        }
    }

    // MARK: MangaDex

    private static func searchMangaDex(_ q: String) async throws -> [OnlineMatch] {
        let root = try await get("https://api.mangadex.org/manga", [
            URLQueryItem(name: "title", value: q),
            URLQueryItem(name: "limit", value: "12"),
            URLQueryItem(name: "includes[]", value: "cover_art"),
            URLQueryItem(name: "includes[]", value: "author"),
            URLQueryItem(name: "includes[]", value: "artist"),
            URLQueryItem(name: "contentRating[]", value: "safe"),
            URLQueryItem(name: "contentRating[]", value: "suggestive"),
            URLQueryItem(name: "order[relevance]", value: "desc"),
        ])
        guard let items = (root as? [String: Any])?["data"] as? [[String: Any]] else { throw OnlineError.badResponse }
        return items.compactMap(parseMangaDex)
    }

    private static func parseMangaDex(_ item: [String: Any]) -> OnlineMatch? {
        guard let id = item["id"] as? String, let a = item["attributes"] as? [String: Any] else { return nil }
        var titles: [String: String] = [:]
        for (k, v) in a["title"] as? [String: String] ?? [:] { titles[k] = v }
        for alt in a["altTitles"] as? [[String: String]] ?? [] {
            for (k, v) in alt where titles[k] == nil { titles[k] = v }
        }
        let original = a["originalLanguage"] as? String ?? ""
        if titles["native"] == nil, let n = titles[original] { titles["native"] = n }
        if titles["romaji"] == nil, let r = titles["\(original)-ro"] { titles["romaji"] = r }
        var m = OnlineMatch(id: "md-\(id)", source: .mangadex, titles: titles)
        m.mangadexID = id
        if let y = a["year"] as? Int { m.year = String(y) }
        let desc = a["description"] as? [String: String] ?? [:]
        m.summary = cleanText(desc["ko"] ?? desc["en"] ?? desc.values.first ?? "")
        m.language = original
        m.genres = (a["tags"] as? [[String: Any]] ?? []).compactMap { tag in
            guard let ta = tag["attributes"] as? [String: Any], ta["group"] as? String == "genre" else { return nil }
            return (ta["name"] as? [String: String])?["en"]
        }
        if let links = a["links"] as? [String: Any], let al = links["al"] as? String { m.anilistID = Int(al) }
        var authors: [String] = [], artists: [String] = []
        for rel in item["relationships"] as? [[String: Any]] ?? [] {
            let type = rel["type"] as? String
            let ra = rel["attributes"] as? [String: Any]
            if type == "author", let n = ra?["name"] as? String { authors.append(n) }
            if type == "artist", let n = ra?["name"] as? String { artists.append(n) }
            if type == "cover_art", let file = ra?["fileName"] as? String {
                m.coverURL = URL(string: "https://uploads.mangadex.org/covers/\(id)/\(file)")
            }
        }
        m.writer = authors.joined(separator: ", ")
        m.artist = artists.joined(separator: ", ")
        return m
    }

    /// Finds the MangaDex series for a match from any source (by AniList link or title).
    static func mangaDexID(for match: OnlineMatch) async -> String? {
        if let id = match.mangadexID { return id }
        let query = match.titles["romaji"] ?? match.titles["en"] ?? match.titles["native"] ?? match.titles.values.first ?? ""
        guard let results = try? await searchMangaDex(query), !results.isEmpty else { return nil }
        if let al = match.anilistID, let hit = results.first(where: { $0.anilistID == al }) { return hit.mangadexID }
        return results.first?.mangadexID
    }

    /// Cover of a specific volume. Prefers the edition in `locale` (e.g. "ko"), then Japanese, then any.
    static func volumeCover(mangaDexID id: String, volume: String, locale: String) async -> URL? {
        func normalized(_ v: String) -> String {
            if let d = Double(v), d == d.rounded() { return String(Int(d)) }
            return v
        }
        let want = normalized(volume)
        // Long series have more than 100 covers (one per volume and edition): page through them.
        var candidates: [[String: Any]] = []
        var offset = 0
        while offset < 1000 {
            guard let root = try? await get("https://api.mangadex.org/cover", [
                URLQueryItem(name: "manga[]", value: id),
                URLQueryItem(name: "limit", value: "100"),
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "order[volume]", value: "asc"),
            ]) as? [String: Any], let items = root["data"] as? [[String: Any]] else { break }
            candidates += items.compactMap { $0["attributes"] as? [String: Any] }
                .filter { normalized($0["volume"] as? String ?? "") == want }
            offset += items.count
            let total = root["total"] as? Int ?? 0
            if items.isEmpty || offset >= total { break }
            // Sorted by volume: once past the wanted volume, stop.
            if let w = Double(want), let last = Double(items.last?["attributes"]
                .flatMap { ($0 as? [String: Any])?["volume"] as? String } ?? ""), last > w { break }
        }
        let preferred = candidates.first { $0["locale"] as? String == locale }
            ?? candidates.first { $0["locale"] as? String == "ja" }
            ?? candidates.first
        guard let file = preferred?["fileName"] as? String else { return nil }
        return URL(string: "https://uploads.mangadex.org/covers/\(id)/\(file)")
    }

    // MARK: Google Books

    private static func searchGoogleBooks(_ q: String) async throws -> [OnlineMatch] {
        let root = try await get("https://www.googleapis.com/books/v1/volumes", [
            URLQueryItem(name: "q", value: q),
            URLQueryItem(name: "maxResults", value: "20"),
            URLQueryItem(name: "printType", value: "books"),
        ])
        let items = (root as? [String: Any])?["items"] as? [[String: Any]] ?? []
        return items.compactMap { item in
            guard let id = item["id"] as? String, let v = item["volumeInfo"] as? [String: Any] else { return nil }
            var title = v["title"] as? String ?? ""
            if let sub = v["subtitle"] as? String, !sub.isEmpty { title += " " + sub }
            let lang = v["language"] as? String ?? ""
            var titles = ["native": title]
            if !lang.isEmpty { titles[lang] = title }
            var m = OnlineMatch(id: "gb-\(id)", source: .googleBooks, titles: titles)
            let authors = v["authors"] as? [String] ?? []
            m.writer = authors.joined(separator: ", ")
            m.publisher = v["publisher"] as? String ?? ""
            m.year = String((v["publishedDate"] as? String ?? "").prefix(4))
            m.summary = cleanText(v["description"] as? String ?? "")
            m.genres = v["categories"] as? [String] ?? []
            m.language = lang
            if let links = v["imageLinks"] as? [String: String],
               let s = links["extraLarge"] ?? links["large"] ?? links["medium"] ?? links["thumbnail"] {
                m.coverURL = URL(string: s.replacingOccurrences(of: "http://", with: "https://")
                    .replacingOccurrences(of: "&edge=curl", with: ""))
            }
            return m
        }
    }

    // MARK: Covers

    /// Downloads an image to the app's temp folder and returns the local file.
    static func downloadCover(_ url: URL) async throws -> URL {
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw OnlineError.http(http.statusCode)
        }
        let dir = Importer.tempRoot.appendingPathComponent("covers", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = ["jpg", "jpeg", "png", "webp"].contains(url.pathExtension.lowercased()) ? url.pathExtension : "jpg"
        let file = dir.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try data.write(to: file)
        return file
    }

    // MARK: Helpers

    static func containsHangul(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) }
    }

    static func cleanText(_ s: String) -> String {
        s.replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: #"[ \t]*\n[ \t]*"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Builds metadata from a match; volume-specific fields stay as they are.
    static func apply(_ match: OnlineMatch, to m: BookMetadata, titleLanguage: TitleLanguage,
                      overwrite: Bool) -> BookMetadata {
        var out = m
        func set(_ kp: WritableKeyPath<BookMetadata, String>, _ v: String) {
            guard !v.isEmpty else { return }
            if overwrite || out[keyPath: kp].isEmpty { out[keyPath: kp] = v }
        }
        let seriesTitle = match.title(preferring: titleLanguage)
        if match.source == .googleBooks {
            set(\.title, seriesTitle)
            set(\.year, match.year)
        } else {
            set(\.series, seriesTitle)
            if out.year.isEmpty { out.year = match.year }
        }
        set(\.writer, match.writer)
        set(\.artist, match.artist)
        set(\.publisher, match.publisher)
        set(\.genre, match.genres.prefix(6).joined(separator: ", "))
        set(\.summary, match.summary)
        set(\.language, match.language)
        return out
    }
}
