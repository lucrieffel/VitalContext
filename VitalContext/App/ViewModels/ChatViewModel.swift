import Foundation
import Combine
#if canImport(HealthDataKit)
import HealthDataKit
import SemanticKit
#endif
#if canImport(UIKit)
import UIKit
#endif

// Owns the current chat: an ordered list of turns (each a full QueryRunRecord), the ability
// to start a new chat, and per-turn logging with full session→run lineage in Supabase.
@MainActor
final class ChatViewModel: ObservableObject {
    @Published var input = ""
    @Published var isRunning = false
    @Published var errorMessage: String?

    #if canImport(HealthDataKit)
    @Published private(set) var session: ChatSession = ChatViewModel.freshSession()
    // The question shown optimistically while the pipeline runs, before its turn record exists.
    @Published private(set) var pendingQuestion: String?
    // Runs and session rows are written to Supabase only while a session is active, so the user
    // must start a session from Setup before any data is recorded. (start-session gate)
    @Published private(set) var isSessionActive = false

    private static func freshSession() -> ChatSession {
        ChatSession(id: UUID(), title: nil, createdAt: Date(), shared: UserData.shared.shareWithTeam, turns: [])
    }

    var canSend: Bool {
        !isRunning && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // Starts an explicit experiment session: a fresh chat whose turns are logged under one
    // session_id. The session row is written immediately so it exists in Supabase before the
    // first question. An optional label becomes the session title. (start-session gate)
    func beginSession(label: String?) async {
        if isSessionActive { await persistSession(ended: true) }
        session = Self.freshSession()
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty { session.title = trimmed }
        isSessionActive = true
        input = ""
        errorMessage = nil
        pendingQuestion = nil
        await persistSession(ended: false)
    }

    // Ends the active session, writing a final row with ended_at set. Later questions are not
    // recorded until another session is started.
    func endSession() async {
        guard isSessionActive else { return }
        await persistSession(ended: true)
        isSessionActive = false
        session = Self.freshSession()
    }

    // The in-chat "new chat" control: rolls the current conversation over to a fresh one. Inside
    // an active session this starts a new session row; otherwise it just clears locally.
    func newChat() async {
        guard !session.turns.isEmpty else { return }
        if isSessionActive {
            await beginSession(label: nil)
        } else {
            session = Self.freshSession()
            input = ""
            errorMessage = nil
            pendingQuestion = nil
        }
    }

    func send(prefill: String? = nil) async {
        if let prefill { input = prefill }
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isRunning else { return }

        isRunning = true
        pendingQuestion = question
        errorMessage = nil
        input = ""

        let turnIndex = session.turns.count
        // The synthetic (Supabase) source needs injecting because it requires the authenticated
        // client; HealthKit is built by the provider inside the runner.
        // Only meaningful for the synthetic dataset; HealthKit runs log a nil person.
        let personID = UserData.shared.dataSource == .synthetic ? UserData.shared.personID : nil
        let datasetSource = UserData.shared.dataSource == .synthetic
            ? AppEnvironment.shared.makeDatasetSource(personID: UserData.shared.personID)
            : nil
        let referenceDate = await AppEnvironment.shared.resolveReferenceDate(
            dataSource: UserData.shared.dataSource,
            mode: UserData.shared.referenceDateMode,
            personID: UserData.shared.personID
        )
        let runner = PipelineRunner(
            dataSource: UserData.shared.dataSource,
            contextStrategy: UserData.shared.contextStrategy,
            condition: UserData.shared.condition,
            normalization: UserData.shared.normalization,
            shared: session.shared,
            userID: userID,
            sessionID: session.id,
            turnIndex: turnIndex,
            personID: personID,
            priorContext: conversationAnchor,
            datasetSource: datasetSource,
            referenceDate: referenceDate
        )

        let record: QueryRunRecord
        do {
            // Runs off the main actor; the UI stays responsive with a typing indicator.
            record = try await runner.run(question: question).record
        } catch let resolverError as SemanticResolverError {
            // The resolver couldn't identify a metric: abstain with a friendly clarification
            // rather than a red error, and log it as an abstain row. (orchestration)
            record = QueryRunRecord.abstain(
                question: question,
                userID: userID,
                sessionID: session.id,
                turnIndex: turnIndex,
                normalization: UserData.shared.normalization,
                dataSource: UserData.shared.dataSource.rawValue,
                condition: UserData.shared.condition.rawValue,
                contextStrategy: UserData.shared.contextStrategy.toContextStrategy().rawValue,
                shared: session.shared,
                personID: personID,
                message: resolverError.errorDescription ?? "I couldn't identify a health metric in that question."
            )
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            record = QueryRunRecord.failure(
                question: question,
                userID: userID,
                sessionID: session.id,
                turnIndex: turnIndex,
                normalization: UserData.shared.normalization,
                dataSource: UserData.shared.dataSource.rawValue,
                condition: UserData.shared.condition.rawValue,
                contextStrategy: UserData.shared.contextStrategy.toContextStrategy().rawValue,
                shared: session.shared,
                personID: personID,
                error: error
            )
        }

        // Show the answer immediately; persist and log without blocking the UI. Writes only
        // happen inside an active session, so nothing is recorded until one is started.
        appendTurn(record, question: question)
        isRunning = false
        guard isSessionActive else { return }
        Task {
            await AppEnvironment.shared.experimentLogger.log(record)
            await self.persistSession(ended: false)
        }
    }

    // The topic to anchor a follow-up on: the most recent turn that actually resolved a metric.
    // Walking in reverse skips abstain/failure turns, so "heart rate, then sleep, then compare to
    // last week" anchors on sleep — the last real topic — not the first. (conversational coreference)
    private var conversationAnchor: ConversationAnchor? {
        for turn in session.turns.reversed() {
            if let metric = turn.resolvedMetric {
                return ConversationAnchor(metric: metric, windowLabel: turn.resolvedWindowLabel)
            }
        }
        return nil
    }

    private func appendTurn(_ record: QueryRunRecord, question: String) {
        // Derive a title from the question only for the public synthetic source; a HealthKit
        // question is user content and must not become a stored session title. (healthkit blocker)
        if session.title == nil, UserData.shared.dataSource != .healthKit {
            session.title = String(question.prefix(60))
        }
        session.turns.append(record)
        // The completed turn now carries the question; drop the optimistic bubble.
        pendingQuestion = nil
    }

    private var userID: String {
        AppEnvironment.shared.authViewModel.session?.userID ?? "unknown"
    }

    // Fire and forget: the chat works even if the session row fails to persist.
    private func persistSession(ended: Bool) async {
        guard let store = AppEnvironment.shared.experimentStore else { return }
        // For HealthKit the only title we keep is an explicitly typed session label; the
        // question-derived fallback in displayTitle would leak user content. (healthkit blocker)
        let isHealthKit = UserData.shared.dataSource == .healthKit
        let title = isHealthKit ? session.title : session.displayTitle
        let record = ExperimentSessionRecord(
            id: session.id,
            userId: userID,
            title: title,
            dataSource: UserData.shared.dataSource.rawValue,
            personID: UserData.shared.dataSource == .synthetic ? UserData.shared.personID : nil,
            condition: UserData.shared.condition.rawValue,
            semanticLayerVersion: session.turns.last?.semanticLayerVersion,
            querySchemaVersion: QuerySchema.version,
            normalizationFlags: UserData.shared.normalization,
            modelAvailability: session.turns.last?.modelIdentifier,
            appBuild: Self.appBuild,
            osVersion: Self.osVersion,
            deviceModel: Self.deviceModel,
            notes: nil,
            runCount: session.turns.count,
            shared: session.shared,
            startedAt: session.createdAt,
            endedAt: ended ? Date() : nil,
            updatedAt: Date()
        )
        try? await store.upsertSession(record)
    }

    private static var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    // UIDevice is iOS-only; the Mac build reports its OS version and "Mac".
    private static var osVersion: String {
        #if canImport(UIKit)
        UIDevice.current.systemVersion
        #else
        ProcessInfo.processInfo.operatingSystemVersionString
        #endif
    }

    private static var deviceModel: String {
        #if canImport(UIKit)
        UIDevice.current.model
        #else
        "Mac"
        #endif
    }
    #endif

    func reset() {
        input = ""
        isRunning = false
        errorMessage = nil
        #if canImport(HealthDataKit)
        session = Self.freshSession()
        pendingQuestion = nil
        isSessionActive = false
        #endif
    }
}
