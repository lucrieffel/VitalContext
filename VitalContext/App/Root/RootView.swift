import SwiftUI

// Gates the app on AppStateEnum. AuthViewModel owns every transition. (brief section 4)
struct RootView: View {
    @ObservedObject private var userData = UserData.shared
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel
    @State private var didBootstrap = false

    var body: some View {
        Group {
            if !didBootstrap || userData.appState == .loading {
                LoadingView()
            } else if userData.appState == .authorized {
                ContentView()
            } else {
                UnauthorizedFlow()
            }
        }
        .task {
            guard !didBootstrap else { return }
            await authViewModel.bootstrap()
            didBootstrap = true
            #if canImport(HealthDataKit)
            await AppEnvironment.shared.experimentLogger.flushOutbox()
            #endif
        }
    }
}

private struct LoadingView: View {
    var body: some View {
        ZStack {
            Theme.Palette.background.ignoresSafeArea()
            ProgressView()
                .tint(Theme.Palette.accent)
        }
    }
}

private struct UnauthorizedFlow: View {
    @ObservedObject private var router = AppEnvironment.shared.unauthorizedRouter

    var body: some View {
        NavigationStack(path: $router.path) {
            LoginView()
                .navigationDestination(for: UnAuthorizedRouter.self) { route in
                    switch route {
                    case .login:
                        LoginView()
                    case .register:
                        RegisterView()
                    }
                }
        }
        .tint(Theme.Palette.accent)
    }
}
