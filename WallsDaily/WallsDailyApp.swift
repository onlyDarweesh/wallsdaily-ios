import SwiftUI

@main
struct WallsDailyApp: App {
    @StateObject private var favourites = FavouritesStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(favourites)
                .preferredColorScheme(.dark)
        }
    }
}
