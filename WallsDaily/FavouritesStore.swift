import Foundation

@MainActor
final class FavouritesStore: ObservableObject {
    @Published private(set) var items: [Wallpaper] = [] {
        didSet { save() }
    }

    private let key = "favouriteWallpapers"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Wallpaper].self, from: data) {
            items = decoded
        }
    }

    func contains(_ wallpaper: Wallpaper) -> Bool {
        items.contains { $0.id == wallpaper.id }
    }

    func toggle(_ wallpaper: Wallpaper) {
        if contains(wallpaper) {
            items.removeAll { $0.id == wallpaper.id }
        } else {
            items.insert(wallpaper, at: 0)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
