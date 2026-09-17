import SwiftUI

// The authorized tab bar: Chat, History, Setup.
struct ContentView: View {
    var body: some View {
        TabView {
            NavigationStack {
                ChatView()
            }
            .tabItem { Label("Chat", systemImage: "bubble.left.and.bubble.right") }

            NavigationStack {
                HistoryView()
            }
            .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }

            NavigationStack {
                SetupView()
                    .navigationTitle("Setup")
            }
            .tabItem { Label("Setup", systemImage: "slider.horizontal.3") }
        }
        .tint(Theme.Palette.accent)
    }
}

#Preview {
    ContentView()
}
