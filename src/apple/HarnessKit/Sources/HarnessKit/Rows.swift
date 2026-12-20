import SwiftUI

struct RowView: View {
    var row: Row
    var store: Store
    var session: String

    var body: some View {
        switch row.kind {
        case .user(let text):
            HStack {
                Spacer(minLength: 60)
                Text(text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
            }
        case .assistant(let blocks):
            BlocksView(blocks: blocks)
        case .tool(let call):
            ToolRow(call: call)
        case .permission(let ask):
            PermissionCard(ask: ask) { allow, always in store.decide(ask, in: session, allow: allow, always: always) }
        case .question(let ask):
            QuestionCard(ask: ask) { store.answer(ask, in: session, with: $0) }
        case .notice(let text):
            NoticeRow(text: text)
        }
    }
}

public struct BlocksView: View {
    var blocks: [Block]
    // Off for the reply still being written, which is laid out again at every redraw.
    var selectable: Bool

    public init(blocks: [Block], selectable: Bool = true) {
        self.blocks = blocks
        self.selectable = selectable
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let text):
                    Text(text).lineSpacing(3).modifier(Selectable(on: selectable))
                case .heading(let text):
                    Text(text).font(.headline).padding(.top, 4).modifier(Selectable(on: selectable))
                case .code(let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code).font(.system(.callout, design: .monospaced))
                            .modifier(Selectable(on: selectable)).padding(10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Selectable: ViewModifier {
    var on: Bool

    func body(content: Content) -> some View {
        if on { content.textSelection(.enabled) } else { content }
    }
}

struct ToolRow: View {
    var call: ToolCall
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: call.failed ? "xmark.circle" : call.result == nil ? "circle.dotted" : "checkmark.circle")
                        .foregroundStyle(call.failed ? .red : .secondary)
                    Text(call.name).fontWeight(.medium)
                    Text(call.detail.components(separatedBy: "\n").first ?? "")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(call.name), \(call.failed ? "failed" : call.result == nil ? "running" : "done")")
            if open {
                Text(call.detail).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                if let result = call.result, !result.isEmpty {
                    Divider()
                    Text(result).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
    }
}

public struct PermissionCard: View {
    var ask: PermissionAsk
    var decide: (_ allow: Bool, _ always: Bool) -> Void

    public init(ask: PermissionAsk, decide: @escaping (Bool, Bool) -> Void) {
        self.ask = ask
        self.decide = decide
    }

    private var outcome: String {
        switch ask.answer {
        case "allow": "Allowed"
        case "always": "Always allowed"
        case "deny": "Denied"
        default: "No longer needed"
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Claude wants to use \(ask.tool)", systemImage: "hand.raised.fill").font(.headline)
            if !ask.note.isEmpty, !ask.detail.hasPrefix(ask.note) { Text(ask.note).foregroundStyle(.secondary) }
            if !ask.detail.isEmpty, ask.answer == nil {
                Text(ask.detail)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(14)
                    .textSelection(.enabled)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            if ask.answer != nil {
                Text(outcome).foregroundStyle(.secondary)
            } else {
                HStack {
                    Button("Allow") { decide(true, false) }.buttonStyle(.borderedProminent)
                    if ask.canAlways { Button("Always allow") { decide(true, true) } }
                    Button("Deny", role: .destructive) { decide(false, false) }
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.orange.opacity(ask.answer == nil ? 0.9 : 0.25), lineWidth: 1.5))
    }
}

public struct QuestionCard: View {
    var ask: QuestionAsk
    var answer: (String) -> Void
    @State private var own = ""

    public init(ask: QuestionAsk, answer: @escaping (String) -> Void) {
        self.ask = ask
        self.answer = answer
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(ask.question, systemImage: "questionmark.bubble.fill").font(.headline)
            if let given = ask.answer {
                Text("You answered: \(given)").foregroundStyle(.secondary)
            } else if ask.cancelled {
                Text("No longer needed").foregroundStyle(.secondary)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack { options }
                    VStack(alignment: .leading) { options }
                }
                HStack {
                    TextField("Your own answer", text: $own).textFieldStyle(.roundedBorder).onSubmit(send)
                    Button("Answer", action: send).disabled(own.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor.opacity(ask.answer == nil && !ask.cancelled ? 0.9 : 0.25), lineWidth: 1.5))
    }

    @ViewBuilder private var options: some View {
        ForEach(Array(ask.options.enumerated()), id: \.offset) { n, option in
            if n == 0 {
                Button(option) { answer(option) }.buttonStyle(.borderedProminent)
            } else {
                Button(option) { answer(option) }
            }
        }
    }

    private func send() {
        let text = own.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { answer(text) }
    }
}

struct NoticeRow: View {
    var text: String
    @State private var open = false

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(open ? nil : 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { open.toggle() }
    }
}
