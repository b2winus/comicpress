import Foundation
import Security

/// Online sources for manga metadata and covers. All are free; Kakao needs the user's own
/// REST API key. Nothing is sent anywhere unless the user presses a search button.
enum OnlineSource: String, CaseIterable, Identifiable, Codable {
    case anilist, mangadex, kakao, googleBooks
    var id: String { rawValue }
    var label: String {
        switch self {
        case .anilist: return "AniList"
        case .mangadex: return "MangaDex"
        case .kakao: return L("Kakao Books")
        case .googleBooks: return "Google Books"
        }
    }
    /// Sources whose results are single published books (one per volume), not series.
    var isEdition: Bool { self == .kakao || self == .googleBooks }
    var note: String {
        switch self {
        case .anilist: return L("Series info for Japanese, Korean and Chinese comics")
        case .mangadex: return L("Per-volume covers and Korean titles")
        case .kakao: return L("Korean editions: each volume's title, publisher, date and cover")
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
    var isbn = ""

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
    case http(Int), badResponse, kakaoKeyMissing, kakaoKeyRejected
    var errorDescription: String? {
        switch self {
        case .kakaoKeyMissing: return L("Enter your Kakao REST API key first.")
        case .kakaoKeyRejected: return L("Kakao did not accept the REST API key. Check the key in Kakao Developers.")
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
        case .kakao: return try await searchKakao(q)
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

    // MARK: Kakao Books (Daum book search)

    /// The user's Kakao REST API key, kept in the login keychain. The environment variable
    /// KAKAO_REST_API_KEY is used when nothing is saved (command line).
    enum KakaoKey {
        private static let service = "app.comicpress.kakao"
        private static let account = "rest-api-key"
        private static var query: [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: service,
             kSecAttrAccount as String: account]
        }
        static var value: String {
            var q = query
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
               let data = item as? Data, let s = String(data: data, encoding: .utf8), !s.isEmpty {
                return s
            }
            return ProcessInfo.processInfo.environment["KAKAO_REST_API_KEY"] ?? ""
        }
        static func save(_ key: String) {
            let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
            SecItemDelete(query as CFDictionary)
            guard !k.isEmpty else { return }
            var q = query
            q[kSecValueData as String] = Data(k.utf8)
            SecItemAdd(q as CFDictionary, nil)
        }
    }

    private static func searchKakao(_ q: String, size: Int = 30) async throws -> [OnlineMatch] {
        let key = KakaoKey.value
        guard !key.isEmpty else { throw OnlineError.kakaoKeyMissing }
        var c = URLComponents(string: "https://dapi.kakao.com/v3/search/book")!
        c.queryItems = [URLQueryItem(name: "query", value: q),
                        URLQueryItem(name: "size", value: String(size))]
        guard let url = c.url else { throw OnlineError.badResponse }
        var req = URLRequest(url: url)
        req.setValue("KakaoAK \(key)", forHTTPHeaderField: "Authorization")
        let root: Any
        do {
            root = try await json(req)
        } catch OnlineError.http(let code) where code == 401 || code == 403 {
            throw OnlineError.kakaoKeyRejected
        }
        guard let docs = (root as? [String: Any])?["documents"] as? [[String: Any]] else { throw OnlineError.badResponse }
        return docs.compactMap(parseKakao)
    }

    private static func parseKakao(_ d: [String: Any]) -> OnlineMatch? {
        let title = (d["title"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        let isbn = (d["isbn"] as? String ?? "").split(separator: " ").last.map(String.init) ?? ""
        var m = OnlineMatch(id: "kk-\(isbn.isEmpty ? title : isbn)", source: .kakao,
                            titles: ["ko": title, "native": title])
        let authors = d["authors"] as? [String] ?? []
        m.writer = authors.joined(separator: ", ")
        m.publisher = d["publisher"] as? String ?? ""
        m.year = String((d["datetime"] as? String ?? "").prefix(4))
        m.summary = cleanText(d["contents"] as? String ?? "")
        m.language = "ko"
        m.isbn = isbn
        m.coverURL = kakaoFullCover(d["thumbnail"] as? String ?? "")
        return m
    }

    /// Kakao thumbnails are 120×174 resizes of a Daum image named in the `fname` parameter:
    /// use the original instead.
    static func kakaoFullCover(_ thumb: String) -> URL? {
        guard !thumb.isEmpty, let c = URLComponents(string: thumb) else { return nil }
        if let f = c.queryItems?.first(where: { $0.name == "fname" })?.value, !f.isEmpty {
            return URL(string: f.replacingOccurrences(of: "http://", with: "https://"))
        }
        return URL(string: thumb)
    }

    /// "기생수 1(애장판)" → ("기생수 (애장판)", 1): the trailing number moves out, a trailing
    /// edition note in brackets stays part of the series.
    private static func splitEdition(_ title: String) -> (String, Double?) {
        var t = title.trimmingCharacters(in: .whitespaces)
        var note = ""
        if let r = t.range(of: #"\s*[(\[][^()\[\]]*[)\]]\s*$"#, options: .regularExpression) {
            note = String(t[r]).trimmingCharacters(in: .whitespaces)
            t = String(t[..<r.lowerBound])
        }
        var volume: Double?
        if let r = t.range(of: #"[\s.,:]*(제\s*)?\d+(\.\d+)?\s*(권|巻)?$"#, options: .regularExpression) {
            let digits = t[r].replacingOccurrences(of: #"[^\d.]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let rest = String(t[..<r.lowerBound])
            if let v = Double(digits), !rest.trimmingCharacters(in: .whitespaces).isEmpty {
                volume = v
                t = rest
            }
        }
        let series = note.isEmpty ? t : t + " " + note
        return (series.trimmingCharacters(in: .whitespaces), volume)
    }

    /// The series part of an edition title: "기생수 애장판 3" → "기생수 애장판".
    static func editionSeries(_ title: String) -> String { splitEdition(title).0 }

    /// Volume number at the end of an edition title, if any.
    static func editionVolume(_ title: String) -> Double? { splitEdition(title).1 }

    /// The same edition as `match` (same series title and publisher) for another volume.
    static func kakaoVolume(like match: OnlineMatch, volume: String) async -> OnlineMatch? {
        guard let want = Double(volume.trimmingCharacters(in: .whitespaces)) else { return nil }
        let base = editionSeries(match.titles["ko"] ?? "")
        guard !base.isEmpty else { return nil }
        if editionVolume(match.titles["ko"] ?? "") == want { return match }
        let fmt = want == want.rounded() ? String(Int(want)) : String(want)
        guard let results = try? await searchKakao("\(base) \(fmt)", size: 50) else { return nil }
        let sameVolume = results.filter { editionVolume($0.titles["ko"] ?? "") == want }
        return sameVolume.first { editionSeries($0.titles["ko"] ?? "") == base && $0.publisher == match.publisher }
            ?? sameVolume.first { editionSeries($0.titles["ko"] ?? "") == base }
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
        if match.source == .kakao {
            // One printed volume: its own title, plus the series name without the number.
            set(\.title, seriesTitle)
            set(\.series, editionSeries(seriesTitle))
            if let v = editionVolume(seriesTitle) {
                set(\.volume, v == v.rounded() ? String(Int(v)) : String(v))
            }
            set(\.year, match.year)
        } else if match.source == .googleBooks {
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
