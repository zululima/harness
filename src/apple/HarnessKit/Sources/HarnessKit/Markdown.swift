import Foundation

/// The parts of a reply the transcript draws apart: SwiftUI's own Markdown covers only what
/// stands inside a line.
public enum Block: Sendable, Equatable {
    case text(AttributedString)
    case heading(AttributedString)
    case code(String)
}

public enum Markdown {
    public static func parse(_ source: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: [String]?
        var table: [String] = []

        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.text(inline(paragraph.joined(separator: "\n"))))
                paragraph = []
            }
            if !table.isEmpty {
                blocks.append(.code(table.joined(separator: "\n")))
                table = []
            }
        }

        for line in source.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if trimmed.hasPrefix("```") {
                    blocks.append(.code(code!.joined(separator: "\n")))
                    code = nil
                } else {
                    code!.append(line)
                }
            } else if trimmed.hasPrefix("```") {
                flush()
                code = []
            } else if trimmed.isEmpty {
                flush()
            } else if trimmed.hasPrefix("#") {
                flush()
                blocks.append(.heading(inline(String(trimmed.drop(while: { $0 == "#" }).drop(while: { $0 == " " })))))
            } else if trimmed.hasPrefix("|") {
                if !paragraph.isEmpty { flush() }
                table.append(trimmed)
            } else {
                if !table.isEmpty { flush() }
                if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    let indent = String(line.prefix(while: { $0 == " " }))
                    paragraph.append(indent + "\u{2022} " + trimmed.dropFirst(2))
                } else {
                    paragraph.append(line)
                }
            }
        }
        if let code { blocks.append(.code(code.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
