#pragma once

#include <QString>
#include <QUrl>

#include <optional>

namespace harness::models {

struct Endpoint {
    QUrl url;
    QString token;

    bool operator==(const Endpoint&) const = default;
};

// Where the service is, or why the app cannot tell.
struct Found {
    std::optional<Endpoint> endpoint;
    QString error;
};

// The folder the service keeps its files in, by the rule of data_dir in the service's paths.rs.
QString dataFolder();

// Reads daemon.json, which the service writes at every start.
Found findService(const QString& folder);

}  // namespace harness::models
