import SwiftUI
#if canImport(HealthDataKit)
import HealthDataKit
#endif

// The starter questions shown on Home and in the Ask empty state. One source of truth. Every
// question maps to a metric the pipeline can resolve (see MetricRegistry), spanning activity,
// cardio, and sleep with a mix of totals, averages, extremes, and week-over-week comparisons.
enum SampleQuestions {
    static let all = [
        // Steps
        "How many steps did I take in the last 7 days?",
        "What was my average daily step count this month?",
        "Which day last week did I walk the most steps?",
        // Resting heart rate
        "Was my resting heart rate higher last week than the week before?",
        "What's my average resting heart rate over the last 30 days?",
        // Heart rate
        "What was my average heart rate yesterday?",
        "What was my highest heart rate in the past week?",
        // Heart rate variability
        "How has my heart rate variability trended over the last two weeks?",
        "What was my average HRV last week?",
        // Sleep
        "How many hours did I sleep last night?",
        "What's my average sleep duration over the past week?",
        "Did I sleep more on weekends than weekdays last month?",
        "What time did I usually fall asleep last week?",
        "How efficient was my sleep over the past week?",
        // Activity / energy
        "How many exercise minutes did I get this week?",
        "How much time did I spend working out in the last 30 days?",
        "How much active energy did I burn in the last 30 days?",
        "How far did I walk in the past week?",
        // Respiratory & fitness
        "What was my average respiratory rate while sleeping last week?",
        "What's my latest VO2 max reading?"
    ]

    // A fresh random subset for the starter chips; callers re-roll on appearance so the prompts
    // rotate as the app is used.
    static func random(_ count: Int = 4) -> [String] {
        Array(all.shuffled().prefix(count))
    }
}

// A calm landing screen: a greeting, a prominent prompt to ask about your health, a few starter
// questions, and a peek at recent conversations. It adds no new data pipeline — recent chats come
// from the existing HistoryViewModel and questions route into the existing chat flow.
struct HomeView: View {
    @Binding var selection: ContentView.Tab

    // A rotating subset of starter prompts, re-rolled each time Home appears.
    @State private var questions = SampleQuestions.random()

    #if canImport(HealthDataKit)
    @ObservedObject private var chatViewModel = AppEnvironment.shared.chatViewModel
    @ObservedObject private var historyViewModel = AppEnvironment.shared.historyViewModel
    #endif

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<22: return "Good evening"
        default: return "Hello"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                greeting
                askCTA
                #if canImport(HealthDataKit)
                starterQuestions
                recentChats
                #endif
            }
            .padding()
            .iPadReadableWidth()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.Palette.background)
        .navigationTitle("Home")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { questions = SampleQuestions.random() }
        #if canImport(HealthDataKit)
        .task { await historyViewModel.refresh() }
        #endif
    }

    private var greeting: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text(greetingText)
                    .font(Theme.largeTitle)
                    .foregroundStyle(Theme.Palette.primaryText)
                Text("Here's your health, in plain language.")
                    .font(Theme.callout)
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            Spacer()
            Image(systemName: "heart.text.square.fill")
                .font(Theme.title)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Theme.Palette.accent, in: Circle())
        }
        .padding(.top, Theme.Spacing.sm)
    }

    // The hero: a green card that drops the user into the Ask tab.
    private var askCTA: some View {
        Button {
            selection = .ask
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                Image(systemName: "sparkles")
                    .font(Theme.headline)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask about your health")
                        .font(Theme.headline)
                    Text("Steps, heart rate, sleep, energy and more")
                        .font(Theme.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
                Image(systemName: "arrow.right")
                    .font(Theme.body)
            }
            .foregroundStyle(.white)
            .padding(Theme.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.Shadow.color, radius: Theme.Shadow.radius, x: 0, y: Theme.Shadow.y)
        }
        .buttonStyle(.plain)
    }

    #if canImport(HealthDataKit)
    private var starterQuestions: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("Try asking")
            ForEach(questions, id: \.self) { question in
                Button {
                    Task { await chatViewModel.send(prefill: question) }
                    selection = .ask
                } label: {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "text.bubble")
                            .foregroundStyle(Theme.Palette.accent)
                        Text(question)
                            .font(Theme.callout)
                            .foregroundStyle(Theme.Palette.primaryText)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: Theme.Spacing.sm)
                        Image(systemName: "chevron.right")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.Palette.secondaryText)
                    }
                }
                .buttonStyle(.plain)
                .padding(Theme.Spacing.md)
                .cardSurface()
            }
        }
    }

    @ViewBuilder
    private var recentChats: some View {
        if !historyViewModel.sessions.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    sectionHeader("Recent")
                    Spacer()
                    Button("See all") { selection = .history }
                        .font(Theme.callout)
                        .foregroundStyle(Theme.Palette.accent)
                }
                ForEach(historyViewModel.sessions.prefix(3)) { session in
                    NavigationLink {
                        ChatDetailView(session: session)
                    } label: {
                        HStack(spacing: Theme.Spacing.md) {
                            Avatar(text: session.title ?? "Chat")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title ?? "Untitled chat")
                                    .font(Theme.bodyMedium)
                                    .foregroundStyle(Theme.Palette.primaryText)
                                    .lineLimit(1)
                                Text("\(session.runCount) turns")
                                    .font(Theme.caption)
                                    .foregroundStyle(Theme.Palette.secondaryText)
                            }
                            Spacer(minLength: Theme.Spacing.sm)
                            Image(systemName: "chevron.right")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.Palette.secondaryText)
                        }
                        .padding(Theme.Spacing.md)
                        .cardSurface()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
    #endif

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(Theme.headline)
            .foregroundStyle(Theme.Palette.primaryText)
    }
}
