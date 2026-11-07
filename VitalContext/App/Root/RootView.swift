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
            } else if userData.appState == .locked {
                LockedView()
            } else {
                UnauthorizedFlow()
            }
        }
        .alert("Enable \(authViewModel.biometryLabel)?", isPresented: $authViewModel.biometricEnrollmentOffer) {
            Button("Enable") { authViewModel.enableBiometrics() }
            Button("Not Now", role: .cancel) { authViewModel.declineBiometrics() }
        } message: {
            Text("Use \(authViewModel.biometryLabel) to unlock VitalContext next time instead of signing in again.")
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

// Shown when a persisted session is gated behind Face ID / Touch ID. (Face ID login)
private struct LockedView: View {
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel

    var body: some View {
        ZStack {
            Theme.Palette.background.ignoresSafeArea()
            VStack(spacing: Theme.Spacing.md) {
                Image(systemName: "lock.shield.fill")
                    .font(Theme.largeTitle)
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text("VitalContext is locked")
                    .font(Theme.title)
                    .foregroundStyle(Theme.Palette.primaryText)
                Text("Unlock with \(authViewModel.biometryLabel) to continue.")
                    .font(Theme.callout)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, Theme.Spacing.sm)

                Button {
                    Task { await authViewModel.unlock() }
                } label: {
                    Text("Unlock with \(authViewModel.biometryLabel)")
                }
                .buttonStyle(PrimaryButtonStyle())

                Button("Sign in with password") {
                    Task { await authViewModel.signOut() }
                }
                .font(Theme.callout)
                .foregroundStyle(Theme.Palette.accent)
            }
            .padding()
            .iPadReadableWidthNarrow()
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
