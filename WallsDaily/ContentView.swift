import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Today", systemImage: "sparkles") }
            LiveView()
                .tabItem { Label("Live", systemImage: "play.circle.fill") }
            FavouritesView()
                .tabItem { Label("Favourites", systemImage: "heart.fill") }
        }
        .tint(.red)
    }
}

// MARK: - Home: daily feed, categories, search

struct HomeView: View {
    @State private var category: WallpaperCategory = .latest
    @State private var wallpapers: [Wallpaper] = []
    @State private var dailyPick: Wallpaper?
    @State private var searchText = ""
    @State private var page = 1
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let columns = [GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let dailyPick {
                        NavigationLink(value: dailyPick) {
                            DailyPickCard(wallpaper: dailyPick)
                        }
                        .buttonStyle(.plain)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(WallpaperCategory.allCases) { item in
                                Button(item.rawValue) {
                                    category = item
                                    Task { await reload() }
                                }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(category == item ? Color.red : Color.white.opacity(0.12),
                                            in: Capsule())
                                .foregroundStyle(.white)
                            }
                        }
                    }

                    if let errorMessage {
                        VStack(spacing: 10) {
                            Text(errorMessage).multilineTextAlignment(.center)
                            Button("Try again") { Task { await reload() } }
                                .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                    } else if wallpapers.isEmpty && isLoading {
                        ProgressView("Loading today's wallpapers…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 50)
                    } else {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(wallpapers) { wallpaper in
                                NavigationLink(value: wallpaper) {
                                    WallpaperThumbnail(wallpaper: wallpaper)
                                }
                                .buttonStyle(.plain)
                                .onAppear {
                                    if wallpaper.id == wallpapers.last?.id {
                                        Task { await loadMore() }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("WallsDaily")
            .searchable(text: $searchText, prompt: "Search wallpapers")
            .onSubmit(of: .search) { Task { await reload() } }
            .refreshable { await reload() }
            .navigationDestination(for: Wallpaper.self) { wallpaper in
                WallpaperDetailView(wallpaper: wallpaper)
            }
            .task {
                dailyPick = try? await WallpaperService.shared.wallpaperOfTheDay()
                await reload()
            }
        }
    }

    private func reload() async {
        page = 1
        isLoading = true
        errorMessage = nil
        do {
            wallpapers = try await WallpaperService.shared.fetch(
                category: category, page: 1, search: searchText)
            if wallpapers.isEmpty {
                errorMessage = "No wallpapers found. Try another search."
            }
        } catch {
            errorMessage = "Could not load wallpapers. Check your internet and try again."
        }
        isLoading = false
    }

    private func loadMore() async {
        guard !isLoading else { return }
        isLoading = true
        page += 1
        if let more = try? await WallpaperService.shared.fetch(
            category: category, page: page, search: searchText) {
            let known = Set(wallpapers.map(\.id))
            wallpapers.append(contentsOf: more.filter { !known.contains($0.id) })
        }
        isLoading = false
    }
}

struct DailyPickCard: View {
    let wallpaper: Wallpaper
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            AsyncImage(url: wallpaper.thumbURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.1)
            }
            .frame(height: 230)
            .clipped()

            LinearGradient(colors: [.clear, .black.opacity(0.75)],
                           startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text("WALLPAPER OF THE DAY")
                    .font(.caption.weight(.bold)).foregroundStyle(.red)
                Text("New pick every day, automatically")
                    .font(.headline).foregroundStyle(.white)
            }
            .padding()
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }
}

struct WallpaperThumbnail: View {
    let wallpaper: Wallpaper
    var body: some View {
        AsyncImage(url: wallpaper.thumbURL) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                Color.white.opacity(0.08)
                ProgressView()
            }
        }
        .aspectRatio(9 / 16, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .clipped()
    }
}

// MARK: - Detail

struct WallpaperDetailView: View {
    let wallpaper: Wallpaper
    @EnvironmentObject private var favourites: FavouritesStore
    @State private var status: String?
    @State private var isSaving = false

