import RecallKit
import SwiftUI

struct CommitmentDetail: View {
    let item: Commitment

    private var isLate: Bool {
        guard let due = item.due, !item.isDone else { return false }
        return item.dueHasTime ? due < Date() : due < Calendar.current.startOfDay(for: Date())
    }

    var body: some View {
        let who = item.person.map { item.owner == .them ? "From \($0)" : "To \($0)" }
        let due = item.due.map {
            (isLate ? "Late, was due " : "Due ")
                + $0.formatted(date: .abbreviated, time: item.dueHasTime ? .shortened : .omitted)
        }
        let text = [who, due].compactMap(\.self).joined(separator: " · ")
        if !text.isEmpty {
            Text(text).font(.subheadline).foregroundStyle(isLate ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        }
    }
}

struct CommitmentRow: View {
    @Environment(AppModel.self) private var model
    let item: Commitment
    let conversationID: UUID

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button(item.isDone ? "Mark as open" : "Mark as done",
                systemImage: item.isDone ? "checkmark.circle.fill" : "circle"
            ) {
                withAnimation { model.toggle(item, in: conversationID) }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text).strikethrough(item.isDone)
                CommitmentDetail(item: item)
                if let quote = item.quote, !quote.isEmpty {
                    Text("“\(quote)”").font(.footnote).italic().foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct PromisesView: View {
    @Environment(AppModel.self) private var model
    @State private var showDone = false

    private struct Entry: Identifiable {
        let item: Commitment
        let conversationID: UUID
        var id: UUID { item.id }
    }

    private var entries: [Entry] {
        model.conversations.flatMap { conversation in
            (conversation.recap?.commitments ?? []).map { Entry(item: $0, conversationID: conversation.id) }
        }
        .filter { showDone || !$0.item.isDone }
        .sorted { ($0.item.due ?? .distantFuture) < ($1.item.due ?? .distantFuture) }
    }

    var body: some View {
        NavigationStack {
            List {
                section("I promised", .me)
                section("Promised to me", .them)
                section("Not sure who promised", .unclear)
            }
            .navigationTitle("Promises")
            .navigationDestination(for: UUID.self) { ConversationView(id: $0) }
            .toolbar { Toggle("Show done", systemImage: "checkmark.circle", isOn: $showDone) }
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView(
                        "No open promises", systemImage: "checklist",
                        description: Text("Promises from your conversations appear here, with reminders."))
                }
            }
        }
    }

    @ViewBuilder private func section(_ title: LocalizedStringKey, _ owner: Commitment.Owner) -> some View {
        let items = entries.filter { $0.item.owner == owner }
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { entry in
                    NavigationLink(value: entry.conversationID) {
                        CommitmentRow(item: entry.item, conversationID: entry.conversationID)
                    }
                }
            }
        }
    }
}

struct PeopleView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    private var people: [PersonCard] {
        let needle = TextMatch.fold(query)
        // Facts are searched too: "who was the architect?" is the usual question when a name is gone.
        return model.people.filter { card in
            needle.isEmpty || TextMatch.fold(([card.name] + card.facts).joined(separator: " ")).contains(needle)
        }
    }

    var body: some View {
        NavigationStack {
            List(people) { card in
                NavigationLink(value: card) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.name).font(.headline)
                        if let fact = card.facts.first {
                            Text(fact).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
            .navigationTitle("People")
            .navigationDestination(for: PersonCard.self) { PersonView(card: $0) }
            .navigationDestination(for: UUID.self) { ConversationView(id: $0) }
            .searchable(text: $query, prompt: "Name, job, anything you recall")
            .overlay {
                if people.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView(
                            "No people yet", systemImage: "person.2",
                            description: Text("Everyone you talk about gets a card with what you learned."))
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
        }
    }
}

struct PersonView: View {
    @Environment(AppModel.self) private var model
    let card: PersonCard

    var body: some View {
        let related = model.conversations.filter { card.conversationIDs.contains($0.id) }
        List {
            if !card.facts.isEmpty {
                Section("Remember") { ForEach(card.facts, id: \.self) { Text($0) } }
            }
            let open = model.conversations.flatMap { conversation in
                (conversation.recap?.commitments ?? [])
                    .filter { !$0.isDone && TextMatch.fold($0.person ?? "") == card.id }
                    .map { (conversation.id, $0) }
            }
            if !open.isEmpty {
                Section("Open between you") {
                    ForEach(open, id: \.1.id) { CommitmentRow(item: $0.1, conversationID: $0.0) }
                }
            }
            Section("Conversations") {
                ForEach(related) { conversation in
                    NavigationLink(value: conversation.id) { ConversationRow(conversation: conversation) }
                }
            }
        }
        .navigationTitle(card.name)
    }
}

struct AskView: View {
    @Environment(AppModel.self) private var model
    @State private var turns: [ChatTurn] = []
    @State private var question = ""
    @State private var error: String?
    @State private var isAsking = false

    private let examples = ["What did I promise this week?", "Who did I talk to about money?", "What did I forget?"]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if turns.isEmpty {
                        Text("Ask about anything from your conversations.").foregroundStyle(.secondary)
                        ForEach(examples, id: \.self) { example in
                            Button(example) { ask(example) }.buttonStyle(.bordered)
                        }
                    }
                    ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                        if turn.role == .user {
                            Text(turn.text)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(Color.accentColor.opacity(0.15), in: .rect(cornerRadius: 16))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        } else {
                            Text(markdown(turn.text)).textSelection(.enabled)
                        }
                    }
                    if isAsking { ProgressView() }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .defaultScrollAnchor(turns.isEmpty ? .top : .bottom)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    TextField("Ask your memory", text: $question, axis: .vertical)
                        .lineLimit(1...4).textFieldStyle(.roundedBorder).onSubmit { ask(question) }
                    Button("Send", systemImage: "arrow.up.circle.fill") { ask(question) }
                        .labelStyle(.iconOnly).font(.title)
                        .disabled(isAsking || question.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding().background(.bar)
            }
            .navigationTitle("Ask")
            .toolbar {
                if !turns.isEmpty { Button("New chat", systemImage: "square.and.pencil") { turns = []; error = nil } }
            }
        }
    }

    private func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    private func ask(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isAsking else { return }
        question = ""
        error = nil
        isAsking = true
        turns.append(ChatTurn(role: .user, text: text))
        Task {
            defer { isAsking = false }
            do {
                let answer = try await Preference.assistant().ask(turns, conversations: model.conversations)
                turns.append(ChatTurn(role: .assistant, text: answer))
            } catch {
                self.error = error.localizedDescription
                // Put the question back so it can be sent again.
                turns.removeLast()
                question = text
            }
        }
    }
}
