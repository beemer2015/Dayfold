import Foundation
import FoundationModels
import Observation

/// Why the assistant can or cannot be used right now.
enum AssistantAvailability: Equatable {
    case ready
    /// Apple Intelligence is switched off in System Settings.
    case appleIntelligenceOff
    /// The model is still downloading or being prepared.
    case downloading
    /// This Mac cannot run Apple Intelligence.
    case unsupportedDevice
    /// Unavailable for a reason this version of Dayfold does not know about.
    case unavailable

    init(_ availability: SystemLanguageModel.Availability) {
        switch availability {
        case .available: self = .ready
        case .unavailable(let reason):
            switch reason {
            case .appleIntelligenceNotEnabled: self = .appleIntelligenceOff
            case .modelNotReady: self = .downloading
            case .deviceNotEligible: self = .unsupportedDevice
            @unknown default: self = .unavailable
            }
        }
    }
}

/// What went wrong with a reply, reduced to what the panel needs to say and do.
enum AssistantFailure: Equatable {
    /// The conversation outgrew the model's context window: start a fresh session and retry.
    case contextFull
    /// Guardrails or a refusal.
    case blocked
    case busy
    case unsupportedLanguage
    /// Model assets went away (still downloading, or Apple Intelligence was switched off).
    case modelUnavailable
    case other

    /// macOS 27 throws `LanguageModelError`; macOS 26 throws the older `LanguageModelSession.GenerationError`.
    /// An oversized tool result was seen to throw a non-public type, hence `.other` as the catch-all.
    init(_ error: any Error) {
        if #available(macOS 27.0, iOS 27.0, *) {
            if let error = error as? LanguageModelError {
                switch error {
                case .contextSizeExceeded: self = .contextFull
                case .guardrailViolation, .refusal: self = .blocked
                case .rateLimited, .timeout: self = .busy
                case .unsupportedLanguageOrLocale: self = .unsupportedLanguage
                case .unsupportedCapability, .unsupportedTranscriptContent, .unsupportedGenerationGuide: self = .other
                @unknown default: self = .other
                }
                return
            }
            if error is SystemLanguageModel.Error {
                self = .modelUnavailable
                return
            }
            if let error = error as? LanguageModelSession.Error {
                self = error == .concurrentRequests ? .busy : .other
                return
            }
        }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: self = .contextFull
            case .guardrailViolation, .refusal: self = .blocked
            case .rateLimited, .concurrentRequests: self = .busy
            case .unsupportedLanguageOrLocale: self = .unsupportedLanguage
            case .assetsUnavailable: self = .modelUnavailable
            case .unsupportedGuide, .decodingFailure: self = .other
            @unknown default: self = .other
            }
            return
        }
        self = .other
    }

    var message: String {
        switch self {
        case .contextFull: "This conversation got too long for the on-device model. Start a new chat and ask again."
        case .blocked: "The on-device model declined that request. Try wording it differently."
        case .busy: "The on-device model is busy. Try again in a moment."
        case .unsupportedLanguage: "The on-device model doesn't support this language yet."
        case .modelUnavailable: "The on-device model isn't available right now."
        case .other: "Something went wrong. Try asking again."
        }
    }
}

struct AssistantMessage: Identifiable, Equatable {
    enum Role: Equatable { case user, assistant, notice }

    let id = UUID()
    var role: Role
    var text: String
    /// Changes the assistant proposed while writing this reply.
    var proposals: [AssistantProposal] = []
    var isStreaming = false
}

/// Owns the conversation, the model session and the proposals. Lives for the life of the window.
@MainActor
@Observable
final class AssistantController {
    var messages: [AssistantMessage] = []
    var availability: AssistantAvailability
    var isResponding = false
    /// "Checking your calendar…" while a tool runs, before any text has streamed.
    var activity: String?

    @ObservationIgnored private var session: LanguageModelSession?
    @ObservationIgnored private var box: AssistantToolbox?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var turns = 0
    @ObservationIgnored private var transcriptTokens: Int?
    @ObservationIgnored private var sessionDay = ""
    /// Debug scenes set this so screenshots do not depend on the Mac's Apple Intelligence state.
    @ObservationIgnored var availabilityOverride: AssistantAvailability?

    static let suggestions = ["What's on my plate today?", "Plan my week", "Move my overdue tasks to tomorrow", "How are my habits going?"]

