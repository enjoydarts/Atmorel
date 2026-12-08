import SwiftData
import SwiftUI

@main
struct AtmorelApp: App {
    private let container: ModelContainer
    @State private var services: AppServices
    @State private var preferences: Preferences
    @State private var places: PlaceStore

    init() {
        let memory = ProcessInfo.processInfo.arguments.contains("-uitest")
        let container = Self.makeContainer(inMemory: memory)
        let location = LocationService()
        let paths = PathObserver()
        paths.start()
        self.container = container
        _services = State(initialValue: AppServices(cache: .live(), location: location, paths: paths))
        _preferences = State(initialValue: Preferences())
        _places = State(initialValue: PlaceStore(container: container))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services)
                .environment(services.location)
                .environment(preferences)
                .environment(places)
        }
        .modelContainer(container)
    }

    private static func makeContainer(inMemory: Bool) -> ModelContainer {
        let schema = Schema([SavedPlace.self, SavedSnapshot.self, SavedOverview.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        if let container = try? ModelContainer(for: schema, configurations: configuration) {
            return container
        }
        let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        guard let container = try? ModelContainer(for: schema, configurations: fallback) else {
            fatalError("SwiftData store could not be created")
        }
        return container
    }
}
