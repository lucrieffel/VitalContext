import SwiftUI

// Every run-configuration value is changeable here without a rebuild and shows up in the
// next logged row. (brief phase 6)
struct SetupView: View {
    @ObservedObject private var userData = UserData.shared
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel
    @ObservedObject private var viewModel = AppEnvironment.shared.setupViewModel

    var body: some View {
        Form {
            Section {
                Picker("Source", selection: $userData.dataSource) {
                    ForEach(DataSourceOption.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .disabled(UserData.forceSyntheticDataSource)
            } header: {
                Text("Data source")
            } footer: {
                if UserData.forceSyntheticDataSource {
                    Text("Pinned to synthetic data so results are available without on-device HealthKit history.")
                }
            }

            Section("Experiment") {
                Picker("Condition", selection: $userData.condition) {
                    ForEach(RunCondition.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                Picker("Context strategy", selection: $userData.contextStrategy) {
                    ForEach(ContextStrategyOption.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
            }

            Section("Statistics") {
                Toggle("Outlier flagging", isOn: $userData.normalization.outlierFlagging)
                Toggle("Daily-weighted mean", isOn: $userData.normalization.dailyWeightedMean)
            }

            Section("Sharing") {
                Toggle("Share runs with team", isOn: $userData.shareWithTeam)
            }

            Section("Session") {
                if viewModel.sessionActive {
                    Button("End session") { viewModel.endSession() }
                } else {
                    TextField("Session label", text: $viewModel.sessionLabel)
                    Button("Start session") { viewModel.startSession() }
                }
            }

            #if canImport(HealthDataKit)
            Section("Model") {
                LabeledContent("Model", value: viewModel.modelAvailability)
                Button("Refresh model availability") {
                    Task { await viewModel.refreshModelAvailability() }
                }
            }

            Section {
                if viewModel.healthAuthEntries.isEmpty {
                    LabeledContent("Health", value: "Not requested")
                } else {
                    ForEach(viewModel.healthAuthEntries) { entry in
                        LabeledContent(entry.name, value: entry.status)
                    }
                }
                Button("Authorize Health") {
                    Task { await viewModel.requestHealthAuthorization() }
                }
                if let error = viewModel.healthAuthError {
                    Text(error)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.Palette.negative)
                }
            } header: {
                Text("Health access")
            } footer: {
                Text("HealthKit does not disclose read access. Status reflects write permission where the app requests it; read-only types cannot report status, and read access is confirmed only when a query returns data.")
            }
            #endif

            Section {
                Button(role: .destructive) {
                    Task { await authViewModel.signOut() }
                } label: {
                    Text("Sign Out")
                }
            }
        }
        .font(Theme.body)
        .scrollContentBackground(.hidden)
        .background(Theme.Palette.background)
        .iPadReadableWidth()
        #if canImport(HealthDataKit)
        .task {
            await viewModel.refreshModelAvailability()
            viewModel.refreshHealthAuthorization()
        }
        #endif
    }
}
