import SwiftUI

/// The assistant, shown in the window's trailing inspector.
struct AssistantPanel: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var assistant: AssistantController { app.assistant }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch assistant.availability {
            case .ready:
                if assistant.messages.isEmpty { welcome } else { conversation }
                composer
            default:
                AssistantUnavailableView(state: assistant.availability)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { assistant.prepare(store: store) }
        .task(id: assistant.availability) {
            // While the model is not ready, look again every few seconds so the panel wakes up by itself.
            while assistant.availability != .ready, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                assistant.refreshAvailability()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("Assistant").font(.headline)
                Text("Runs on \(DeviceText.this) · asks before changing anything")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    #if os(macOS)
                    .lineLimit(1)
                    #else
                    .lineLimit(2)
                    #endif
            }
            Spacer(minLength: 4)
            Button {
                assistant.clear()
            } label: {
                Image(systemName: "square.and.pencil").touchTarget()
            }
            .buttonStyle(.borderless)
            .help("Start a new chat")
            .disabled(assistant.messages.isEmpty)
            .accessibilityLabel("New chat")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Ask about your day, or tell me what to add or move. I'll show you each change before anything is saved.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(AssistantController.suggestions, id: \.self) { suggestion in
                        Button {
                            assistant.send(suggestion, store: store)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                                Text(suggestion).font(.callout)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 7)
                            .padding(.horizontal, 10)
                            .rowHighlight()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
        }
    }

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(assistant.messages) { message in
                        AssistantMessageView(message: message, activity: message.isStreaming ? assistant.activity : nil)
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(14)
            }
            .onChange(of: assistant.messages.last?.text) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: assistant.messages.count) { proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask about your plans…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .focused($isFocused)
                .onSubmit(submit)
            if assistant.isResponding {
                Button(action: assistant.stop) {
                    Image(systemName: "stop.circle.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Stop")
                .accessibilityLabel("Stop")
            } else {
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .foregroundStyle(draft.trimmingCharacters(in: .whitespaces).isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tint))
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .help("Send")
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.cardSurface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isFocused ? Color.appAccent : Color.hairline, lineWidth: 1)
        )
        .padding(12)
    }

    private func submit() {
        guard !assistant.isResponding else { return }
        let text = draft
        draft = ""
        assistant.send(text, store: store)
    }
}

struct AssistantMessageView: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let message: AssistantMessage
    var activity: String?

    var body: some View {
        switch message.role {
        case .user:
            Text(message.text)
                .font(.callout)
                .textSelection(.enabled)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.appAccent.opacity(0.16), in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 36)
        case .notice:
            EmptyHint(text: message.text, symbol: "exclamationmark.triangle")
        case .assistant:
            VStack(alignment: .leading, spacing: 8) {
                if message.text.isEmpty, message.isStreaming {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(activity ?? "Thinking…").font(.callout).foregroundStyle(.secondary)
                    }
                } else if !message.text.isEmpty {
                    Text(Self.rendered(message.text))
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(message.proposals) { proposal in
                    AssistantProposalCard(proposal: proposal)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Bold, italics and code spans are shown; line breaks and list dashes are kept as typed.
    static func rendered(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// One proposed change set, with Apply and Dismiss.
struct AssistantProposalCard: View {
    @Environment(PlannerStore.self) private var store
    @Environment(AppState.self) private var app
    let proposal: AssistantProposal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: proposal.changes.first?.symbol ?? "sparkles").foregroundStyle(.tint)
                Text(proposal.title).font(.subheadline.weight(.semibold))
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(proposal.changes.prefix(8).enumerated()), id: \.offset) { _, change in
                    Text(change.cardText())
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if proposal.changes.count > 8 {
                    Text("and \(proposal.changes.count - 8) more").font(.caption).foregroundStyle(.secondary)
                }
            }
            footer
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground(cornerRadius: 12)
        .opacity(proposal.status == .dismissed ? 0.6 : 1)
    }

    @ViewBuilder
    private var footer: some View {
        switch proposal.status {
        case .pending:
            HStack(spacing: 8) {
                Spacer()
                Button("Dismiss") { app.assistant.dismiss(proposal.id) }
                Button("Apply") {
                    withAnimation(.snappy(duration: 0.3)) { app.assistant.apply(proposal.id, store: store) }
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        case .applied:
            Label("Applied", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .dismissed:
            Text("Dismissed").font(.caption).foregroundStyle(.secondary)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}

/// Shown instead of the chat when the on-device model cannot be used.
struct AssistantUnavailableView: View {
    let state: AssistantAvailability

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            if state == .downloading {
                ProgressView().controlSize(.regular)
            } else {
                Image(systemName: symbol).font(.system(size: 34)).foregroundStyle(.tertiary)
            }
            Text(title).font(.headline).multilineTextAlignment(.center)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if state == .appleIntelligenceOff {
                #if os(macOS)
                // An iPhone app can only open its own page in Settings, which has nothing about this.
                Button("Open System Settings…") { SystemSettings.assistant.open() }
                #endif
            }
            Spacer()
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var symbol: String {
        switch state {
        case .appleIntelligenceOff: "sparkles"
        case .unsupportedDevice: Self.unsupportedSymbol
        default: "exclamationmark.triangle"
        }
    }

    #if os(macOS)
    private static let unsupportedSymbol = "desktopcomputer.trianglebadge.exclamationmark"
    #else
    private static let unsupportedSymbol = "iphone.slash"
    #endif

    private var title: String {
        switch state {
        case .ready: ""
        case .appleIntelligenceOff: "Apple Intelligence is off"
        case .downloading: "Getting the model ready"
        case .unsupportedDevice: "Not available on \(DeviceText.this)"
        case .unavailable: "The assistant isn't available"
        }
    }

    private var detail: String {
        switch state {
        case .ready: ""
        case .appleIntelligenceOff: "The assistant runs on Apple's on-device model. Turn on Apple Intelligence in \(DeviceText.settingsApp) and it will appear here."
        case .downloading: "\(DeviceText.system) is still downloading the on-device model. This can take a while; the assistant will be ready here when it finishes."
        case .unsupportedDevice: "The assistant needs \(DeviceText.one) that supports Apple Intelligence. Everything else in Dayfold works as usual."
        case .unavailable: "The on-device model can't be used right now. Try again later."
        }
    }
}
