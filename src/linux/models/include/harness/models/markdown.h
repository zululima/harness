#pragma once

#include <QList>
#include <QString>

namespace harness::models {

// The parts of a reply the transcript draws apart. A table is drawn as code.
struct Block {
    enum class Kind { Text, Heading, Code };

    Kind kind;
    QString text;

    bool operator==(const Block&) const = default;
};

QList<Block> parseMarkdown(const QString& source);

// What stands inside a line, as the rich text Qt draws: bold, italic, code and links to web
// pages. Line breaks and each line's indent are kept.
QString inlineHtml(const QString& text);

}  // namespace harness::models
