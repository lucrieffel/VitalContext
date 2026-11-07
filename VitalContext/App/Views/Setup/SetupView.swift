import SwiftUI

// The consumer-facing settings: data source, health access, and account. All the experiment /
// research controls still exist — they live one tap deeper in Advanced so the main screen reads
// clean. Every value is changeable here without a rebuild and shows up in the next logged row.
struct SettingsView: View {
    @ObservedObject private var userData = UserData.shared
    @ObservedObject private var authViewModel = AppEnvironment.shared.authViewModel
    @ObservedObject private var viewModel = AppEnvironment.shared.setupViewModel

    // The eight people, VC-001…VC-008. Uses the labels fetched from Supabase when available,
    // otherwise a plain id-only fallback so the picker always works offline.
    fileprivate var datasetPersonOptions: [SetupViewModel.DatasetPersonDisplay] {
        if !viewModel.datasetPersons.isEmpty { return viewModel.datasetPersons }
        return (1...8).map { n in
            let id = String(format: "VC-%03d", n)
            return SetupViewModel.DatasetPersonDisplay(id: id, label: "Person \(n)")
        }
    }

    // The signed-in account, drawn from the Supabase auth session: show the name when the auth
    // metadata carries one, otherwise just the email.
    private var profileRow: some View {
        let session = authViewModel.session
        let name = session?.name?.trimmingCharacters(in: .whitespaces)
        let hasName = (name?.isEmpty == false)
        let email = session?.email ?? ""
        return HStack(spacing: Theme.Spacing.md) {
            Avatar(text: hasName ? name! : email, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(hasName ? name! : (email.isEmpty ? "Not signed in" : email))
                    .font(hasName ? Theme.headline : Theme.callout)
                    .foregroundStyle(hasName ? Theme.Palette.primaryText : Theme.Palette.secondaryText)
                    .lineLimit(1)
                if hasName, !email.isEmpty {
                    Text(email)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.Palette.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    var body: some View {
        Form {
            Section("Account") {
                profileRow
            }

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

            #if canImport(HealthDataKit)
            Section("Health access") {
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
            }
            #endif

            Section("Advanced") {
                NavigationLink {
                    AdvancedSettingsView()
                        .navigationTitle("Advanced")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label("Research & experiment controls", systemImage: "slider.horizontal.3")
                }
            }

            Section {
                Button(role: .destructive) {
                    Task { await authViewModel.signOut() }
                } label: {
                    Text("Sign Out")
                }
            }
        }
        .font(Theme.body)
        .tint(Theme.Palette.accent)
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

// The research instrument's knobs: experiment condition, context strategy, reference date,
// statistics flags, sharing, the session lifecycle, and model availability. Demoted off the main
// Settings screen but fully intact for the capstone.
private struct AdvancedSettingsView: View {
    @ObservedObject private var userData = UserData.shared
    @ObservedObject private var viewModel = AppEnvironment.shared.setupViewModel

    var body: some View {
        Form {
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
                // The synthetic dataset ends ~2026-09-20; anchoring windows on its latest date
                // keeps runs functional. Only meaningful for the synthetic source.
                if userData.dataSource == .synthetic {
                    Picker("Reference date", selection: $userData.referenceDateMode) {
                        ForEach(ReferenceDateMode.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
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
                    Button("End session") { Task { await viewModel.endSession() } }
                } else {
                    TextField("Session label", text: $viewModel.sessionLabel)
                    Button("Start session") { Task { await viewModel.startSession() } }
                }
            }

            #if canImport(HealthDataKit)
            Section("Model") {
                LabeledContent("Model", value: viewModel.modelAvailability)
                Button("Refresh model availability") {
                    Task { await viewModel.refreshModelAvailability() }
                }
            }
            #endif
        }
        .font(Theme.body)
        .tint(Theme.Palette.accent)
        .scrollContentBackground(.hidden)
        .background(Theme.Palette.background)
        .iPadReadableWidth()
    }
}