    init() {
        availability = AssistantAvailability(SystemLanguageModel.default.availability)
    }

    var pendingProposalCount: Int {
        messages.reduce(0) { $0 + $1.proposals.filter { $0.status == .pending }.count }
    }

    func refreshAvailability() {
        let current = availabilityOverride ?? AssistantAvailability(SystemLanguageModel.default.availability)
        if current != availability { availability = current }
    }

    /// Loads the model ahead of the first question. Cheap to call repeatedly.
    func prepare(store: PlannerStore) {
        refreshAvailability()
        guard availability == .ready, availabilityOverride == nil, !isResponding else { return }
        ensureSession(store: store).prewarm()
    }

    // MARK: Conversation

    func send(_ text: String, store: PlannerStore) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isResponding else { return }
        refreshAvailability()
        guard availability == .ready else { return }

        messages.append(AssistantMessage(role: .user, text: question))
        messages.append(AssistantMessage(role: .assistant, text: "", isStreaming: true))
        let replyID = messages[messages.count - 1].id
        isResponding = true
        activity = nil
        work = Task { [weak self] in
            await self?.respond(to: question, replyID: replyID, store: store, isRetry: false)
        }
    }

    func stop() {
        work?.cancel()
    }

    /// Forgets the conversation. Proposals already applied stay applied.
    func clear() {
        work?.cancel()
        messages = []
        session = nil
        box = nil
        turns = 0
        transcriptTokens = nil
        isResponding = false
        activity = nil
    }

    private func respond(to question: String, replyID: UUID, store: PlannerStore, isRetry: Bool) async {
        let session = ensureSession(store: store)
        box?.userText = question
        box?.onProposal = { [weak self] proposal in self?.update(replyID) { $0.proposals.append(proposal) } }
        box?.onActivity = { [weak self] status in self?.activity = status }
        var failure: AssistantFailure?
        do {
            let options = GenerationOptions(temperature: 0.2, maximumResponseTokens: 600)
            for try await snapshot in session.streamResponse(to: question, options: options) {
                let text = snapshot.content
                update(replyID) { $0.text = text }
                if !text.isEmpty { activity = nil }
            }
        } catch {
            failure = AssistantFailure(error)
        }
        // A cancelled stream ends quietly rather than throwing, so cancellation is checked here.
        let wasCancelled = Task.isCancelled

        if failure == .contextFull, !isRetry, !wasCancelled {
            // Start over with a short recap and ask once more.
            self.session = nil
            update(replyID) { $0.text = ""; $0.proposals = [] }
            await respond(to: question, replyID: replyID, store: store, isRetry: true)
            return
        }

        turns += 1
        if #available(macOS 26.4, iOS 26.4, *) {
            transcriptTokens = try? await SystemLanguageModel.default.tokenCount(for: session.transcript)
        }
        update(replyID) { message in
            message.isStreaming = false
            if let failure {
                message.role = message.text.isEmpty && message.proposals.isEmpty ? .notice : message.role
                if message.text.isEmpty { message.text = failure.message }
            } else if message.text.isEmpty {
                message.text = wasCancelled ? "Stopped." : (message.proposals.isEmpty ? "I didn't get an answer for that. Try asking again." : "Here's what I'd change:")
            }
        }
        if let failure, failure != .blocked {
            // After an unexpected error the session's state is unknown: begin a new one next time.
            self.session = nil
            if failure == .modelUnavailable { refreshAvailability() }
        }
        isResponding = false
        activity = nil
    }

    private func update(_ id: UUID, _ change: (inout AssistantMessage) -> Void) {
        guard let index = messages.lastIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    /// Returns the live session, or starts a fresh one when there is none, the day has changed (the
    /// instructions carry today's date) or the transcript has grown past its budget.
    private func ensureSession(store: PlannerStore) -> LanguageModelSession {
        let model = SystemLanguageModel.default
        let today = Date().dayKey
        if let session, sessionDay == today,
           !AssistantBudget.shouldStartFresh(turns: turns, transcriptTokens: transcriptTokens, contextSize: model.contextSize) {
            return session
        }
        let box = AssistantToolbox(store: store)
        // Everything already answered; the question being asked right now is not part of the recap.
        var history = messages.filter { $0.role != .notice && !$0.isStreaming && !$0.text.isEmpty }
        if history.last?.role == .user { history.removeLast() }
        let recap = AssistantPrompt.recap(of: history.map { (isUser: $0.role == .user, text: $0.text) })
        let fresh = LanguageModelSession(
            model: model,
            tools: AssistantToolset.all(box),
            instructions: AssistantPrompt.instructions(now: Date(), recap: recap)
        )
        self.box = box
        session = fresh
        sessionDay = today
        turns = 0
        transcriptTokens = nil
        return fresh
    }

    // MARK: Proposals

    func apply(_ proposalID: UUID, store: PlannerStore) {
        updateProposal(proposalID) { proposal in
            guard proposal.status == .pending else { return }
            let result = ProposalApplier.apply(proposal, to: store)
            proposal.status = result.applied > 0 ? .applied : .failed(result.message)
        }
    }

    func dismiss(_ proposalID: UUID) {
        updateProposal(proposalID) { proposal in
            if proposal.status == .pending { proposal.status = .dismissed }
        }
    }

    private func updateProposal(_ id: UUID, _ change: (inout AssistantProposal) -> Void) {
        for messageIndex in messages.indices {
            if let index = messages[messageIndex].proposals.firstIndex(where: { $0.id == id }) {
                change(&messages[messageIndex].proposals[index])
                return
            }
        }
    }

    #if DEBUG
    /// A canned exchange for screenshots: no model call, nothing saved.
    func loadDebugConversation(store: PlannerStore) {
        clear()
        let snapshot = store.assistantSnapshot
        let now = Date()
        func card(_ outcome: ProposalBuilder.Outcome, applied: Bool = false) -> [AssistantProposal] {
            guard case .proposal(var proposal) = outcome else { return [] }
            if applied { proposal.status = .applied }
            return [proposal]
        }
        let move = card(ProposalBuilder.reschedule(tasks: ["overdue"], to: "tomorrow", snapshot: snapshot, now: now))
        let lunch = card(ProposalBuilder.createEvent(
            title: "Lunch with Maya", date: "friday", startTime: "13:00", durationMinutes: 60, location: nil, snapshot: snapshot, now: now
        ), applied: true)
        messages = [
            AssistantMessage(role: .user, text: "What's on my plate today?"),
            AssistantMessage(role: .assistant, text: "You have **5 events** and **3 tasks** today. The design review at 11:00 overlaps the dentist at 11:30, and one task is overdue: Renew car insurance."),
            AssistantMessage(role: .user, text: "Move my overdue tasks to tomorrow"),
            AssistantMessage(role: .assistant, text: "I've proposed moving your overdue task to tomorrow.", proposals: move),
            AssistantMessage(role: .user, text: "Add lunch with Maya on Friday at 1"),
            AssistantMessage(role: .assistant, text: "I've proposed “Lunch with Maya” on Friday at 13:00.", proposals: lunch),
        ]
    }
    #endif
}

