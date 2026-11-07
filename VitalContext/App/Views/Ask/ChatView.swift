import SwiftUI
#if canImport(HealthDataKit)
import HealthDataKit
#endif

// The chat screen: a multi-turn transcript with iMessage-style bubble animations, a typing
// indicator, suggested questions to start instantly, a pinned input bar, and toolbar actions.
struct ChatView: View {
    #if canImport(HealthDataKit)
    @ObservedObject private var viewModel = AppEnvironment.shared.chatViewModel
    @State private var inspecting: QueryRunRecord?
    // A rotating subset of starter prompts, re-rolled each time the empty state appears.
    @State private var suggestions = SampleQuestions.random()
    private let typingID = "typing-indicator"
    private let pendingID = "pending-question"
    #endif

    var body: some View {
        #if canImport(HealthDataKit)
        content
        #else
        PhasePlaceholder(title: "Ask", systemImage: "text.bubble", detail: "Link HealthSemanticCore to enable chat.")
        #endif
    }

    #if canImport(HealthDataKit)
    private var content: some View {
        transcript
            .background(Theme.Palette.background)
            .navigationTitle("Ask")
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

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if viewModel.session.turns.isEmpty && !viewModel.isRunning {
                    emptyState
                        .transition(.opacity)
                } else {
                    LazyVStack(spacing: Theme.Spacing.md) {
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
        VStack(spacing: Theme.Spacing.lg) {
            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "heart.text.square.fill")
                    .font(Theme.title)
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Theme.Palette.accent, in: Circle())
                Text("Ask about your health data")
                    .font(Theme.headline)
                    .foregroundStyle(Theme.Palette.primaryText)
                Text("Pick a question to start, or type your own.")
                    .font(Theme.callout)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: Theme.Spacing.sm) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        Task { await viewModel.send(prefill: suggestion) }
                    } label: {
                        HStack(spacing: Theme.Spacing.sm) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(Theme.Palette.accent)
                            Text(suggestion)
                                .font(Theme.callout)
                                .foregroundStyle(Theme.Palette.primaryText)
                                .multilineTextAlignment(.leading)
                            Spacer()
                        }
                        .padding(Theme.Spacing.md)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardSurface()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 48)
        .padding()
        .iPadReadableWidthNarrow()
        .frame(maxWidth: .infinity)
        .onAppear { suggestions = SampleQuestions.random() }
    }

    private var inputBar: some View {
        VStack(spacing: Theme.Spacing.xs) {
            if let error = viewModel.errorMessage {
                Text(error)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.Palette.negative)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: Theme.Spacing.sm) {
                TextField("Ask a question", text: $viewModel.input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.body)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(1...5)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, 10)
                    .background(Theme.Palette.surface, in: Capsule(style: .continuous))
                    .overlay(Capsule(style: .continuous).stroke(Theme.Palette.divider, lineWidth: 1))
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
        .padding(.vertical, Theme.Spacing.sm)
        .background(.ultraThinMaterial)
        .animation(.easeInOut(duration: 0.2), value: viewModel.errorMessage)
        .iPadReadableWidth()
    }
    #endif
}
