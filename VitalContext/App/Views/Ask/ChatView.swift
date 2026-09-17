import SwiftUI
#if canImport(HealthDataKit)
import HealthDataKit
#endif

// The chat screen: a multi-turn transcript with iMessage-style bubble animations, a typing
// indicator, suggested questions to start instantly, a session metrics header, a pinned input
// bar, and toolbar actions.
struct ChatView: View {
    #if canImport(HealthDataKit)
    @ObservedObject private var viewModel = AppEnvironment.shared.chatViewModel
    @State private var inspecting: QueryRunRecord?
    private let typingID = "typing-indicator"
    private let pendingID = "pending-question"

    private let suggestions = [
        "How many steps did I take in the last 7 days?",
        "Was my resting heart rate higher last week than the week before?",
        "What was my average heart rate yesterday?",
        "How much active energy did I burn in the last 30 days?"
    ]
    #endif

    var body: some View {
        #if canImport(HealthDataKit)
        content
        #else
        PhasePlaceholder(title: "Chat", systemImage: "text.bubble", detail: "Link HealthSemanticCore to enable chat.")
        #endif
    }

    #if canImport(HealthDataKit)
    private var content: some View {
        VStack(spacing: 0) {
            if !viewModel.session.turns.isEmpty {
                sessionHeader
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            transcript
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: viewModel.session.turns.isEmpty)
        .background(Theme.Palette.background)
        .navigationTitle("VitalContext")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await viewModel.newChat() }
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityLabel("New chat")
                .disabled(viewModel.session.turns.isEmpty && !viewModel.isRunning)
            }
        }
        .safeAreaInset(edge: .bottom) { inputBar }
        .sheet(item: $inspecting) { record in
            InspectorView(record: record)
        }
    }

    private var sessionHeader: some View {
        HStack(spacing: 8) {
            MetricChip(systemImage: "bubble.left.and.bubble.right", text: "\(viewModel.session.turns.count)")
            MetricChip(systemImage: "number", text: "~\(viewModel.session.totalEstimatedTokens) tok")
            MetricChip(systemImage: "clock", text: "avg \(Int(viewModel.session.averageLatencyMs)) ms")
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Theme.Palette.background)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if viewModel.session.turns.isEmpty && !viewModel.isRunning {
                    emptyState
                        .transition(.opacity)
                } else {
                    LazyVStack(spacing: 16) {
                        ForEach(viewModel.session.turns) { record in
                            ChatTurnView(record: record) { inspecting = record }
                                .id(record.id)
                                .transition(.asymmetric(
                                    insertion: .move(edge: .bottom).combined(with: .opacity),
                                    removal: .opacity
                                ))
                        }
                        if viewModel.isRunning {
                            if let pending = viewModel.pendingQuestion {
                                QuestionBubble(text: pending)
                                    .id(pendingID)
                                    .transition(.asymmetric(
                                        insertion: .move(edge: .bottom).combined(with: .opacity),
                                        removal: .opacity
                                    ))
                            }
                            TypingIndicator()
                                .id(typingID)
                                .transition(.opacity)
                        }
                    }
                    .padding()
                    .iPadReadableWidth()
                    .frame(maxWidth: .infinity)
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: viewModel.session.turns.count)
                    .animation(.easeInOut(duration: 0.2), value: viewModel.isRunning)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: viewModel.session.turns.count) { _, _ in scrollToBottom(proxy) }
            .onChange(of: viewModel.isRunning) { _, _ in scrollToBottom(proxy) }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.25)) {
            if viewModel.isRunning {
                proxy.scrollTo(typingID, anchor: .bottom)
            } else if let last = viewModel.session.turns.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                Image(systemName: "heart.text.square")
                    .font(Theme.title)
                    .foregroundStyle(Theme.Palette.accent)
                Text("Ask about your health data")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.Palette.primaryText)
                Text("Pick a question to start, or type your own.")
                    .font(Theme.callout)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        Task { await viewModel.send(prefill: suggestion) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(Theme.Palette.accent)
                            Text(suggestion)
                                .font(Theme.callout)
                                .foregroundStyle(Theme.Palette.primaryText)
                                .multilineTextAlignment(.leading)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 60)
        .padding()
        .iPadReadableWidthNarrow()
        .frame(maxWidth: .infinity)
    }

    private var inputBar: some View {
        VStack(spacing: 6) {
            if let error = viewModel.errorMessage {
                Text(error)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.Palette.negative)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Ask a question", text: $viewModel.input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.body)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(1...5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 20))
                    .disabled(viewModel.isRunning)

                Button {
                    Task { await viewModel.send() }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(viewModel.canSend ? Theme.Palette.accent : Theme.Palette.secondaryText)
                        .scaleEffect(viewModel.canSend ? 1 : 0.92)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: viewModel.canSend)
                }
                .disabled(!viewModel.canSend)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .animation(.easeInOut(duration: 0.2), value: viewModel.errorMessage)
        .iPadReadableWidth()
    }
    #endif
}
