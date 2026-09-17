import SwiftUI

struct LoginView: View {
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel
    @ObservedObject private var unauthorizedRouter = AppEnvironment.shared.unauthorizedRouter

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Image(systemName: "heart.text.square")
                        .font(Theme.title)
                        .foregroundStyle(Theme.Palette.accent)
                    Text("VitalContext")
                        .font(Theme.title)
                        .foregroundStyle(Theme.Palette.primaryText)
                    Text("Sign in to your research account")
                        .font(Theme.callout)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                .padding(.top, 40)

                if authViewModel.usingStubBackend, let message = authViewModel.configurationMessage {
                    BackendBanner(message: message)
                }

                VStack(spacing: 12) {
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
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(authViewModel.isBusy)
                .font(Theme.body)

                Button("Create an account") {
                    unauthorizedRouter.push(.register)
                }
                .font(Theme.callout)
                .foregroundStyle(Theme.Palette.accent)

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
        Text(message)
            .font(Theme.caption)
            .foregroundStyle(Theme.Palette.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}
