import Foundation

/// Fetches fresh, SFW, portrait wallpapers from the free Wallhaven API.
/// No API key and no ads. New wallpapers appear automatically every day
/// because the feed is sorted by date added / daily toplist.
struct WallpaperService {
    static let shared = WallpaperService()

    /// One reused session (connection pooling / keep-alive) instead of
    /// URLSession.shared defaults; API responses may also be cached.
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024,
                                   diskCapacity: 64 * 1024 * 1024)
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    func fetch(category: WallpaperCategory, page: Int = 1, search: String = "") async throws -> [Wallpaper] {
        var components = URLComponents(string: "https://wallhaven.cc/api/v1/search")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "categories", value: category.categories),
            URLQueryItem(name: "purity", value: "100"),            // SFW only
            URLQueryItem(name: "sorting", value: search.isEmpty ? category.sorting : "relevance"),
            URLQueryItem(name: "order", value: "desc"),
            URLQueryItem(name: "atleast", value: "1080x1920"),    // phone quality or better
            URLQueryItem(name: "ratios", value: "portrait"),
            URLQueryItem(name: "page", value: String(page))
        ]
        if category == .top && search.isEmpty {
            items.append(URLQueryItem(name: "topRange", value: "1d"))  // today's top
        }
        let query = search.isEmpty ? category.query : search
        if let query, !query.isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        components.queryItems = items

        var request = URLRequest(url: components.url!)
        request.setValue("WallsDaily/1.0 (iOS)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(WallpaperResponse.self, from: data).data
    }

    /// One wallpaper of the day: same pick all day, new pick tomorrow.
    func wallpaperOfTheDay() async throws -> Wallpaper? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyMMdd"  // Wallhaven seeds are six characters
        let seed = formatter.string(from: Date())

        var components = URLComponents(string: "https://wallhaven.cc/api/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "categories", value: "111"),
            URLQueryItem(name: "purity", value: "100"),
            URLQueryItem(name: "sorting", value: "random"),
            URLQueryItem(name: "seed", value: seed),
            URLQueryItem(name: "atleast", value: "1080x1920"),
            URLQueryItem(name: "ratios", value: "portrait")
        ]
        let (data, _) = try await session.data(from: components.url!)
        return try JSONDecoder().decode(WallpaperResponse.self, from: data).data.first
    }
}
