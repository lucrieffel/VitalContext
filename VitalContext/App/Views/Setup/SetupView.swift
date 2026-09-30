import SwiftUI

// Every run-configuration value is changeable here without a rebuild and shows up in the
// next logged row. (brief phase 6)
struct SetupView: View {
    @ObservedObject private var userData = UserData.shared
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel
    @ObservedObject private var viewModel = AppEnvironment.shared.setupViewModel

    @State private var confirmSyntheticBenchmark = false
    @State private var confirmHealthKitBenchmark = false

    // The eight people, VC-001…VC-008. Uses the labels fetched from Supabase when available,
    // otherwise a plain id-only fallback so the picker always works offline.
    private var datasetPersonOptions: [SetupViewModel.DatasetPersonDisplay] {
        if !viewModel.datasetPersons.isEmpty { return viewModel.datasetPersons }
        return (1...8).map { n in
            let id = String(format: "VC-%03d", n)
            return SetupViewModel.DatasetPersonDisplay(id: id, label: "Person \(n)")
        }
    }

    var body: some View {
        Form {
            Section("Data source") {
                Picker("Source", selection: $userData.dataSource) {
                    ForEach(DataSourceOption.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                if userData.dataSource == .synthetic {
                    Picker("Person", selection: $userData.personID) {
                        ForEach(datasetPersonOptions, id: \.id) { person in
                            Text(person.pickerTitle).tag(person.id)
                        }
                    }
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
                Button("Run synthetic benchmark") { confirmSyntheticBenchmark = true }
                    .disabled(viewModel.benchmarkRunning)
                Button("Run HealthKit systems run") { confirmHealthKitBenchmark = true }
                    .disabled(viewModel.benchmarkRunning)
                if viewModel.benchmarkRunning {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(viewModel.benchmarkStatus ?? "Running…").font(Theme.caption)
                    }
                } else if let status = viewModel.benchmarkStatus {
                    Text(status).font(Theme.caption).foregroundStyle(Theme.Palette.secondaryText)
                }
            } header: {
                Text("Benchmark")
            } footer: {
                Text("Synthetic runs the feasible dataset questions (sign-in required). HealthKit runs a generic set on your own data for latency/tokens only (needs Health access + Apple Intelligence). Each runs the raw (C0) and fact-pack (C4) arms.")
            }
            .confirmationDialog("Run the synthetic benchmark now?", isPresented: $confirmSyntheticBenchmark, titleVisibility: .visible) {
                Button("Run") { Task { await viewModel.runSyntheticBenchmark() } }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Run the HealthKit systems run now?", isPresented: $confirmHealthKitBenchmark, titleVisibility: .visible) {
                Button("Run") { Task { await viewModel.runHealthKitBenchmark() } }
                Button("Cancel", role: .cancel) {}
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
            }
//            footer: {
//                Text("HealthKit does not disclose read access. Status reflects write permission where the app requests it; read-only types cannot report status, and read access is confirmed only when a query returns data.")
//            }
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
        .task {
            await viewModel.loadDatasetPersons()
        }
        #if canImport(HealthDataKit)
        .task {
            await viewModel.refreshModelAvailability()
            viewModel.refreshHealthAuthorization()
        }
        #endif
    }
}
