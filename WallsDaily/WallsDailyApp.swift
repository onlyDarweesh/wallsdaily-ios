import SwiftUI

@main
struct WallsDailyApp: App {
    @StateObject private var favourites = FavouritesStore()

    init() {
        // Big shared cache so thumbnails/full images downloaded once are
        // reused across screens and app launches instead of re-fetched.
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024,
                                   diskCapacity: 512 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(favourites)
                .preferredColorScheme(.dark)
        }
    }
}
