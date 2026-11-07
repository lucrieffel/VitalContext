import SwiftUI

struct RegisterView: View {
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                Text("Create Account")
                    .font(Theme.title)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .padding(.top, Theme.Spacing.lg)

                Text("Four team accounts, created once. No password recovery in this research build.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(.center)

                VStack(spacing: Theme.Spacing.sm) {
                    TextField("Email", text: $authViewModel.email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $authViewModel.password)
                        .textContentType(.newPassword)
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
                    Task { await authViewModel.register() }
                } label: {
                    HStack {
                        if authViewModel.isBusy { ProgressView().tint(.white) }
                        Text("Register")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(enabled: !authViewModel.isBusy))
                .disabled(authViewModel.isBusy)

                Spacer()
            }
            .padding()
            .iPadReadableWidthNarrow()
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.background)
        .navigationTitle("Register")
        .navigationBarTitleDisplayMode(.inline)
    }
}
