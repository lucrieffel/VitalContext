import SwiftUI

struct LoginView: View {
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel
    @ObservedObject private var unauthorizedRouter = AppEnvironment.shared.unauthorizedRouter

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                VStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "heart.text.square.fill")
                        .font(Theme.largeTitle)
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    Text("VitalContext")
                        .font(Theme.title)
                        .foregroundStyle(Theme.Palette.primaryText)
                    Text("Sign in to your research account")
                        .font(Theme.callout)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                .padding(.top, Theme.Spacing.xl)

                if authViewModel.usingStubBackend, let message = authViewModel.configurationMessage {
                    BackendBanner(message: message)
                }

                VStack(spacing: Theme.Spacing.sm) {
                    TextField("Email", text: $authViewModel.email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $authViewModel.password)
                        .textContentType(.password)
                }
                .textFieldStyle(.roundedBorder)
                .font(Theme.body)

                if let error = authViewModel.errorMessage {
                    Text(error)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.Palette.negative)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    Task { await authViewModel.signIn() }
                } label: {
                    HStack {
                        if authViewModel.isBusy { ProgressView().tint(.white) }
                        Text("Sign In")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(enabled: !authViewModel.isBusy))
                .disabled(authViewModel.isBusy)

                Button {
                    unauthorizedRouter.push(.register)
                } label: {
                    Text("Create an account")
                }
                .buttonStyle(SecondaryButtonStyle())

                Spacer()
            }
            .padding()
            .iPadReadableWidthNarrow()
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.background)
    }
}

struct BackendBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Palette.warning)
            Text(message)
                .font(Theme.caption)
                .foregroundStyle(Theme.Palette.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Spacing.md)
        .background(Theme.Palette.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
    }
}
