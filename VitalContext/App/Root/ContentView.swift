import SwiftUI

// The authorized tab bar: Home, Ask, History, Settings. Selection is lifted into state so Home
// can jump the user straight into Ask (optionally prefilling a starter question).
struct ContentView: View {
    enum Tab: Hashable {
        case home, ask, history, settings
    }

    @State private var selection: Tab = .home

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack {
                HomeView(selection: $selection)
            }
            .tabItem { Label("Home", systemImage: "house") }
            .tag(Tab.home)

            NavigationStack {
                ChatView()
            }
            .tabItem { Label("Ask", systemImage: "sparkles") }
            .tag(Tab.ask)

            NavigationStack {
                HistoryView()
            }
            .tabItem { Label("History", systemImage: "clock") }
            .tag(Tab.history)

            NavigationStack {
                SettingsView()
                    .navigationTitle("Settings")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tabItem { Label("Settings", systemImage: "gearshape") }
            .tag(Tab.settings)
        }
        .tint(Theme.Palette.accent)
    }
}

#Preview {
    ContentView()
}
