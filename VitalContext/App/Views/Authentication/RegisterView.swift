import SwiftUI

struct RegisterView: View {
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel
    @ObservedObject private var unauthorizedRouter = AppEnvironment.shared.unauthorizedRouter

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("Create Account")
                    .font(Theme.title)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .padding(.top, 24)

                Text("Four team accounts, created once. No password recovery in this research build.")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(.center)

                VStack(spacing: 12) {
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
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(authViewModel.isBusy)
                .font(Theme.body)

                Spacer()
            }
            .padding()
            .iPadReadableWidthNarrow()
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.background)
        .navigationTitle("Register")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Back") { unauthorizedRouter.pop() }
            }
        }
    }
}
