import Foundation

struct Wallpaper: Identifiable, Codable, Hashable {
    let id: String
    let path: String          // full-resolution image URL
    let thumbs: Thumbs
    let resolution: String
    let category: String

    struct Thumbs: Codable, Hashable {
        let large: String
        let original: String
        let small: String
    }

    var fullURL: URL? { URL(string: path) }
    var thumbURL: URL? { URL(string: thumbs.large) }
}

struct WallpaperResponse: Codable {
    let data: [Wallpaper]
}

enum WallpaperCategory: String, CaseIterable, Identifiable {
    case latest = "Latest"
    case top = "Top"
    case nature = "Nature"
    case anime = "Anime"
    case cars = "Cars"
    case samurai = "Samurai"
    case space = "Space"
    case amoled = "AMOLED"

    var id: String { rawValue }

    var query: String? {
        switch self {
        case .latest, .top: return nil
        case .nature: return "nature mountains"
        case .anime: return "anime"
        case .cars: return "car"
        case .samurai: return "samurai"
        case .space: return "space galaxy"
        case .amoled: return "dark black minimal"
        }
    }

    var sorting: String {
        switch self {
        case .latest: return "date_added"
        case .top: return "toplist"
        default: return "favorites"
        }
    }

    var categories: String {
        self == .anime ? "010" : "111"
    }
}