    var body: some View {
        ZStack(alignment: .bottom) {
            AsyncImage(url: wallpaper.fullURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    AsyncImage(url: wallpaper.thumbURL) { $0.resizable().scaledToFill() }
                        placeholder: { Color.black }
                    ProgressView().tint(.white)
                }
            }
            .ignoresSafeArea()

            VStack(spacing: 10) {
                if let status {
                    Text(status)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.65), in: Capsule())
                }
                HStack(spacing: 12) {
                    Button {
                        favourites.toggle(wallpaper)
                    } label: {
                        Image(systemName: favourites.contains(wallpaper) ? "heart.fill" : "heart")
                            .frame(width: 52, height: 52)
                            .background(.black.opacity(0.55), in: Circle())
                    }

                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            if isSaving { ProgressView().tint(.white) }
                            Text(isSaving ? "Saving…" : "Save wallpaper")
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.red, in: Capsule())
                    }
                    .disabled(isSaving)

                    if let url = wallpaper.fullURL {
                        ShareLink(item: url) {
                            Image(systemName: "square.and.arrow.up")
                                .frame(width: 52, height: 52)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                    }
                }
                .foregroundStyle(.white)
                Text("\(wallpaper.resolution) · After saving: Settings > Wallpaper > Add New Wallpaper > Photos")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
            .padding()
            .background(LinearGradient(colors: [.clear, .black.opacity(0.8)],
                                       startPoint: .top, endPoint: .bottom))
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save() async {
        guard let url = wallpaper.fullURL else { return }
        isSaving = true
        do {
            try await PhotoSaver.saveImage(from: url)
            status = "Saved to Photos ✓"
        } catch {
            status = error.localizedDescription
        }
        isSaving = false
    }
}

// MARK: - Live wallpapers

struct LiveView: View {
    private let columns = [GridItem(.flexible(), spacing: 12),
                           GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Animated live wallpapers, made by the app. Save one as a Live Photo, then set it on your Lock Screen — it moves when you press and hold.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(LiveScene.all) { scene in
                            NavigationLink {
                                LiveDetailView(scene: scene)
                            } label: {
                                VStack(spacing: 8) {
                                    AnimatedSceneView(scene: scene)
                                        .aspectRatio(9 / 16, contentMode: .fill)
                                        .clipShape(RoundedRectangle(cornerRadius: 16))
                                    Text(scene.name).font(.subheadline.weight(.semibold))
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Live Wallpapers")
        }
    }
}

struct LiveDetailView: View {
    let scene: LiveScene
    @State private var status: String?
    @State private var isSaving = false

    var body: some View {
        ZStack(alignment: .bottom) {
            AnimatedSceneView(scene: scene)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                if let status {
                    Text(status)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.65), in: Capsule())
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                }
                Button {
                    Task { await saveLivePhoto() }
                } label: {
                    HStack {
                        if isSaving { ProgressView().tint(.white) }
                        Text(isSaving ? "Creating Live Photo…" : "Save as Live Photo")
                            .fontWeight(.bold)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.red, in: Capsule())
                    .foregroundStyle(.white)
                }
                .disabled(isSaving)

                Text("Then: Settings > Wallpaper > Add New Wallpaper > Photos, pick it, and make sure Live Photo is on.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.9))
                    .multilineTextAlignment(.center)
            }
            .padding()
            .background(LinearGradient(colors: [.clear, .black.opacity(0.8)],
                                       startPoint: .top, endPoint: .bottom))
        }
        .navigationTitle(scene.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func saveLivePhoto() async {
        isSaving = true
        do {
            let files = try await LivePhotoExporter.export(scene: scene)
            try await PhotoSaver.saveLivePhoto(imageURL: files.image, videoURL: files.video)
            status = "Live Photo saved to Photos ✓"
        } catch {
            status = "Could not save: \(error.localizedDescription)"
        }
        isSaving = false
    }
}

// MARK: - Favourites

struct FavouritesView: View {
    @EnvironmentObject private var favourites: FavouritesStore
    private let columns = [GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            Group {
                if favourites.items.isEmpty {
                    ContentUnavailableView("No favourites yet",
                                           systemImage: "heart",
                                           description: Text("Tap the heart on any wallpaper and it will live here."))
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(favourites.items) { wallpaper in
                                NavigationLink(value: wallpaper) {
                                    WallpaperThumbnail(wallpaper: wallpaper)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Favourites")
            .navigationDestination(for: Wallpaper.self) { wallpaper in
                WallpaperDetailView(wallpaper: wallpaper)
            }
        }
    }
}