#if DEBUG
extension AssistantController {
    /// `--scene assistant-live [--ask "question"]`: one real round trip, reported on stdout as lines starting with ASSISTANT.
    static func runLiveCheck(_ assistant: AssistantController, store: PlannerStore) async {
        let arguments = CommandLine.arguments
        var question = "Move my overdue tasks to tomorrow"
        if let index = arguments.firstIndex(of: "--ask"), arguments.indices.contains(index + 1) { question = arguments[index + 1] }
        print("ASSISTANT availability=\(SystemLanguageModel.default.availability) contextSize=\(SystemLanguageModel.default.contextSize)")
        let started = Date()
        assistant.send(question, store: store)
        while assistant.isResponding { try? await Task.sleep(for: .milliseconds(100)) }
        let reply = assistant.messages.last
        print("ASSISTANT seconds=\(String(format: "%.1f", Date().timeIntervalSince(started))) role=\(String(describing: reply?.role))")
        print("ASSISTANT reply=\(reply?.text.replacingOccurrences(of: "\n", with: " ⏎ ") ?? "-")")
        for proposal in reply?.proposals ?? [] {
            print("ASSISTANT proposal=\(proposal.title) :: \(proposal.changes.map { $0.cardText() }.joined(separator: " | "))")
        }
        print("ASSISTANT done")
        fflush(stdout)
    }
}
#endif
