#include "harness/models/markdown.h"

#include <QRegularExpression>
#include <QStringList>

namespace harness::models {

QList<Block> parseMarkdown(const QString& source) {
    QList<Block> blocks;
    QStringList paragraph;
    QStringList table;
    QStringList code;
    bool inCode = false;

    const auto flush = [&] {
        if (!paragraph.isEmpty()) {
            blocks.append({Block::Kind::Text, paragraph.join('\n')});
            paragraph.clear();
        }
        if (!table.isEmpty()) {
            blocks.append({Block::Kind::Code, table.join('\n')});
            table.clear();
        }
    };

    for (const QString& line : source.split('\n')) {
        QString trimmed = line;
        while (!trimmed.isEmpty() && (trimmed.front() == ' ' || trimmed.front() == '\t'))
            trimmed.removeFirst();
        while (!trimmed.isEmpty() && (trimmed.back() == ' ' || trimmed.back() == '\t'))
            trimmed.removeLast();
        if (inCode) {
            if (trimmed.startsWith("```")) {
                blocks.append({Block::Kind::Code, code.join('\n')});
                code.clear();
                inCode = false;
            } else {
                code.append(line);
            }
        } else if (trimmed.startsWith("```")) {
            flush();
            inCode = true;
        } else if (trimmed.isEmpty()) {
            flush();
        } else if (trimmed.startsWith('#')) {
            flush();
            qsizetype at = 0;
            while (at < trimmed.size() && trimmed[at] == '#') ++at;
            while (at < trimmed.size() && trimmed[at] == ' ') ++at;
            blocks.append({Block::Kind::Heading, trimmed.mid(at)});
        } else if (trimmed.startsWith('|')) {
            if (!paragraph.isEmpty()) flush();
            table.append(trimmed);
        } else {
            if (!table.isEmpty()) flush();
            if (trimmed.startsWith("- ") || trimmed.startsWith("* ")) {
                qsizetype indent = 0;
                while (indent < line.size() && line[indent] == ' ') ++indent;
                paragraph.append(line.left(indent) + QChar(0x2022) + ' ' + trimmed.mid(2));
            } else {
                paragraph.append(line);
            }
        }
    }
    if (inCode) blocks.append({Block::Kind::Code, code.join('\n')});
    flush();
    return blocks;
}

namespace {

QString emphasis(const QString& plain) {
    static const QRegularExpression bold(R"(\*\*(?!\s)(.+?)(?<!\s)\*\*|__(?!\s)(.+?)(?<!\s)__)");
    static const QRegularExpression italic(
        R"((?<![\*\w])\*(?![\s\*])(.+?)(?<![\s\*])\*(?![\*\w])|(?<![\w_])_(?![\s_])(.+?)(?<![\s_])_(?![\w_]))");
    QString html = plain.toHtmlEscaped();
    html.replace(bold, "<b>\\1\\2</b>");
    html.replace(italic, "<i>\\1\\2</i>");
    return html;
}

// Only links to web pages open, so a reply cannot make the app start another program.
QString withLinks(const QString& text) {
    static const QRegularExpression link(
        R"(\[([^\]\n]+)\]\((https?://[^)\s]+)\)|(https?://[^\s<>"'`]+))");
    QString html;
    qsizetype from = 0;
    auto found = link.globalMatch(text);
    while (found.hasNext()) {
        const auto match = found.next();
        html += emphasis(text.mid(from, match.capturedStart() - from));
        from = match.capturedEnd();
        if (match.hasCaptured(1)) {
            html += QString("<a href=\"%1\">%2</a>")
                        .arg(match.captured(2).toHtmlEscaped(), emphasis(match.captured(1)));
        } else {
            QString address = match.captured(3);
            QString after;
            while (!address.isEmpty() && QString(".,;:!?)*_").contains(address.back())) {
                after.prepend(address.back());
                address.removeLast();
            }
            html += QString("<a href=\"%1\">%1</a>").arg(address.toHtmlEscaped());
            html += emphasis(after);
        }
    }
    return html + emphasis(text.mid(from));
}

QString line(const QString& text) {
    qsizetype indent = 0;
    while (indent < text.size() && text[indent] == ' ') ++indent;
    QString html = QString("&nbsp;").repeated(indent);
    // Every second part stands between backticks.
    const QStringList parts = text.mid(indent).split('`');
    for (qsizetype i = 0; i < parts.size(); ++i) {
        const bool closed = i % 2 == 1 && i + 1 < parts.size();
        if (closed)
            html += "<code>" + parts[i].toHtmlEscaped() + "</code>";
        else
            html += withLinks(i % 2 == 1 ? '`' + parts[i] : parts[i]);
    }
    return html;
}

}  // namespace

QString inlineHtml(const QString& text) {
    QStringList lines;
    for (const QString& each : text.split('\n')) lines.append(line(each));
    return lines.join("<br>");
}

}  // namespace harness::models
